import 'dart:async';

import 'package:daufootytipping/models/crowdsourcedscore.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/ladder_team.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/league_ladder.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/scoring_gamestats.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_league_ladder_page.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_gamelistitem.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_livescoring_modal.dart';
import 'package:daufootytipping/services/game_stats_store.dart';
import 'package:daufootytipping/services/tip_submitter.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/tips/adaptive_tips_card.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_card_adapter.dart';
import 'package:daufootytipping/widgets/tips/tips_card_layout.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../../support/test_tip_submitter.dart';

/// A layout measured at phone width, so the card renders its standard form.
TipsCardLayout testTipsCardLayout({bool percentStats = false}) {
  const textTheme = Typography.englishLike2021;
  return TipsCardLayout.measure(
    width: 390,
    textScaler: const TextScaler.linear(1),
    textTheme: textTheme,
    textDirection: TextDirection.ltr,
    cards: [
      for (final card in tipsMeasurementCards(const <DAURound>[]))
        card.content(textTheme),
    ],
    percentStats: percentStats,
  );
}

class MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class MockTippersViewModel extends Mock implements TippersViewModel {}

class MockTipsViewModel extends Mock implements TipsViewModel {}

class MockStatsViewModel extends Mock implements StatsViewModel {}

/// A copy of [game] that kicked off a day ago, so tipping on it has closed.
Game _closedGameLike(Game game) => Game(
  dbkey: game.dbkey,
  league: game.league,
  homeTeam: game.homeTeam,
  awayTeam: game.awayTeam,
  location: game.location,
  startTimeUTC: DateTime.now().toUtc().subtract(const Duration(days: 1)),
  fixtureRoundNumber: game.fixtureRoundNumber,
  fixtureMatchNumber: game.fixtureMatchNumber,
  scoring: game.scoring,
);

class _FakeGame extends Fake implements Game {}

