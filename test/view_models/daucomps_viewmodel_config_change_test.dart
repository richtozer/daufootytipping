import 'package:daufootytipping/services/kickoff_refresh_scheduler.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:flutter/foundation.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class MockKickoffRefreshScheduler extends Mock
    implements KickoffRefreshScheduler {}

void main() {
  late ValueNotifier<int> config;
  late MockKickoffRefreshScheduler scheduler;
  late DAUCompsViewModel dauComps;

  setUp(() {
    config = ValueNotifier(0);
    scheduler = MockKickoffRefreshScheduler();
    dauComps = DAUCompsViewModel(
      null,
      skipInit: true,
      configChanges: config,
      kickoffRefreshScheduler: scheduler,
    );
  });

  test('a config change, such as a new grace period, reschedules the refresh '
      'at each tipping deadline and refreshes the cards', () {
    var notified = 0;
    dauComps.addListener(() => notified++);

    config.value++;

    verify(
      () => scheduler.schedule(
        kickoffTimes: any(named: 'kickoffTimes'),
        onRefresh: any(named: 'onRefresh'),
      ),
    ).called(1);
    expect(notified, 1);
    dauComps.dispose();
  });

  test('stops listening to the config once disposed', () {
    dauComps.dispose();

    config.value++;

    verifyNever(
      () => scheduler.schedule(
        kickoffTimes: any(named: 'kickoffTimes'),
        onRefresh: any(named: 'onRefresh'),
      ),
    );
  });
}
