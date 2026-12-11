import 'package:firebase_app_check/firebase_app_check.dart';

/// How a one-off read of a game's stats retries after a retryable Realtime
/// Database error: how long it waits before each retry, and how it refreshes
/// access to protected resources after a permission denial.
class GameStatsReadRetry {
  /// Waits [delays] between retries and, after a permission denial, runs
  /// [refreshProtectedResourceAccess], which by default forces a new App
  /// Check token.
  const GameStatsReadRetry({
    this.delays = defaultDelays,
    Future<void> Function()? refreshProtectedResourceAccess,
  }) : _refreshProtectedResourceAccess = refreshProtectedResourceAccess;

  /// The waits before the first, second and third retry.
  static const List<Duration> defaultDelays = [
    Duration(milliseconds: 250),
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];

  /// The wait before each retry; the read gives up once they run out.
  final List<Duration> delays;

  final Future<void> Function()? _refreshProtectedResourceAccess;

  /// Refreshes access to protected resources before a retry.
  Future<void> refreshProtectedResourceAccess() =>
      (_refreshProtectedResourceAccess ?? _refreshAppCheckToken)();

  static Future<void> _refreshAppCheckToken() async {
    await FirebaseAppCheck.instance.getToken(true);
  }
}
