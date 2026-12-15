import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/scoring_roundwinners.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundpointsfortipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundwinners.dart';
import 'package:daufootytipping/services/stats_standings_calculator.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../../support/app_controls_test_app.dart';

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockStatsViewModel extends Mock implements StatsViewModel {}

class _MockTippersViewModel extends Mock implements TippersViewModel {}

final Tipper _tipper = Tipper(
  dbkey: 'tipper-1',
  compsPaidFor: <DAUComp>[],
  authuid: 'auth-1',
  email: 'tipper@example.com',
  name: 'Test Tipper',
  tipperRole: TipperRole.tipper,
);

void main() {
  late _MockStatsViewModel statsViewModel;
  late _MockDAUCompsViewModel comps;

  setUp(() async {
    await di.reset();
    registerAppControlsViewModel();
    statsViewModel = _MockStatsViewModel();
    when(() => statsViewModel.addListener(any())).thenAnswer((_) {});
    when(() => statsViewModel.removeListener(any())).thenAnswer((_) {});
    when(() => statsViewModel.hasLiveScoresInUse).thenReturn(false);
    when(() => statsViewModel.standings).thenReturn(Standings.empty);
    final tippers = _MockTippersViewModel();
    when(() => tippers.selectedTipper).thenReturn(_tipper);
    // No competition chosen: the points page shows its heading and no rows.
    comps = _MockDAUCompsViewModel();
    when(() => comps.selectedDAUComp).thenReturn(null);
    when(() => comps.statsViewModel).thenReturn(statsViewModel);
    di.registerSingleton<TippersViewModel>(tippers);
    di.registerSingleton<DAUCompsViewModel>(comps);
  });

  tearDown(() => di.reset());

  /// The Hero around the only tipper picture on screen, and the picture.
  (Hero, Size) picture(WidgetTester tester) {
    final avatar = find.byType(CircleAvatar);
    final hero = find.ancestor(of: avatar, matching: find.byType(Hero));
    return (tester.widget<Hero>(hero), tester.getSize(avatar));
  }

  testWidgets('a round winner is 30pt and tagged with their round', (
    tester,
  ) async {
    when(() => statsViewModel.standings).thenReturn(
      Standings(
        roundWinners: {
          7: [
            RoundWinnerEntry(
              roundNumber: 7,
              tipper: _tipper,
              total: 20,
              nRL: 12,
              aFL: 8,
              aflMargins: 0,
              nrlMargins: 0,
              aflUPS: 0,
              nrlUPS: 0,
            ),
          ],
        },
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: StatRoundWinners()));
    final row = tester.widget<AppTable>(find.byType(AppTable)).rows.single;
    await tester.pumpWidget(
      MaterialApp(home: Center(child: row.cells[1].leading)),
    );
    final (hero, size) = picture(tester);
    expect(hero.tag, '7-tipper-1');
    expect(size, const Size(30, 30));
  });

  testWidgets('the round points heading shows the tipper at 60pt', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: StatRoundPointsForTipper(_tipper)),
    );
    final (hero, size) = picture(tester);
    expect(hero.tag, 'tipper-1');
    expect(size, const Size(60, 60));
  });
}
