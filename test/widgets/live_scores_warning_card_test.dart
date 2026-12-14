import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_livescoring_modal.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:daufootytipping/widgets/live_scores_warning_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockStatsViewModel extends Mock implements StatsViewModel {}

class _MockTippersViewModel extends Mock implements TippersViewModel {}

class _MockTipsViewModel extends Mock implements TipsViewModel {}

DAUComp _comp(String dbkey, String name) => DAUComp(
  dbkey: dbkey,
  name: name,
  aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
  nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
  daurounds: const <DAURound>[],
);

void main() {
  late _MockDAUCompsViewModel comps;
  late _MockStatsViewModel initialStats;
  late _MockTippersViewModel tippers;
  late _MockTipsViewModel tips;
  late List<VoidCallback> compsListeners;
  late DAUComp compA;
  late DAUComp compB;
  late Game liveGame;
  late Tipper tipper;
  late Tip tip;

  _MockStatsViewModel stubStats({required bool hasLiveScores}) {
    final stats = _MockStatsViewModel();
    when(() => stats.addListener(any())).thenAnswer((_) {});
    when(() => stats.removeListener(any())).thenAnswer((_) {});
    when(() => stats.hasLiveScoresInUse).thenReturn(hasLiveScores);
    when(() => stats.gamesWithLiveScores)
        .thenReturn(hasLiveScores ? [liveGame] : const []);
    when(
      () => stats.submitLiveScores(
        tip: any(named: 'tip'),
        homeScore: any(named: 'homeScore'),
        awayScore: any(named: 'awayScore'),
        originalHomeScore: any(named: 'originalHomeScore'),
        originalAwayScore: any(named: 'originalAwayScore'),
      ),
    ).thenAnswer((_) async {});
    return stats;
  }

  setUpAll(() {
    final home = Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl);
    final away = Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl);
    final fallbackGame = Game(
      dbkey: 'nrl-01-001',
      league: League.nrl,
      homeTeam: home,
      awayTeam: away,
      location: 'Stadium',
      startTimeUTC: DateTime.utc(2026, 3, 1),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
    );
    final fallbackTipper = Tipper(
      dbkey: 'tipper-fallback',
      compsPaidFor: const <DAUComp>[],
      authuid: 'auth-fallback',
      email: 'fallback@example.com',
      name: 'Fallback',
      tipperRole: TipperRole.tipper,
    );
    registerFallbackValue(fallbackGame);
    registerFallbackValue(fallbackTipper);
    registerFallbackValue(
      Tip(
        dbkey: 'tip-fallback',
        game: fallbackGame,
        tipper: fallbackTipper,
        tip: GameResult.a,
        submittedTimeUTC: DateTime.utc(2026, 3, 1),
      ),
    );
  });

  setUp(() async {
    await di.reset();
    comps = _MockDAUCompsViewModel();
    tippers = _MockTippersViewModel();
    tips = _MockTipsViewModel();
    compsListeners = [];
    compA = _comp('comp-a', 'Comp A');
    compB = _comp('comp-b', 'Comp B');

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
    tipper = Tipper(
      dbkey: 'tipper-1',
      compsPaidFor: const <DAUComp>[],
      authuid: 'auth-1',
      email: 'tipper@example.com',
      name: 'Tipper',
      tipperRole: TipperRole.tipper,
    );
    tip = Tip(
      dbkey: 'tip-1',
      game: liveGame,
      tipper: tipper,
      tip: GameResult.a,
      submittedTimeUTC: DateTime.utc(2026, 3, 1),
    );

    initialStats = stubStats(hasLiveScores: false);
    when(() => comps.selectedDAUComp).thenReturn(compA);
    when(() => comps.statsViewModel).thenReturn(initialStats);
    when(() => comps.selectedTipperTipsViewModel).thenReturn(tips);
    when(() => tippers.selectedTipper).thenReturn(tipper);
    when(() => tips.findTip(any(), any())).thenAnswer((_) async => tip);
    di.registerSingleton<DAUCompsViewModel>(comps);
    di.registerSingleton<TippersViewModel>(tippers);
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

  void verifyNoSubmit(_MockStatsViewModel stats) {
    verifyNever(
      () => stats.submitLiveScores(
        tip: any(named: 'tip'),
        homeScore: any(named: 'homeScore'),
        awayScore: any(named: 'awayScore'),
        originalHomeScore: any(named: 'originalHomeScore'),
        originalAwayScore: any(named: 'originalAwayScore'),
      ),
    );
  }

  Future<void> openModalForCompA(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                unawaited(
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => LiveScoringModal(tip, compKey: compA.dbkey),
                  ),
                );
              },
              child: const Text('Open modal'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open modal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('keypad-7')));
    await tester.pump();
  }

  testWidgets(
    'games dialog cancels cleanly without submitting when the comp changes before selection',
    (tester) async {
      final statsA = stubStats(hasLiveScores: true);
      final statsB = stubStats(hasLiveScores: true);
      when(() => comps.statsViewModel).thenReturn(statsA);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LiveScoresWarningCard())),
      );

      await tester.tap(find.byType(Card));
      await tester.pumpAndSettle();
      expect(find.text('Games using interim scores'), findsOneWidget);

      when(() => comps.selectedDAUComp).thenReturn(compB);
      when(() => comps.statsViewModel).thenReturn(statsB);
      notifyComps();
      await tester.pump();

      await tester.tap(find.textContaining('Home'));
      await tester.pumpAndSettle();

      verifyNever(() => tips.findTip(any(), any()));
      verifyNoSubmit(statsA);
      verifyNoSubmit(statsB);
      expect(find.byType(LiveScoringModal), findsNothing);
      expect(
        find.text('Competition changed — live score update cancelled.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'open LiveScoringModal refuses to submit when the comp changes while open',
    (tester) async {
      final statsA = stubStats(hasLiveScores: true);
      final statsB = stubStats(hasLiveScores: true);
      when(() => comps.statsViewModel).thenReturn(statsA);

      await openModalForCompA(tester);

      when(() => comps.selectedDAUComp).thenReturn(compB);
      when(() => comps.statsViewModel).thenReturn(statsB);

      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();

      verifyNoSubmit(statsA);
      verifyNoSubmit(statsB);
      expect(find.byType(LiveScoringModal), findsNothing);
      expect(
        find.text('Competition changed — live score was not saved.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'open LiveScoringModal submits to the originating comp when it has not changed',
    (tester) async {
      final statsA = stubStats(hasLiveScores: true);
      when(() => comps.statsViewModel).thenReturn(statsA);

      await openModalForCompA(tester);

      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();

      verify(
        () => statsA.submitLiveScores(
          tip: tip,
          homeScore: '7',
          awayScore: '0',
          originalHomeScore: '0',
          originalAwayScore: '0',
        ),
      ).called(1);
      expect(find.byType(LiveScoringModal), findsNothing);
    },
  );
}
