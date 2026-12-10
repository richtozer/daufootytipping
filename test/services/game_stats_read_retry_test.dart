import 'package:daufootytipping/services/game_stats_read_retry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('waits 250ms, 1s and 2s before the three retries by default', () {
    expect(const GameStatsReadRetry().delays, const <Duration>[
      Duration(milliseconds: 250),
      Duration(seconds: 1),
      Duration(seconds: 2),
    ]);
  });

  test('runs the given refresh in place of the App Check one', () async {
    var refreshes = 0;
    final retry = GameStatsReadRetry(
      refreshProtectedResourceAccess: () async {
        refreshes += 1;
      },
    );

    await retry.refreshProtectedResourceAccess();

    expect(refreshes, 1);
  });
}