class _FakeTipper extends Fake implements Tipper {}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeGame());
    registerFallbackValue(_FakeTipper());
  });

  late MockDAUCompsViewModel mockDauCompsViewModel;
  late MockTipsViewModel mockTipsViewModel;
  late Game game;
  late DAUComp currentComp;
  late DAUComp previousComp;
  late Tipper currentTipper;
  late LeagueLadder currentLadder;
  late ValueNotifier<int> ladderRevision;

  LeagueLadder buildLadder(List<String> orderedTeamKeys) {
    return LeagueLadder(
      league: League.nrl,
      teams: [
        for (final teamKey in orderedTeamKeys)
          LadderTeam(dbkey: teamKey, teamName: teamKey),
      ],
    );
  }

  setUp(() async {
    await di.reset();
    di.allowReassignment = true;

    mockDauCompsViewModel = MockDAUCompsViewModel();
    mockTipsViewModel = MockTipsViewModel();
    ladderRevision = ValueNotifier(0);

    final homeTeam = Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl);
    final awayTeam = Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl);

    game = Game(
      dbkey: 'nrl-01-001',
      league: League.nrl,
      homeTeam: homeTeam,
      awayTeam: awayTeam,
      location: 'Test Oval',
      startTimeUTC: DateTime.now().toUtc().add(const Duration(days: 2)),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
      scoring: Scoring(homeTeamScore: 0, awayTeamScore: 0),
    );

    previousComp = DAUComp(
      dbkey: 'comp-0',
      name: 'Previous Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl-0'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl-0'),
      daurounds: const [],
    );

    currentComp = DAUComp(
      dbkey: 'comp-1',
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );

    currentTipper = Tipper(
      dbkey: 'tipper-1',
      compsPaidFor: [currentComp],
      authuid: 'auth-1',
      email: 'tipper@example.com',
      name: 'Tipper',
      tipperRole: TipperRole.tipper,
    );

    currentLadder = buildLadder([game.homeTeam.dbkey, game.awayTeam.dbkey]);

    when(
      () => mockDauCompsViewModel.getOrCalculateLeagueLadder(
        League.nrl,
        forceRecalculate: any(named: 'forceRecalculate'),
      ),
    ).thenAnswer((_) async => currentLadder);
    when(() => mockDauCompsViewModel.leagueLadderRevision)
        .thenReturn(ladderRevision);
    when(() => mockDauCompsViewModel.statsViewModel).thenReturn(null);
    when(() => mockTipsViewModel.tipFor(any(), any())).thenReturn(null);
    when(() => mockDauCompsViewModel.selectedTipperTipsViewModel)
        .thenReturn(null);

    di.registerSingleton<DAUCompsViewModel>(mockDauCompsViewModel);
    di.registerSingleton<TipSubmitter>(testTipSubmitter());
    final MockTippersViewModel tippers = MockTippersViewModel();
    when(() => tippers.inGodMode).thenReturn(false);
    when(() => tippers.authenticatedTipper).thenReturn(null);
    di.registerSingleton<TippersViewModel>(tippers);
  });

  tearDown(() async {
    await di.reset();
  });

  testWidgets('uses cached ladder from DAUCompsViewModel to render ranks', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GameListItem(
            layout: testTipsCardLayout(),
            game: game,
            currentTipper: currentTipper,
            currentDAUComp: currentComp,
            allTipsViewModel: mockTipsViewModel,
            isPercentStatsPage: false,
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    expect(find.textContaining('1st', findRichText: true), findsOneWidget);
    expect(find.textContaining('2nd', findRichText: true), findsOneWidget);
    verify(
      () => mockDauCompsViewModel.getOrCalculateLeagueLadder(
        League.nrl,
        forceRecalculate: false,
      ),
    ).called(1);
    verify(() => mockDauCompsViewModel.leagueLadderRevision).called(1);
    // The tips tab reads its stats from here too.
    verify(() => mockDauCompsViewModel.statsViewModel)
        .called(greaterThanOrEqualTo(1));
    verifyNoMoreInteractions(mockDauCompsViewModel);
  });

  testWidgets('refetches ladder ranks when the displayed comp changes', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GameListItem(
            layout: testTipsCardLayout(),
            game: game,
            currentTipper: currentTipper,
            currentDAUComp: previousComp,
            allTipsViewModel: mockTipsViewModel,
            isPercentStatsPage: false,
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    expect(find.textContaining('1st', findRichText: true), findsOneWidget);
    expect(find.textContaining('2nd', findRichText: true), findsOneWidget);

    currentLadder = buildLadder([
      'nrl-filler-1',
      'nrl-filler-2',
      'nrl-filler-3',
      game.awayTeam.dbkey,
      'nrl-filler-4',
      'nrl-filler-5',
      game.homeTeam.dbkey,
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GameListItem(
            layout: testTipsCardLayout(),
            game: game,
            currentTipper: currentTipper,
            currentDAUComp: currentComp,
            allTipsViewModel: mockTipsViewModel,
            isPercentStatsPage: false,
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    expect(find.textContaining('4th', findRichText: true), findsOneWidget);
    expect(find.textContaining('7th', findRichText: true), findsOneWidget);
    expect(find.textContaining('1st', findRichText: true), findsNothing);
    expect(find.textContaining('2nd', findRichText: true), findsNothing);
    verify(
      () => mockDauCompsViewModel.getOrCalculateLeagueLadder(
        League.nrl,
        forceRecalculate: false,
      ),
    ).called(2);
  });

  testWidgets(
    'refetches ladder ranks when fixture scores invalidate the ladder',
    (tester) async {
      Widget buildSubject() => MaterialApp(
        home: Scaffold(
          body: GameListItem(
            layout: testTipsCardLayout(),
            game: game,
            currentTipper: currentTipper,
            currentDAUComp: currentComp,
            allTipsViewModel: mockTipsViewModel,
            isPercentStatsPage: false,
          ),
        ),
      );

      await tester.pumpWidget(buildSubject());
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('1st', findRichText: true), findsOneWidget);
      expect(find.textContaining('2nd', findRichText: true), findsOneWidget);

      currentLadder = buildLadder([
        'nrl-filler-1',
        'nrl-filler-2',
        game.awayTeam.dbkey,
        'nrl-filler-3',
        game.homeTeam.dbkey,
      ]);
      ladderRevision.value++;

      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('3rd', findRichText: true), findsOneWidget);
      expect(find.textContaining('5th', findRichText: true), findsOneWidget);
      expect(find.textContaining('1st', findRichText: true), findsNothing);
      expect(find.textContaining('2nd', findRichText: true), findsNothing);
    },
  );

  testWidgets('replaces percentage spinners when game stats arrive', (
    tester,
  ) async {
    final statsViewModel = MockStatsViewModel();
    when(() => mockDauCompsViewModel.statsViewModel).thenReturn(statsViewModel);
    // How the field tipped exists only once tipping has closed.
    final closedGame = _closedGameLike(game);
    GameStatsEntry? gameStatsEntry;
    var loadState = GameStatsLoadState.notRequested;
    late VoidCallback statsListener;
    when(() => statsViewModel.addListener(any())).thenAnswer((invocation) {
      statsListener = invocation.positionalArguments[0] as VoidCallback;
    });
    when(() => statsViewModel.removeListener(any())).thenReturn(null);
    when(() => statsViewModel.gameStatsEntryFor(closedGame))
        .thenAnswer((_) => gameStatsEntry);
    when(() => statsViewModel.gameStatsLoadStateFor(closedGame))
        .thenAnswer((_) => loadState);
    when(() => statsViewModel.getGamesStatsEntry(closedGame, false))
        .thenAnswer((_) {
          loadState = GameStatsLoadState.loading;
        });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GameListItem(
            layout: testTipsCardLayout(percentStats: true),
            game: closedGame,
            currentTipper: currentTipper,
            currentDAUComp: currentComp,
            allTipsViewModel: mockTipsViewModel,
            isPercentStatsPage: true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNWidgets(5));
    expect(find.text('?'), findsNothing);
    verify(() => statsViewModel.getGamesStatsEntry(closedGame, false))
        .called(1);
    final percentCard = tester.widget<AdaptiveTipsCard>(
      find.byType(AdaptiveTipsCard),
    );
    expect(percentCard.onTip, isNull, reason: 'no tipping from the stats tab');
    expect(percentCard.activePanel, TipsPanel.percentages);

    gameStatsEntry = GameStatsEntry(
      percentages: const TipPercentages(
        homeMargin: 0.035,
        home: 0.772,
        draw: 0,
        away: 0.193,
        awayMargin: 0,
      ),
      averagePoints: 1.25,
      averagePointsTipCount: 57,
    );
    loadState = GameStatsLoadState.resolved;
    statsListener();
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('3.5%'), findsOneWidget);
    expect(find.text('77.2%'), findsOneWidget);
    expect(find.text('0.0%'), findsNWidgets(2));
    expect(find.text('19.3%'), findsOneWidget);
  });

  testWidgets(
    'repairs an incomplete first percentage card with a direct stats read',
    (tester) async {
      final statsViewModel = MockStatsViewModel();
      when(() => mockDauCompsViewModel.statsViewModel)
          .thenReturn(statsViewModel);
      // How the field tipped exists only once tipping has closed.
      final closedGame = _closedGameLike(game);
      GameStatsEntry? gameStatsEntry = GameStatsEntry();
      var loadState = GameStatsLoadState.notRequested;
      late VoidCallback statsListener;
      final directEntry = GameStatsEntry(
        percentages: const TipPercentages(
          homeMargin: 0.035,
          home: 0.772,
          draw: 0,
          away: 0.193,
          awayMargin: 0,
        ),
        averagePoints: 1.25,
        averagePointsTipCount: 57,
      );
      when(() => statsViewModel.addListener(any())).thenAnswer((invocation) {
        statsListener = invocation.positionalArguments[0] as VoidCallback;
      });
      when(() => statsViewModel.removeListener(any())).thenReturn(null);
      when(() => statsViewModel.gameStatsEntryFor(closedGame))
          .thenAnswer((_) => gameStatsEntry);
      when(() => statsViewModel.gameStatsLoadStateFor(closedGame))
          .thenAnswer((_) => loadState);
      when(() => statsViewModel.getGamesStatsEntry(closedGame, false))
          .thenAnswer((_) {
            loadState = GameStatsLoadState.loading;
          });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GameListItem(
              layout: testTipsCardLayout(percentStats: true),
              game: closedGame,
              currentTipper: currentTipper,
              currentDAUComp: currentComp,
              allTipsViewModel: mockTipsViewModel,
              isPercentStatsPage: true,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNWidgets(5));
      expect(find.text('?'), findsNothing);
      verify(() => statsViewModel.getGamesStatsEntry(closedGame, false))
          .called(1);

      gameStatsEntry = directEntry;
      loadState = GameStatsLoadState.resolved;
      statsListener();
      await tester.pump();

      expect(find.text('3.5%'), findsOneWidget);
      expect(find.text('77.2%'), findsOneWidget);
      expect(find.text('19.3%'), findsOneWidget);
    },
  );

  testWidgets(
    'shows question marks after percentage stats resolve unavailable',
    (tester) async {
      final statsViewModel = MockStatsViewModel();
      when(() => mockDauCompsViewModel.statsViewModel)
          .thenReturn(statsViewModel);
      var loadState = GameStatsLoadState.notRequested;
      late VoidCallback statsListener;
      when(() => statsViewModel.addListener(any())).thenAnswer((invocation) {
        statsListener = invocation.positionalArguments[0] as VoidCallback;
      });
      when(() => statsViewModel.removeListener(any())).thenReturn(null);
      when(() => statsViewModel.gameStatsEntryFor(game)).thenReturn(null);
      when(() => statsViewModel.gameStatsLoadStateFor(game))
          .thenAnswer((_) => loadState);
      when(() => statsViewModel.getGamesStatsEntry(game, false))
          .thenAnswer((_) {
            loadState = GameStatsLoadState.loading;
          });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GameListItem(
              layout: testTipsCardLayout(percentStats: true),
              game: game,
              currentTipper: currentTipper,
              currentDAUComp: currentComp,
              allTipsViewModel: mockTipsViewModel,
              isPercentStatsPage: true,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNWidgets(5));
      expect(find.text('?'), findsNothing);
      verify(() => statsViewModel.getGamesStatsEntry(game, false)).called(1);

      loadState = GameStatsLoadState.resolved;
      statsListener();
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('?'), findsNWidgets(5));
    },
  );

  testWidgets('requests percentage stats when stats view model becomes ready', (
    tester,
  ) async {
    final statsViewModel = MockStatsViewModel();
    final currentStatsViewModel = ValueNotifier<StatsViewModel?>(null);
    addTearDown(currentStatsViewModel.dispose);
    when(() => mockDauCompsViewModel.statsViewModel)
        .thenAnswer((_) => currentStatsViewModel.value);
    when(() => statsViewModel.addListener(any())).thenReturn(null);
    when(() => statsViewModel.removeListener(any())).thenReturn(null);
    when(() => statsViewModel.gameStatsEntryFor(game)).thenReturn(null);
    when(() => statsViewModel.gameStatsLoadStateFor(game))
        .thenReturn(GameStatsLoadState.notRequested);

    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<StatsViewModel?>(
          valueListenable: currentStatsViewModel,
          builder: (context, _, child) {
            return Scaffold(
              body: GameListItem(
                layout: testTipsCardLayout(percentStats: true),
                game: game,
                currentTipper: currentTipper,
                currentDAUComp: currentComp,
                allTipsViewModel: mockTipsViewModel,
                isPercentStatsPage: true,
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();

    verifyNever(() => statsViewModel.getGamesStatsEntry(game, false));

    currentStatsViewModel.value = statsViewModel;
    await tester.pump();
    await tester.pump();

    verify(() => statsViewModel.getGamesStatsEntry(game, false)).called(1);
  });

  testWidgets('requests percentage stats again when the comp changes', (
    tester,
  ) async {
    StatsViewModel stubbedStats() {
      final stats = MockStatsViewModel();
      when(() => stats.addListener(any())).thenReturn(null);
      when(() => stats.removeListener(any())).thenReturn(null);
      when(() => stats.gameStatsEntryFor(game)).thenReturn(null);
      when(() => stats.gameStatsLoadStateFor(game))
          .thenReturn(GameStatsLoadState.notRequested);
      return stats;
    }

    final firstCompStats = stubbedStats();
    final secondCompStats = stubbedStats();
    final currentStatsViewModel = ValueNotifier<StatsViewModel>(firstCompStats);
    addTearDown(currentStatsViewModel.dispose);
    when(() => mockDauCompsViewModel.statsViewModel)
        .thenAnswer((_) => currentStatsViewModel.value);

    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<StatsViewModel>(
          valueListenable: currentStatsViewModel,
          builder: (context, _, child) => Scaffold(
            body: GameListItem(
              layout: testTipsCardLayout(percentStats: true),
              game: game,
              currentTipper: currentTipper,
              currentDAUComp: currentComp,
              allTipsViewModel: mockTipsViewModel,
              isPercentStatsPage: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    verify(() => firstCompStats.getGamesStatsEntry(game, false)).called(1);

    currentStatsViewModel.value = secondCompStats;
    await tester.pump();

    verify(() => secondCompStats.getGamesStatsEntry(game, false)).called(1);
    verifyNever(() => firstCompStats.getGamesStatsEntry(game, false));
  });

  testWidgets('does not show an endless spinner when an untipped game starts', (
    tester,
  ) async {
    Widget buildSubject() {
      return MaterialApp(
        home: Scaffold(
          body: GameListItem(
            layout: testTipsCardLayout(),
            game: game,
            currentTipper: currentTipper,
            currentDAUComp: currentComp,
            allTipsViewModel: mockTipsViewModel,
            isPercentStatsPage: false,
          ),
        ),
      );
    }

    await tester.pumpWidget(buildSubject());
    await tester.pump();
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);

    game = Game(
      dbkey: game.dbkey,
      league: game.league,
      homeTeam: game.homeTeam,
      awayTeam: game.awayTeam,
      location: game.location,
      startTimeUTC: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
      fixtureRoundNumber: game.fixtureRoundNumber,
      fixtureMatchNumber: game.fixtureMatchNumber,
      scoring: game.scoring,
    );
    await tester.pumpWidget(buildSubject());
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets(
    'shows interim banner for crowdsourced scores even after live window',
    (tester) async {
      final liveScoredGame = Game(
        dbkey: 'nrl-01-002',
        league: League.nrl,
        homeTeam: game.homeTeam,
        awayTeam: game.awayTeam,
        location: game.location,
        startTimeUTC: DateTime.now().toUtc().subtract(const Duration(days: 1)),
        fixtureRoundNumber: 1,
        fixtureMatchNumber: 2,
        scoring: Scoring(
          homeTeamScore: null,
          awayTeamScore: null,
          crowdSourcedScores: [
            CrowdSourcedScore(
              DateTime.now().toUtc(),
              ScoringTeam.home,
              currentTipper.dbkey ??
                  fail('The current tipper has no database key'),
              20,
              false,
            ),
          ],
        ),
      );

      currentLadder = buildLadder([
        liveScoredGame.homeTeam.dbkey,
        liveScoredGame.awayTeam.dbkey,
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GameListItem(
              layout: testTipsCardLayout(),
              game: liveScoredGame,
              currentTipper: currentTipper,
              currentDAUComp: currentComp,
              allTipsViewModel: mockTipsViewModel,
              isPercentStatsPage: false,
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump();

      expect(_findBanner('* Interim'), findsOneWidget);
      expect(_findBanner('Live'), findsNothing);
    },
  );

  testWidgets('a live score put on the same game in place shows when the '
      'list rebuilds the card', (tester) async {
    CrowdSourcedScore homeScore(int score) => CrowdSourcedScore(
      DateTime.now().toUtc(),
      ScoringTeam.home,
      currentTipper.dbkey ?? fail('The current tipper has no database key'),
      score,
      false,
    );
    final liveGame = Game(
      dbkey: 'nrl-01-003',
      league: League.nrl,
      homeTeam: game.homeTeam,
      awayTeam: game.awayTeam,
      location: game.location,
      startTimeUTC: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 3,
      scoring: Scoring(crowdSourcedScores: [homeScore(20)]),
    );
    Widget subject() => MaterialApp(
      home: Scaffold(
        body: GameListItem(
          layout: testTipsCardLayout(),
          game: liveGame,
          currentTipper: currentTipper,
          currentDAUComp: currentComp,
          allTipsViewModel: mockTipsViewModel,
          isPercentStatsPage: false,
        ),
      ),
    );
    int? homeShown() => tester
        .widget<AdaptiveTipsCard>(find.byType(AdaptiveTipsCard))
        .data
        .home
        .score;

    await tester.pumpWidget(subject());
    await tester.pump();
    expect(homeShown(), 20);

    // As LiveScoresController does, then the list rebuilds the same card.
    liveGame.scoring?.crowdSourcedScores = [homeScore(26)];
    await tester.pumpWidget(subject());
    await tester.pump();

    expect(homeShown(), 26);
  });

  testWidgets('hides interim banner once fixture scores are available', (
    tester,
  ) async {
    final finalScoredGame = Game(
      dbkey: 'nrl-01-003',
      league: League.nrl,
      homeTeam: game.homeTeam,
      awayTeam: game.awayTeam,
      location: game.location,
      startTimeUTC: DateTime.now().toUtc().subtract(const Duration(days: 1)),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 3,
      scoring: Scoring(
        homeTeamScore: 28,
        awayTeamScore: 18,
        crowdSourcedScores: [
          CrowdSourcedScore(
            DateTime.now().toUtc(),
            ScoringTeam.home,
            currentTipper.dbkey ??
                fail('The current tipper has no database key'),
            20,
            false,
          ),
        ],
      ),
    );

    currentLadder = buildLadder([
      finalScoredGame.homeTeam.dbkey,
      finalScoredGame.awayTeam.dbkey,
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GameListItem(
            layout: testTipsCardLayout(),
            game: finalScoredGame,
            currentTipper: currentTipper,
            currentDAUComp: currentComp,
            allTipsViewModel: mockTipsViewModel,
            isPercentStatsPage: false,
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    expect(_findBanner('* Interim'), findsNothing);
  });

  group('tips tab average points', () {
    late Game finishedGame;
    late MockStatsViewModel statsViewModel;
    late VoidCallback statsListener;
    late Tip tip;
    GameStatsEntry? gameStatsEntry;

    setUp(() {
      finishedGame = Game(
        dbkey: game.dbkey,
        league: game.league,
        homeTeam: game.homeTeam,
        awayTeam: game.awayTeam,
        location: game.location,
        startTimeUTC: DateTime.now().toUtc().subtract(const Duration(days: 2)),
        fixtureRoundNumber: game.fixtureRoundNumber,
        fixtureMatchNumber: game.fixtureMatchNumber,
        scoring: Scoring(homeTeamScore: 24, awayTeamScore: 12),
      );
      tip = Tip(
        game: finishedGame,
        tipper: currentTipper,
        tip: GameResult.b,
        submittedTimeUTC: DateTime.now().toUtc().subtract(
          const Duration(days: 3),
        ),
      );
      when(() => mockTipsViewModel.tipFor(any(), any())).thenReturn(tip);

      gameStatsEntry = null;
      statsViewModel = MockStatsViewModel();
      when(() => statsViewModel.addListener(any())).thenAnswer((invocation) {
        statsListener = invocation.positionalArguments[0] as VoidCallback;
      });
      when(() => statsViewModel.removeListener(any())).thenReturn(null);
      when(() => statsViewModel.gameStatsEntryFor(finishedGame))
          .thenAnswer((_) => gameStatsEntry);
      when(() => mockDauCompsViewModel.statsViewModel)
          .thenReturn(statsViewModel);
    });

    Widget buildSubject() {
      return MaterialApp(
        home: Scaffold(
          body: GameListItem(
            layout: testTipsCardLayout(),
            game: finishedGame,
            currentTipper: currentTipper,
            currentDAUComp: currentComp,
            allTipsViewModel: mockTipsViewModel,
            isPercentStatsPage: false,
          ),
        ),
      );
    }

    String averageLine(WidgetTester tester) {
      return tester
          .widgetList<RichText>(find.byType(RichText))
          .map((richText) => richText.text.toPlainText())
          .singleWhere((text) => text.contains('Avg Points:'))
          .replaceAll(' ', ' ');
    }

    testWidgets('shows the average from the stats view model', (tester) async {
      gameStatsEntry = GameStatsEntry(
        averagePoints: 1.5,
        averagePointsTipCount: 40,
      );

      await tester.pumpWidget(buildSubject());
      await tester.pump();

      expect(
        averageLine(tester),
        'Avg Points: 1.5 / ${tip.getMaxPointsCalculated()}',
      );
    });

    testWidgets('fills in the average when the stats arrive later', (
      tester,
    ) async {
      await tester.pumpWidget(buildSubject());
      await tester.pump();

      expect(
        averageLine(tester),
        'Avg Points: ? / ${tip.getMaxPointsCalculated()}',
      );

      gameStatsEntry = GameStatsEntry(
        averagePoints: 0.75,
        averagePointsTipCount: 40,
      );
      statsListener();
      await tester.pump();

      expect(
        averageLine(tester),
        'Avg Points: 0.75 / ${tip.getMaxPointsCalculated()}',
      );
    });

    testWidgets('a rebuild for new stats keeps the panel the tipper chose', (
      tester,
    ) async {
      await tester.pumpWidget(buildSubject());
      await tester.pump();
      AdaptiveTipsCard card() =>
          tester.widget<AdaptiveTipsCard>(find.byType(AdaptiveTipsCard));
      expect(card().activePanel, TipsPanel.result);

      card().onPanelChanged(TipsPanel.info);
      statsListener();
      await tester.pump();
      expect(card().activePanel, TipsPanel.info);
    });

    testWidgets('does not request stats from the tips tab', (tester) async {
      await tester.pumpWidget(buildSubject());
      await tester.pump();

      verifyNever(() => statsViewModel.getGamesStatsEntry(finishedGame, any()));
    });
  });

  group('what the card is handed', () {
    late List<Route<Object?>> pushed;

    Widget subjectFor(Game shown, {Tipper? tipper}) {
      pushed = [];
      return MaterialApp(
        navigatorObservers: [_PushRecorder(pushed)],
        home: Scaffold(
          body: GameListItem(
            layout: testTipsCardLayout(),
            game: shown,
            currentTipper: tipper ?? currentTipper,
            currentDAUComp: currentComp,
            allTipsViewModel: mockTipsViewModel,
            isPercentStatsPage: false,
          ),
        ),
      );
    }

    AdaptiveTipsCard card(WidgetTester tester) =>
        tester.widget<AdaptiveTipsCard>(find.byType(AdaptiveTipsCard));

    Game startedAgo(Duration ago) => Game(
      dbkey: game.dbkey,
      league: game.league,
      homeTeam: game.homeTeam,
      awayTeam: game.awayTeam,
      location: game.location,
      startTimeUTC: DateTime.now().toUtc().subtract(ago),
      fixtureRoundNumber: game.fixtureRoundNumber,
      fixtureMatchNumber: game.fixtureMatchNumber,
      scoring: Scoring(),
    );

    Tip tipOn(Game tipped) => Tip(
      game: tipped,
      tipper: currentTipper,
      tip: GameResult.a,
      submittedTimeUTC: DateTime.now().toUtc().subtract(
        const Duration(days: 1),
      ),
    );

    testWidgets('the chosen panel is kept across rebuilds, and one the card '
        'no longer has falls back to the first', (tester) async {
      await tester.pumpWidget(subjectFor(game));
      await tester.pump();
      expect(card(tester).activePanel, TipsPanel.tips);

      card(tester).onPanelChanged(TipsPanel.info);
      // A ladder change rebuilds the item.
      ladderRevision.value++;
      await tester.pump();
      await tester.pump();
      expect(card(tester).activePanel, TipsPanel.info);

      card(tester).onPanelChanged(TipsPanel.percentages);
      ladderRevision.value++;
      await tester.pump();
      await tester.pump();
      expect(card(tester).activePanel, TipsPanel.tips);
    });

    testWidgets('a rebuild of the list keeps the chosen panel and the '
        'ranks', (tester) async {
      await tester.pumpWidget(subjectFor(game));
      await tester.pump();
      await tester.pump();
      expect(card(tester).data.home.rank, '1st');

      card(tester).onPanelChanged(TipsPanel.info);
      await tester.pumpWidget(subjectFor(game));
      await tester.pump();
      expect(card(tester).activePanel, TipsPanel.info);
      expect(card(tester).data.home.rank, '1st');
    });

    testWidgets('a tip goes through the usual submit, which explains '
        'read-only mode', (tester) async {
      final Tipper anonymous = Tipper(
        dbkey: 'anon',
        compsPaidFor: const [],
        authuid: 'auth-anon',
        email: null,
        name: 'Anon',
        tipperRole: TipperRole.tipper,
        isAnonymous: true,
      );
      await tester.pumpWidget(subjectFor(game, tipper: anonymous));
      await tester.pump();

      final onTip = card(tester).onTip;
      expect(onTip, isNotNull);
      onTip?.call(GameResult.a);
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Read-only mode'), findsOneWidget);
    });

    testWidgets('the matchup of a game not yet played opens the two teams on '
        'the ladder, under this game\'s logo tags', (tester) async {
      await tester.pumpWidget(subjectFor(game));
      await tester.pump();

      card(tester).onMatchup?.call();
      expect(pushed, hasLength(2), reason: 'the home route, then the ladder');
      final page = ((pushed.last as MaterialPageRoute<Object?>).builder(
        tester.element(find.byType(GameListItem)),
      ) as AppPageWidth).child;
      expect(page, isA<LeagueLadderPage>());
      final ladder = page as LeagueLadderPage;
      expect(ladder.league, League.nrl);
      expect(ladder.teamDbKeysToDisplay, ['nrl-home', 'nrl-away']);
      expect(ladder.customTitle, 'League Leaderboard comparison.');
      expect(ladder.heroTags, {
        'nrl-home': tipsCardHeroTag(
          gameDbKey: game.dbkey,
          teamDbKey: 'nrl-home',
        ),
        'nrl-away': tipsCardHeroTag(
          gameDbKey: game.dbkey,
          teamDbKey: 'nrl-away',
        ),
      });
    });

    testWidgets('the matchup of a game under way that the tipper tipped '
        'opens live scoring', (tester) async {
      final live = startedAgo(const Duration(minutes: 30));
      when(() => mockTipsViewModel.tipFor(any(), any()))
          .thenReturn(tipOn(live));
      await tester.pumpWidget(subjectFor(live));
      await tester.pump();

      card(tester).onMatchup?.call();
      await tester.pumpAndSettle();
      expect(find.byType(LiveScoringModal), findsOneWidget);
      expect(pushed.whereType<MaterialPageRoute<Object?>>(), hasLength(1));
    });

    testWidgets('live scoring waits until tipping has closed', (tester) async {
      final justStarted = startedAgo(const Duration(seconds: 10));
      when(() => mockTipsViewModel.tipFor(any(), any()))
          .thenReturn(tipOn(justStarted));
      await tester.pumpWidget(subjectFor(justStarted));
      await tester.pump();

      card(tester).onMatchup?.call();
      await tester.pumpAndSettle();
      expect(find.byType(LiveScoringModal), findsNothing);
      expect(
        find.text(
          'Live scoring is not open yet. Please try again in a moment.',
        ),
        findsOneWidget,
      );
      expect(pushed, hasLength(1));
    });

    testWidgets('a tipped game not yet under way opens the ladder', (
      tester,
    ) async {
      when(() => mockTipsViewModel.tipFor(any(), any()))
          .thenReturn(tipOn(game));
      await tester.pumpWidget(subjectFor(game));
      await tester.pump();

      card(tester).onMatchup?.call();
      expect(pushed, hasLength(2), reason: 'the home route, then the ladder');
    });

    testWidgets('the ranks show dashes while the ladder loads', (tester) async {
      final ladder = Completer<LeagueLadder?>();
      when(
        () => mockDauCompsViewModel.getOrCalculateLeagueLadder(
          League.nrl,
          forceRecalculate: any(named: 'forceRecalculate'),
        ),
      ).thenAnswer((_) => ladder.future);
      await tester.pumpWidget(subjectFor(game));
      await tester.pump();
      expect(card(tester).data.home.rank, '--');
      expect(card(tester).data.away.rank, '--');

      ladder.complete(currentLadder);
      await tester.pump();
      await tester.pump();
      expect(card(tester).data.home.rank, '1st');
      expect(card(tester).data.away.rank, '2nd');
    });

    testWidgets('a game under way that the tipper did not tip opens the '
        'ladder', (tester) async {
      await tester.pumpWidget(
        subjectFor(startedAgo(const Duration(minutes: 30))),
      );
      await tester.pump();

      card(tester).onMatchup?.call();
      expect(pushed, hasLength(2));
      expect(find.byType(LiveScoringModal), findsNothing);
    });

    testWidgets('the interim score opens the list of games using them', (
      tester,
    ) async {
      final stats = MockStatsViewModel();
      when(() => stats.gamesWithLiveScores).thenReturn(const []);
      when(() => mockDauCompsViewModel.statsViewModel).thenReturn(stats);
      await tester.pumpWidget(subjectFor(game));
      await tester.pump();

      card(tester).onInterimScore?.call();
      await tester.pumpAndSettle();
      expect(find.text('Games using interim scores'), findsOneWidget);
    });
  });
}

class _PushRecorder extends NavigatorObserver {
  _PushRecorder(this.pushed);

  final List<Route<Object?>> pushed;

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) =>
      pushed.add(route);
}

Finder _findBanner(String message) {
  return find.byWidgetPredicate(
    (widget) => widget is Banner && widget.message == message,
  );
}
