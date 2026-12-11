typedef FixtureUrlRemoteChecker = Future<bool> Function(Uri uri);

class UrlHealthChecker {
  const UrlHealthChecker({required FixtureUrlRemoteChecker remoteChecker})
    : _remoteChecker = remoteChecker;

  final FixtureUrlRemoteChecker _remoteChecker;

  Future<bool> isActive(Uri uri) => _remoteChecker(uri);

  Future<bool> isActiveIfChanged(Uri uri, {Uri? previousUri}) async {
    if (uri == previousUri) {
      return true;
    }

    return isActive(uri);
  }
}
