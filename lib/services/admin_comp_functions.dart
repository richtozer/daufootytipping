import 'dart:developer';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:dau_shared/constants/function_endpoints.dart';
import 'package:daufootytipping/constants/paths.dart';
import 'package:daufootytipping/services/admin_function_endpoints.dart';

/// Builds an [HttpsCallable] for an admin Cloud Function.
typedef AdminCallableFactory = HttpsCallable Function(
  String functionName, {
  required String configuredURL,
  required Duration timeout,
});

/// Invokes the admin Cloud Functions (rescore, fixture download, and fixture
/// URL health check) using [AdminFunctionEndpoints].
class AdminCompFunctions {
  /// Creates an invoker backed by [endpoints]. Tests may pass [callableFactory]
  /// to intercept Cloud Function calls without initializing Firebase.
  AdminCompFunctions(this._endpoints, {AdminCallableFactory? callableFactory})
    : _callableFactory = callableFactory;

  final AdminFunctionEndpoints _endpoints;
  final AdminCallableFactory? _callableFactory;

  HttpsCallable _adminCallable(
    String functionName,
    String configuredURL, {
    required Duration timeout,
  }) {
    if (_callableFactory case final factory?) {
      return factory(
        functionName,
        configuredURL: configuredURL,
        timeout: timeout,
      );
    }

    final uri = Uri.parse(configuredURL);
    final isLocalEmulatorUrl =
        uri.scheme == 'http' &&
        (uri.host == '127.0.0.1' ||
            uri.host == 'localhost' ||
            uri.host == '10.0.2.2');
    final options = HttpsCallableOptions(timeout: timeout);
    if (isLocalEmulatorUrl) {
      final functions = FirebaseFunctions.instanceFor(
        region: AdminFunctionEndpoints.region,
      );
      functions.useFunctionsEmulator(uri.host, uri.port);
      log(
        'AdminCompFunctions: using local Functions emulator callable $functionName at ${uri.scheme}://${uri.host}:${uri.port}.',
      );
      return functions.httpsCallable(functionName, options: options);
    }

    log('AdminCompFunctions: using deployed callable URL $configuredURL.');
    return FirebaseFunctions.instance.httpsCallableFromUrl(
      deployedAdminCallableURL(configuredURL),
      options: options,
    );
  }

  /// Normalizes [configuredURL] as a complete callable service URL.
  static String deployedAdminCallableURL(String configuredURL) {
    return Uri.parse(configuredURL).toString();
  }

  /// Extracts a human-readable message from a Cloud Function response payload.
  static String cloudFunctionFixtureDownloadMessage(Object? resultData) {
    if (resultData case {'message': final String message}
        when message.isNotEmpty) {
      return message;
    }
    return 'Successfully updated fixtures via Cloud Function';
  }

  /// Triggers backend scoring rescore for [compDbKey].
  Future<String> rescore(String? compDbKey) async {
    var adminScoringRescoreURL = _endpoints.rescoreURL;
    if (adminScoringRescoreURL == null) {
      log(
        'AdminCompFunctions.rescore: configured URL is not cached; refreshing AppConfig.',
      );
      adminScoringRescoreURL = await _endpoints.loadRescoreURL();
    }
    if (adminScoringRescoreURL == null || adminScoringRescoreURL.isEmpty) {
      throw StateError(
        'Backend scoring is not configured. Set /AppConfig/adminScoringRescoreURL.',
      );
    }

    const functionName = adminScoringRescoreEndpoint;
    final callable = _adminCallable(
      functionName,
      adminScoringRescoreURL,
      timeout: const Duration(minutes: 6),
    );

    log('AdminCompFunctions.rescore: triggering $functionName for $compDbKey.');
    final result = await callable.call<Object?>(<String, Object?>{
      'compKey': compDbKey,
    });
    return cloudFunctionFixtureDownloadMessage(result.data);
  }

  /// The configured address of the fixture download function. Throws
  /// [StateError] when none is configured.
  String _fixtureDownloadBaseURL() {
    final String? cloudFunctionsBaseURL = _endpoints.baseURL;
    final String configDescription =
        AdminFunctionEndpoints.parseURL(_endpoints.baseURLProvider?.call()) ??
        '<not set>';
    final String overrideDescription =
        AdminFunctionEndpoints.parseURL(_endpoints.baseURLOverride) ??
        '<not set>';
    log(
      'AdminCompFunctions.downloadFixtures: cloudFunctionsBaseURL resolved to ${cloudFunctionsBaseURL ?? '<not set>'} from ConfigViewModel (config=$configDescription, override=$overrideDescription)',
    );
    if (cloudFunctionsBaseURL == null || cloudFunctionsBaseURL.isEmpty) {
      throw StateError(
        'Fixture download backend is not configured. Set /AppConfig/$cloudFunctionsBaseURLKey.',
      );
    }
    return cloudFunctionsBaseURL;
  }

  /// Triggers backend fixture download for [compDbKey]. Calls [onStarted] once
  /// the endpoint URL is validated and the Cloud Function call is about to run.
  Future<String> downloadFixtures(
    String? compDbKey, {
    required void Function() onStarted,
  }) async {
    final cloudFunctionsBaseURL = _fixtureDownloadBaseURL();

    log(
      'AdminCompFunctions.downloadFixtures: Triggering backend fixture download via Cloud Function...',
    );
    onStarted();
    try {
      const functionName = adminFixtureDownloadEndpoint;
      final callable = _adminCallable(
        functionName,
        cloudFunctionsBaseURL,
        timeout: const Duration(minutes: 2),
      );
      final result = await callable.call<Object?>(<String, Object?>{
        'compKey': compDbKey,
      });
      final String message = cloudFunctionFixtureDownloadMessage(result.data);
      log(
        'AdminCompFunctions.downloadFixtures: Cloud function success: $message',
      );
      return message;
    } catch (e, stackTrace) {
      log(
        'AdminCompFunctions.downloadFixtures: Cloud Function execution failed: $e.',
        error: e,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// Checks whether [uri] is active via the backend fixture URL health check.
  Future<bool> checkFixtureUrlActive(Uri uri) async {
    final adminCheckFixtureUrlURL =
        _endpoints.checkFixtureUrlURL ??
        await _endpoints.loadCheckFixtureUrlURL();
    if (adminCheckFixtureUrlURL == null || adminCheckFixtureUrlURL.isEmpty) {
      throw StateError(
        'Fixture URL health check backend is not configured. Set /AppConfig/adminCheckFixtureUrlURL.',
      );
    }

    // Shared with functions_dart/bin/server.dart via dau_shared, so client and
    // server bind to one definition of the deployed endpoint id. Production
    // uses the full configured URL and ignores this, but the local Functions
    // emulator branch of _adminCallable resolves callables by this name.
    const functionName = adminCheckFixtureUrlEndpoint;
    final callable = _adminCallable(
      functionName,
      adminCheckFixtureUrlURL,
      timeout: const Duration(seconds: 20),
    );

    log(
      'AdminCompFunctions.checkFixtureUrlActive: checking $uri via $functionName.',
    );
    final result = await callable.call<Object?>(<String, Object?>{
      'url': uri.toString(),
    });
    final data = result.data;
    if (data is Map && data['active'] is bool) {
      return data['active'] as bool;
    }
    throw StateError('Unexpected $functionName response for $uri: $data');
  }
}
