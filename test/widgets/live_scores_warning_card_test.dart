import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/widgets/live_scores_warning_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockStatsViewModel extends Mock implements StatsViewModel {}

void main() {
  late _MockDAUCompsViewModel comps;
  late List<VoidCallback> compsListeners;
  late Game liveGame;

  _MockStatsViewModel stubStats({required bool hasLiveScores}) {
    final stats = _MockStatsViewModel();
    when(() => stats.addListener(any())).thenAnswer((_) {});
    when(() => stats.removeListener(any())).thenAnswer((_) {});
    when(() => stats.hasLiveScoresInUse).thenReturn(hasLiveScores);
    when(() => stats.gamesWithLiveScores)
        .thenReturn(hasLiveScores ? [liveGame] : const []);
    return stats;
  }

  setUp(() async {
    await di.reset();
    comps = _MockDAUCompsViewModel();
    compsListeners = [];
    when(() => comps.addListener(any())).thenAnswer(
      (invocation) => compsListeners.add(
        invocation.positionalArguments.first as VoidCallback,
      ),
    );
    when(() => comps.removeListener(any())).thenAnswer(
      (invocation) =>
          compsListeners.remove(invocation.positionalArguments.first),
    );

    final home = Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl);
    final away = Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl);
    liveGame = Game(
      dbkey: 'nrl-01-001',
      league: League.nrl,
      homeTeam: home,
      awayTeam: away,
      location: 'Stadium',
      startTimeUTC: DateTime.utc(2026, 3, 1),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
    );

    final initialStats = stubStats(hasLiveScores: false);
    when(() => comps.statsViewModel).thenReturn(initialStats);
    di.registerSingleton<DAUCompsViewModel>(comps);
  });

  tearDown(di.reset);

  void notifyComps() {
    for (final listener in List<VoidCallback>.of(compsListeners)) {
      listener();
    }
  }

  testWidgets(
    'updates when a comp change swaps the stats view model without parent rebuild',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: LiveScoresWarningCard())),
      );

      expect(find.byType(Card), findsNothing);

      final secondStats = stubStats(hasLiveScores: true);
      when(() => comps.statsViewModel).thenReturn(secondStats);
      notifyComps();
      await tester.pump();

      expect(find.textContaining('live scores for 1 game'), findsOneWidget);

      final thirdStats = stubStats(hasLiveScores: false);
      when(() => comps.statsViewModel).thenReturn(thirdStats);
      notifyComps();
      await tester.pump();

      expect(find.byType(Card), findsNothing);

      when(() => comps.statsViewModel).thenReturn(secondStats);
      notifyComps();
      await tester.pump();
      expect(find.byType(Card), findsOneWidget);

      when(() => comps.statsViewModel).thenReturn(null);
      notifyComps();
      await tester.pump();
      expect(find.byType(Card), findsNothing);
    },
  );
}
