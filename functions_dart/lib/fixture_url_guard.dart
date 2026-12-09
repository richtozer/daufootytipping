/// Keeps the admin fixture URL check from reaching internal addresses: every
/// host it would fetch, including each redirect, must resolve to a public one.
library;

import 'dart:io';

typedef FixtureUrlHostResolver =
    Future<List<InternetAddress>> Function(String host);

const Set<String> _blockedFixtureUrlHostnames = {
  'localhost',
  'metadata',
  'metadata.google.internal',
};

/// Rejects hosts that would let an authenticated admin use this
/// server-side fetch as an SSRF probe of internal infrastructure (the cloud
/// metadata service, loopback, or other private-network addresses).
Future<bool> isAllowedFixtureUrlHost(
  Uri uri, {
  FixtureUrlHostResolver resolveHost = InternetAddress.lookup,
}) async {
  final host = uri.host.toLowerCase();
  if (host.isEmpty || _blockedFixtureUrlHostnames.contains(host)) {
    return false;
  }

  final literal = InternetAddress.tryParse(host);
  if (literal != null) {
    return !isDisallowedFixtureUrlAddress(literal);
  }

  try {
    final addresses = await resolveHost(host);
    if (addresses.isEmpty) {
      return false;
    }
    return addresses.every(
      (address) => !isDisallowedFixtureUrlAddress(address),
    );
  } on Object catch (error) {
    _log('isAllowedFixtureUrlHost: could not look up $host: $error');
    return false;
  }
}

bool isDisallowedFixtureUrlAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
    return true;
  }

  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4 && bytes.length == 4) {
    return _isPrivateIPv4(bytes);
  }
  if (address.type == InternetAddressType.IPv6 && bytes.length == 16) {
    return (bytes[0] & 0xfe) == 0xfc; // fc00::/7 unique local
  }
  return false;
}

bool _isPrivateIPv4(List<int> bytes) {
  if (bytes[0] == 0) return true; // 0.0.0.0/8
  if (bytes[0] == 10) return true; // 10.0.0.0/8
  if (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) {
    return true; // 172.16.0.0/12
  }
  return bytes[0] == 192 && bytes[1] == 168; // 192.168.0.0/16
}

/// Maximum number of redirect hops to follow — matches dart:io's own
/// default [HttpClientRequest.maxRedirects].
const int maxFixtureUrlRedirectHops = 5;

class FixtureUrlHopResult {
  final int statusCode;
  final String? redirectLocation;
  const FixtureUrlHopResult({required this.statusCode, this.redirectLocation});
}

typedef FixtureUrlHopFetcher = Future<FixtureUrlHopResult> Function(Uri uri);

/// Fetches [url], following redirects manually so that every hop — not
/// just the initially submitted URL — is checked against
/// [isAllowedFixtureUrlHost]. A plain `http.get` follows redirects
/// transparently, which would let a public URL redirect to a private or
/// cloud-metadata address and bypass the SSRF guard in [checkFixtureUrlActive].
Future<bool> fetchFixtureUrlActive(
  Uri url, {
  FixtureUrlHostResolver resolveHost = InternetAddress.lookup,
  FixtureUrlHopFetcher fetchHop = _requestFixtureUrlHop,
}) async {
  var currentUri = url;
  for (var hop = 0; hop <= maxFixtureUrlRedirectHops; hop++) {
    if (!await isAllowedFixtureUrlHost(currentUri, resolveHost: resolveHost)) {
      return false;
    }

    try {
      final result = await fetchHop(currentUri);
      if (result.statusCode >= 300 && result.statusCode < 400) {
        final location = result.redirectLocation;
        if (location == null) {
          return false;
        }
        currentUri = currentUri.resolve(location);
        continue;
      }
      return result.statusCode == 200;
    } on Object catch (error) {
      // The host and error type only: a URL can carry tokens.
      _log(
        'fetchFixtureUrlActive: ${currentUri.host} failed: ${error.runtimeType}',
      );
      return false;
    }
  }

  return false; // Exceeded maxFixtureUrlRedirectHops.
}

Future<FixtureUrlHopResult> _requestFixtureUrlHop(Uri uri) async {
  final client = HttpClient();
  try {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 10));
    final location = response.headers.value(HttpHeaders.locationHeader);
    await response.drain<void>();
    return FixtureUrlHopResult(
      statusCode: response.statusCode,
      redirectLocation: location,
    );
  } finally {
    client.close(force: true);
  }
}

void _log(String message) {
  stdout.writeln('[fixtureUrlGuard] $message');
}
