import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/scoring_roundwinners.dart';
import 'package:daufootytipping/models/scoring_leaderboard.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/team_game_history_item.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_league_ladder_historical.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_compleaderboard.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundgamescoresfortipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundleaderboard.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundmissingtipsstats.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundpointsfortipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundwinners.dart';
import 'package:daufootytipping/pages/user_home/user_home_team_games_history_page.dart';
import 'package:daufootytipping/services/stats_standings_calculator.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/teams_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../../support/load_tips_fonts.dart';
import '../../support/app_controls_test_app.dart';
import '../../support/seed_team_logos.dart';

class MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class MockGamesViewModel extends Mock implements GamesViewModel {}

class MockStatsViewModel extends Mock implements StatsViewModel {}

class MockTeamsViewModel extends Mock implements TeamsViewModel {}

class MockTippersViewModel extends Mock implements TippersViewModel {}

class MockTableTipsViewModel extends Mock implements TipsViewModel {}

/// The table's sort callback, which a sortable table must have.
void Function(int column, bool ascending) sortOf(AppTable table) =>
    table.onSort ?? fail('The table is not sortable');

/// The text of a cell that shows text.
String textOf(AppCell cell) => cell.text ?? fail('The cell has no text');

/// The tap callback of a row that opens something.
VoidCallback tapOf(AppRow row) => row.onTap ?? fail('The row is not tappable');

class _StatsTableTestEnv {
  final MockDAUCompsViewModel dauCompsViewModel = MockDAUCompsViewModel();
  final MockGamesViewModel gamesViewModel = MockGamesViewModel();
  final MockStatsViewModel statsViewModel = MockStatsViewModel();
  final MockTeamsViewModel teamsViewModel = MockTeamsViewModel();
  final MockTippersViewModel tippersViewModel = MockTippersViewModel();
  List<LeaderboardEntry> compLeaderboard = const [];
  Map<int, List<RoundWinnerEntry>> roundWinners = const {};
  Map<int, Map<Tipper, RoundStats>> roundLeaderboards = const {};
  Map<int, Map<Tipper, RoundStats>> roundStatsByRound = const {};
  final DAUComp selectedComp = DAUComp(
    dbkey: 'comp-2026',
    name: 'Test Competition 2026',
    aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
    nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
    daurounds: <DAURound>[],
  );
  final Team homeTeam = Team(
    dbkey: 'nrl-home',
    name: 'Home Team',
    league: League.nrl,
  );
  final Team awayTeam = Team(
    dbkey: 'nrl-away',
    name: 'Away Team',
    league: League.nrl,
  );
  final Tipper selectedTipper = Tipper(
    dbkey: 'tipper-1',
    compsPaidFor: <DAUComp>[],
    authuid: 'auth-1',
    email: 'tipper@example.com',
    name: 'Test Tipper',
    tipperRole: TipperRole.tipper,
  );
}

Future<_StatsTableTestEnv> _setUpStatsTableEnv() async {
  await di.reset();
  registerAppControlsViewModel();
  registerSeedTeamLogos();
  di.allowReassignment = true;

  final env = _StatsTableTestEnv();

  when(() => env.dauCompsViewModel.addListener(any())).thenAnswer((_) {});
  when(() => env.dauCompsViewModel.removeListener(any())).thenAnswer((_) {});
  when(() => env.dauCompsViewModel.selectedDAUComp)
      .thenReturn(env.selectedComp);
  when(() => env.dauCompsViewModel.isSelectedCompActiveComp()).thenReturn(true);
  when(() => env.dauCompsViewModel.gamesViewModel).thenReturn(null);
  when(() => env.dauCompsViewModel.statsViewModel)
      .thenReturn(env.statsViewModel);

  when(() => env.statsViewModel.addListener(any())).thenAnswer((_) {});
  when(() => env.statsViewModel.removeListener(any())).thenAnswer((_) {});
  when(() => env.statsViewModel.standings).thenAnswer(
    (_) => Standings(
      compLeaderboard: env.compLeaderboard,
      roundWinners: env.roundWinners,
      roundLeaderboards: env.roundLeaderboards,
      roundStatsByRound: env.roundStatsByRound,
    ),
  );
  when(() => env.statsViewModel.hasLiveScoresInUse).thenReturn(false);

  when(() => env.tippersViewModel.selectedTipper)
      .thenReturn(env.selectedTipper);

  di.registerSingleton<DAUCompsViewModel>(env.dauCompsViewModel);
  di.registerSingleton<TippersViewModel>(env.tippersViewModel);
  return env;
}

Map<Tipper, RoundStats> _populateRound(_StatsTableTestEnv env) {
  final data = <Tipper, RoundStats>{};
  for (var i = 0; i < 24; i++) {
    final tipper = i == 0
        ? env.selectedTipper
        : Tipper(
            dbkey: 'member-$i',
            compsPaidFor: <DAUComp>[],
            authuid: 'auth-member-$i',
            email: 'member-$i@example.com',
            name: i == 1 ? 'Alexandra Long Tipper Name' : 'Member $i',
            tipperRole: TipperRole.tipper,
          );
    data[tipper] = RoundStats.fromJson({
      'aS': 24 - i,
      'nS': 30 - i,
      'aMt': i % 4,
      'nMt': i % 3,
      'aMu': i % 2,
      'nMu': i % 3,
    })..rank = i + 1;
  }
  env.roundLeaderboards = {
    for (final round in const [1, 2, 24, 25]) round: data,
  };
  return data;
}

Future<void> _pumpRound(
  WidgetTester tester, {
  double width = 360,
  double height = 800,
  double scale = 1,
  int round = 1,
  Widget? page,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child ?? fail('MaterialApp built no child'),
      ),
      home: RepaintBoundary(
        key: const Key('round-page'),
        child: page ?? StatRoundLeaderboard(round),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Map<int, List<RoundWinnerEntry>> _populateWinners(_StatsTableTestEnv env) {
  final tippers = _populateRound(env).keys.take(2).toList();
  final winners = <int, List<RoundWinnerEntry>>{
    for (var round = 24; round >= 1; round--)
      round: [
        for (final tipper in tippers)
          RoundWinnerEntry(
            roundNumber: round,
            tipper: tipper,
            total: 54,
            nRL: 30,
            aFL: 24,
            aflMargins: 2,
            nrlMargins: 3,
            aflUPS: 1,
            nrlUPS: 2,
          ),
      ],
  };
  env.roundWinners = winners;
  return winners;
}

Map<Tipper, RoundStats> _populateMissing(_StatsTableTestEnv env) {
  final data = _populateRound(env);
  var i = 0;
  for (final stats in data.values) {
    stats.nrlTipsOutstanding = i % 5;
    stats.aflTipsOutstanding = i % 7;
    i++;
  }
  return data;
}

List<RoundStats> _populatePoints(_StatsTableTestEnv env) {
  env.selectedComp.daurounds.add(
    DAURound(
      dAUroundNumber: 24,
      firstGameKickOffUTC: DateTime.utc(2025),
      lastGameKickOffUTC: DateTime.utc(2025),
    ),
  );
  final points = [
    for (var round = 1; round <= 24; round++)
      RoundStats.fromJson({
        'nbr': round,
        'aS': round,
        'nS': 30 - round,
        'aMt': round % 3,
        'nMt': round % 4,
        'aMu': round % 2,
        'nMu': round % 5,
      }),
  ];
  for (final point in points) {
    point.rank = point.roundNumber % 5 + 1;
  }
  env.roundStatsByRound = {
    for (final point in points) point.roundNumber: {env.selectedTipper: point},
  };
  return points;
}

(Widget, List<Game>, MockTableTipsViewModel) _populateGameScores(
  _StatsTableTestEnv env, {
  DateTime? kickoff,
}) {
  final start = kickoff ?? DateTime.utc(2025);
  final tips = MockTableTipsViewModel();
  when(() => tips.addListener(any())).thenAnswer((_) {});
  when(() => tips.removeListener(any())).thenAnswer((_) {});
  when(() => tips.dispose()).thenAnswer((_) {});
  when(() => tips.initialLoadCompleted).thenAnswer((_) async {});
  when(() => tips.watchGames(any())).thenAnswer((_) async {});
  final games = [
    for (var i = 0; i < 20; i++)
      Game(
        dbkey: 'game-$i',
        league: i < 10 ? League.nrl : League.afl,
        homeTeam: env.homeTeam,
        awayTeam: env.awayTeam,
        location: 'Test Ground',
        startTimeUTC: start,
        fixtureRoundNumber: 1,
        fixtureMatchNumber: i + 1,
        scoring: Scoring(homeTeamScore: 40 + i, awayTeamScore: 10),
      ),
  ];
  for (final game in games) {
    final tip = Tip(
      game: game,
      tipper: env.selectedTipper,
      tip: GameResult.a,
      submittedTimeUTC: DateTime.utc(2024),
    );
    when(() => tips.findTip(game, env.selectedTipper))
        .thenAnswer((_) async => tip);
  }
  final round = DAURound(
    dAUroundNumber: 1,
    firstGameKickOffUTC: start,
    lastGameKickOffUTC: start,
    games: games,
  );
  env.selectedComp.daurounds.add(round);
  when(() => env.dauCompsViewModel.gamesViewModel)
      .thenReturn(env.gamesViewModel);
  when(() => env.dauCompsViewModel.groupGamesIntoLeagues(round)).thenAnswer(
    (_) => {
      League.nrl: games.take(10).toList(),
      League.afl: games.skip(10).toList(),
    },
  );
  return (
    StatRoundGameScoresForTipper(
      env.selectedTipper,
      1,
      createTipsViewModel: (_, _) => tips,
    ),
    games,
    tips,
  );
}

Widget _populateMatchups(_StatsTableTestEnv env) {
  final games = List.generate(
    24,
    (i) => Game(
      dbkey: 'past-$i',
      league: League.nrl,
      homeTeam: env.homeTeam,
      awayTeam: env.awayTeam,
      location: 'Test Ground',
      startTimeUTC: DateTime.utc(2025, 5, i + 1),
      fixtureRoundNumber: i + 1,
      fixtureMatchNumber: 1,
      scoring: i % 4 == 3
          ? null
          : Scoring(
              homeTeamScore: i % 4 == 0 ? 30 : 10,
              awayTeamScore: i % 4 == 1 ? 30 : 10,
            ),
    ),
  );
  when(() => env.dauCompsViewModel.gamesViewModel)
      .thenReturn(env.gamesViewModel);
  when(() => env.gamesViewModel.initialLoadComplete).thenAnswer((_) async {});
  when(() => env.gamesViewModel.teamsViewModel).thenReturn(env.teamsViewModel);
  when(() => env.teamsViewModel.initialLoadComplete).thenAnswer((_) async {});
  when(() => env.teamsViewModel.findTeam(env.homeTeam.dbkey))
      .thenReturn(env.homeTeam);
  when(() => env.teamsViewModel.findTeam(env.awayTeam.dbkey))
      .thenReturn(env.awayTeam);
  // GamesViewModel hands these back newest first; so does this.
  when(
    () => env.gamesViewModel.getCompleteMatchupHistory(
      env.homeTeam,
      env.awayTeam,
      League.nrl,
    ),
  ).thenAnswer((_) async => games.reversed.toList());
  final tips = MockTableTipsViewModel();
  final comps = [env.selectedComp];
  when(() => env.dauCompsViewModel.daucomps).thenReturn(comps);
  when(() => env.dauCompsViewModel.selectedTipperTipsViewModel)
      .thenReturn(tips);
  when(() => tips.initialLoadCompleted).thenAnswer((_) async {});
  for (final game in games) {
    when(() => tips.findTipAcrossCompetitions(game, env.selectedTipper, comps))
        .thenAnswer(
          (_) async => game.scoring == null
              ? null
              : Tip(
                  game: game,
                  tipper: env.selectedTipper,
                  tip: GameResult.a,
                  submittedTimeUTC: DateTime.utc(2024),
                ),
        );
  }
  // A section of a page that scrolls as a whole, as it is on the comparison.
  return Scaffold(
    body: SingleChildScrollView(
      child: LeagueLadderHistoricalMatchups(
        league: League.nrl,
        teamDbKeys: [env.homeTeam.dbkey, env.awayTeam.dbkey],
      ),
    ),
  );
}

List<TeamGameHistoryItem> _populateHistory(_StatsTableTestEnv env) {
  final items = List.generate(
    24,
    (i) => TeamGameHistoryItem(
      opponentName: i.isEven ? 'Long Opponent Team Name' : 'Away Team',
      opponentDbKey: i.isEven ? 'nrl-Long Opponent' : 'nrl-Away',
      teamScore: 20 + i,
      opponentScore: 10 + i,
      result: ['Won', 'Lost', 'Draw'][i % 3],
      ladderPoints: i % 3,
      gameDate: DateTime.utc(2025, 5, i + 1),
      roundNumber: i + 1,
      isHomeGame: i.isEven,
    ),
  );
  when(() => env.dauCompsViewModel.gamesViewModel)
      .thenReturn(env.gamesViewModel);
  // GamesViewModel hands these back newest first; so does this.
  final ordered = items.reversed.toList();
  when(
    () =>
        env.gamesViewModel.getCompleteTeamGameHistory(env.homeTeam, League.nrl),
  ).thenAnswer((_) async => ordered);
  return ordered;
}

Future<void> _pumpStatsTab(
  WidgetTester tester,
  Size size, {
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child ?? fail('MaterialApp built no child'),
      ),
      home: const Scaffold(body: StatsTab()),
    ),
  );
  await tester.pumpAndSettle();
}

void _registerGoldenTests(
  String prefix,
  Future<void> Function(WidgetTester tester, double width, double scale) run,
) {
  final filePrefix = prefix.replaceAll(' ', '-');
  for (final width in [360.0, 680.0, 768.0, 1280.0]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets('$prefix golden $width/$scale', (tester) async {
        await run(tester, width, scale);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byKey(const Key('round-page')),
          matchesGoldenFile('goldens/$filePrefix-${width.toInt()}-$scale.png'),
        );
      });
    }
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(<Game>[]);
    return loadTipsFonts(includeFallbacks: true);
  });
  late _StatsTableTestEnv env;

  setUp(() async {
    env = await _setUpStatsTableEnv();
  });

  tearDown(() async {
    await di.reset();
  });

  _registerGoldenTests('round leaderboard', (tester, width, scale) async {
    _populateRound(env);
    await _pumpRound(tester, width: width, scale: scale);
  });

  testWidgets(
    'round rows survive resize and unchanged ticks, refresh changed values',
    (tester) async {
      final data = _populateRound(env);
      await _pumpRound(tester);
      AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
      final original = table().rows;
      final listeners = verify(
        () => env.dauCompsViewModel.addListener(captureAny()),
      ).captured.cast<VoidCallback>();
      void notify() {
        for (final listener in listeners) {
          listener();
        }
      }

      notify();
      await tester.pump();
      expect(identical(table().rows, original), isTrue);
      await _pumpRound(tester, width: 1280);
      expect(identical(table().rows, original), isTrue);
      (data[env.selectedTipper] ?? fail('No stats for the tipper')).nrlPoints =
          99;
      notify();
      await tester.pump();
      expect(identical(table().rows, original), isFalse);
      expect(table().rows.first.cells[3].text, '99');
      expect(
        table().rows.first.colour,
        appSelectionColor(tester.element(find.byType(AppTable))),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'round sorting preserves rank and league rules after notifications',
    (tester) async {
      _populateRound(env);
      await _pumpRound(tester, width: 768);
      AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
      expect(table().rows.first.cells.first.text, 'Test Tipper');
      await tester.tap(find.text('Rank'));
      await tester.pump();
      expect(table().rows.first.cells[1].text, '24');
      // A figures column answers "who has the most" on the first tap.
      await tester.tap(find.text('NRL'));
      await tester.pump();
      expect(table().rows.first.cells[3].text, '30');
      final listeners = verify(
        () => env.dauCompsViewModel.addListener(captureAny()),
      ).captured;
      for (final listener in listeners.cast<VoidCallback>()) {
        listener();
      }
      await tester.pump();
      expect(table().rows.first.cells[3].text, '30');
      // ...and the second gives the other direction, as it always has.
      await tester.tap(find.text('NRL'));
      await tester.pump();
      expect(table().rows.first.cells[3].text, '7');
      await tester.tap(find.text('Total'));
      await tester.pump();
      expect(table().rows.first.cells[1].text, '1');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('whole round row opens the correct tipper and round', (
    tester,
  ) async {
    _populateRound(env);
    await _pumpRound(tester, width: 768, round: 25);
    // Tap the numeric total, not the name; the entire row is interactive.
    await tester.tap(find.text('54'));
    await tester.pumpAndSettle();
    final destination = tester.widget<StatRoundGameScoresForTipper>(
      find.byType(StatRoundGameScoresForTipper),
    );
    expect(destination.statsTipper, env.selectedTipper);
    expect(destination.roundNumberToDisplay, 25);
    expect(tester.takeException(), isNull);
  });

  testWidgets('round change refreshes the retained page state', (tester) async {
    final data = _populateRound(env);
    final roundTwoEntry = data.entries.last;
    env.roundLeaderboards = {
      1: data,
      2: {roundTwoEntry.key: roundTwoEntry.value},
    };
    await _pumpRound(tester);
    expect(find.text('Test Tipper'), findsOneWidget);
    await _pumpRound(tester, round: 2);
    expect(find.text('Round 2 Leaderboard'), findsOneWidget);
    expect(find.text('Test Tipper'), findsNothing);
    expect(find.text('Member 23'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow round page keeps names frozen and headings pinned', (
    tester,
  ) async {
    _populateRound(env);
    await _pumpRound(tester, scale: 1.5);
    final nameX = tester.getTopLeft(find.text('Name')).dx;
    final nameY = tester.getTopLeft(find.text('Name')).dy;
    final totalX = tester.getTopLeft(find.text('Total')).dx;
    final horizontal =
        tester
            .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
            .controller ??
        fail('The list has no scroll controller');
    expect(horizontal.position.maxScrollExtent, greaterThan(0));
    horizontal.jumpTo(horizontal.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Name')).dx, nameX);
    expect(tester.getTopLeft(find.text('Total')).dx, lessThan(totalX));
    expect(tester.getRect(find.text('UPS')).right, lessThan(346));
    final vertical =
        tester.widget<ListView>(find.byType(ListView)).controller ??
        fail('The list has no scroll controller');
    vertical.jumpTo(300);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Name')).dy, nameY);
    expect(tester.takeException(), isNull);
  });

  testWidgets('competition leaderboard renders its AppTable', (tester) async {
    env.compLeaderboard = [
      LeaderboardEntry(
        rank: 1,
        tipper: env.selectedTipper,
        total: 10,
        nRL: 6,
        aFL: 4,
        numRoundsWon: 0,
        aflMargins: 0,
        nrlMargins: 0,
        aflUPS: 0,
        nrlUPS: 0,
      ),
    ];
    await _expectPageRendersTable(tester, const StatCompLeaderboard());
  });

  testWidgets('round leaderboard renders its AppTable', (tester) async {
    await _expectPageRendersTable(tester, const StatRoundLeaderboard(1));
  });

  _registerGoldenTests('round winners', (tester, width, scale) async {
    _populateWinners(env);
    await _pumpRound(
      tester,
      width: width,
      scale: scale,
      page: const StatRoundWinners(),
    );
    final table = tester.widget<AppTable>(find.byType(AppTable));
    expect(table.frozenLeading, 2);
  });

  testWidgets('winners cache, grouping, sorting and navigation', (
    tester,
  ) async {
    final winners = _populateWinners(env);
    await _pumpRound(tester, width: 680, page: const StatRoundWinners());
    AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
    final original = table().rows;
    final listeners = verify(
      () => env.dauCompsViewModel.addListener(captureAny()),
    ).captured.cast<VoidCallback>();
    void notify() {
      for (final listener in listeners) {
        listener();
      }
    }

    notify();
    await tester.pump();
    expect(identical(original, table().rows), isTrue);
    await _pumpRound(tester, width: 360, page: const StatRoundWinners());
    expect(identical(original, table().rows), isTrue);
    (winners[24] ?? fail('No winners for round 24')).first.total = 99;
    notify();
    await tester.pump();
    expect(table().rows[1].cells[2].text, '99');
    expect(table().rows[0].colour, isNot(table().rows[2].colour));
    sortOf(table())(2, true);
    await tester.pump();
    expect(table().sort?.column, 2);
    expect(table().rows.last.cells[2].text, '99');
    // Total and name both lead to the same round leaderboard.
    tapOf(table().rows.first)();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<StatRoundLeaderboard>(find.byType(StatRoundLeaderboard))
          .roundNumberToDisplay,
      1,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'winners refresh after sorting keeps sort column, reorders rows and re-bands',
    (tester) async {
      final listeners = <VoidCallback>[];
      when(() => env.dauCompsViewModel.addListener(any())).thenAnswer(
        (invocation) =>
            listeners.add(invocation.positionalArguments.first as VoidCallback),
      );
      Tipper winnerTipper(String name) => Tipper(
        dbkey: 'winner-$name',
        compsPaidFor: const [],
        authuid: 'auth-$name',
        email: '$name@example.com',
        name: name,
        tipperRole: TipperRole.tipper,
      );
      RoundWinnerEntry winner(int round, Tipper tipper, int total) =>
          RoundWinnerEntry(
            roundNumber: round,
            tipper: tipper,
            total: total,
            nRL: total ~/ 2,
            aFL: total - (total ~/ 2),
            aflMargins: 0,
            nrlMargins: 0,
            aflUPS: 0,
            nrlUPS: 0,
          );
      final alice = winnerTipper('Alice');
      final bob = winnerTipper('Bob');
      final carol = winnerTipper('Carol');
      final dave = winnerTipper('Dave');
      var winners = <int, List<RoundWinnerEntry>>{
        1: [winner(1, alice, 8)],
        2: [winner(2, bob, 10)],
        3: [winner(3, carol, 12)],
      };
      env.roundWinners = winners;

      await _pumpRound(tester, width: 680, page: const StatRoundWinners());
      AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
      final band = Theme.of(tester.element(find.byType(AppTable)))
          .colorScheme
          .surfaceContainerHigh;

      sortOf(table())(2, true);
      await tester.pump();
      expect((table().sort?.column, table().sort?.ascending), (2, true));
      expect(
        table().rows.map((r) => (r.cells.first.text, r.cells[1].text)).toList(),
        [('1', 'Alice'), ('2', 'Bob'), ('3', 'Carol')],
      );
      expect(table().rows.map((r) => r.colour).toList(), [
        Colors.transparent,
        band,
        Colors.transparent,
      ]);

      winners = {
        1: [winner(1, alice, 20)],
        2: [winner(2, bob, 10), winner(2, dave, 10)],
      };
      env.roundWinners = winners;
      for (final listener in List<VoidCallback>.of(listeners)) {
        listener();
      }
      await tester.pump();

      expect((table().sort?.column, table().sort?.ascending), (2, true));
      expect(
        table().rows.map((r) => (r.cells.first.text, r.cells[1].text)).toList(),
        [('2', 'Bob'), ('2', 'Dave'), ('1', 'Alice')],
      );
      expect(table().rows.map((r) => r.colour).toList(), [
        Colors.transparent,
        Colors.transparent,
        band,
      ]);
    },
  );

  testWidgets(
    'winners band rounds in pale green and mark the tipper in selection green',
    (tester) async {
      final other = _populateRound(env).keys
          .firstWhere((tipper) => tipper != env.selectedTipper);
      RoundWinnerEntry entry(int round, Tipper tipper) => RoundWinnerEntry(
        roundNumber: round,
        tipper: tipper,
        total: 54,
        nRL: 30,
        aFL: 24,
        aflMargins: 2,
        nrlMargins: 3,
        aflUPS: 1,
        nrlUPS: 2,
      );
      env.roundWinners = {
        3: [entry(3, other)],
        2: [entry(2, env.selectedTipper), entry(2, other)],
        1: [entry(1, other)],
      };
      await _pumpRound(tester, width: 680, page: const StatRoundWinners());
      final context = tester.element(find.byType(AppTable));
      final band = Theme.of(context).colorScheme.surfaceContainerHigh;
      final colours = tester
          .widget<AppTable>(find.byType(AppTable))
          .rows
          .map((row) => row.colour)
          .toList();
      expect(colours, [
        Colors.transparent,
        band,
        appSelectionColor(context),
        Colors.transparent,
      ]);
      expect(band, isNot(appSelectionColor(context)));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('winners freeze two columns and expose UPS clear of scrollbar', (
    tester,
  ) async {
    _populateWinners(env);
    await _pumpRound(tester, scale: 1.5, page: const StatRoundWinners());
    final roundX = tester.getTopLeft(find.text('Round')).dx;
    final winnerX = tester.getTopLeft(find.text('Winner')).dx;
    final headerY = tester.getTopLeft(find.text('Round')).dy;
    final horizontal =
        tester
            .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
            .controller ??
        fail('The list has no scroll controller');
    horizontal.jumpTo(horizontal.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Round')).dx, roundX);
    expect(tester.getTopLeft(find.text('Winner')).dx, winnerX);
    expect(
      tester.getRect(find.text('UPS')).right,
      lessThanOrEqualTo(
        tester.getRect(find.byType(AppTable)).right -
            AppTableLayout.scrollbarLane,
      ),
    );
    (tester.widget<ListView>(find.byType(ListView)).controller ??
            fail('The list has no scroll controller'))
        .jumpTo(200);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Round')).dy, headerY);
    expect(tester.takeException(), isNull);
  });

  testWidgets('round winners renders its AppTable', (tester) async {
    _populateWinners(env);
    await _expectPageRendersTable(tester, const StatRoundWinners());
  });

  testWidgets('with no round scored yet the winners page says they are coming '
      'instead of showing an empty table', (tester) async {
    await _pumpRound(tester, page: const StatRoundWinners());

    expect(find.text('Round winners coming soon'), findsOneWidget);
    expect(find.byType(AppTable), findsNothing);
    expect(find.text('Round Winners'), findsOneWidget);
  });

  testWidgets(
    'a comp change shows the new comp\'s round winners and live scores card',
    (tester) async {
      final listeners = <VoidCallback>[];
      when(() => env.dauCompsViewModel.addListener(any())).thenAnswer(
        (invocation) =>
            listeners.add(invocation.positionalArguments.first as VoidCallback),
      );
      Tipper winnerTipper(String name) => Tipper(
        dbkey: 'winner-$name',
        compsPaidFor: const [],
        authuid: 'auth-$name',
        email: '$name@example.com',
        name: name,
        tipperRole: TipperRole.tipper,
      );
      RoundWinnerEntry winner(String name) => RoundWinnerEntry(
        roundNumber: 1,
        tipper: winnerTipper(name),
        total: 10,
        nRL: 6,
        aFL: 4,
        aflMargins: 0,
        nrlMargins: 0,
        aflUPS: 0,
        nrlUPS: 0,
      );
      env.roundWinners = {
        1: [winner('Old Winner')],
      };
      when(() => env.statsViewModel.hasLiveScoresInUse).thenReturn(false);
      when(() => env.statsViewModel.gamesWithLiveScores).thenReturn(const []);

      await _pumpRound(tester, page: const StatRoundWinners());
      expect(find.text('Old Winner'), findsOneWidget);
      expect(find.textContaining('live scores'), findsNothing);

      final liveGame = Game(
        dbkey: 'nrl-01-001',
        league: League.nrl,
        homeTeam: env.homeTeam,
        awayTeam: env.awayTeam,
        location: 'Stadium',
        startTimeUTC: DateTime.utc(2026, 3, 1),
        fixtureRoundNumber: 1,
        fixtureMatchNumber: 1,
      );
      final newStats = MockStatsViewModel();
      when(() => newStats.addListener(any())).thenAnswer((_) {});
      when(() => newStats.removeListener(any())).thenAnswer((_) {});
      when(() => newStats.standings).thenReturn(
        Standings(
          roundWinners: {
            1: [winner('New Winner')],
          },
        ),
      );
      when(() => newStats.hasLiveScoresInUse).thenReturn(true);
      when(() => newStats.gamesWithLiveScores).thenReturn([liveGame]);

      when(() => env.dauCompsViewModel.statsViewModel).thenReturn(newStats);
      for (final listener in List<VoidCallback>.of(listeners)) {
        listener();
      }
      await tester.pump();

      expect(find.text('New Winner'), findsOneWidget);
      expect(find.text('Old Winner'), findsNothing);
      expect(find.textContaining('live scores for 1 game'), findsOneWidget);
    },
  );

  _registerGoldenTests('missing tips', (tester, width, scale) async {
    _populateMissing(env);
    await _pumpRound(
      tester,
      width: width,
      scale: scale,
      page: const RoundMissingTipsStats(24),
    );
  });

  testWidgets(
    'missing tips filter, cache and sort refresh after notifications',
    (tester) async {
      final data = _populateMissing(env);
      await _pumpRound(
        tester,
        width: 680,
        page: const RoundMissingTipsStats(24),
      );
      AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
      final original = table().rows;
      expect(original.every((row) => row.onTap == null), isTrue);
      expect(
        original.any((row) => row.cells.first.text == env.selectedTipper.name),
        isFalse,
      );
      final listeners = verify(
        () => env.dauCompsViewModel.addListener(captureAny()),
      ).captured.cast<VoidCallback>();
      void notify() {
        for (final listener in listeners) {
          listener();
        }
      }

      notify();
      await tester.pump();
      expect(identical(original, table().rows), isTrue);
      await _pumpRound(tester, page: const RoundMissingTipsStats(24));
      expect(identical(original, table().rows), isTrue);
      (data[env.selectedTipper] ?? fail('No stats for the tipper'))
              .nrlTipsOutstanding =
          99;
      notify();
      await tester.pump();
      expect(table().rows.first.cells[1].text, '99');
      for (var column = 1; column < 4; column++) {
        for (final ascending in [true, false]) {
          sortOf(table())(column, ascending);
          await tester.pump();
          notify();
          await tester.pump();
          final values = table().rows
              .map((row) => int.parse(textOf(row.cells[column])))
              .toList();
          final expected = List.of(values)..sort();
          expect(values, ascending ? expected : expected.reversed.toList());
        }
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('missing tips keep names frozen and AFL outside scrollbar lane', (
    tester,
  ) async {
    _populateMissing(env);
    await _pumpRound(tester, scale: 3.2, page: const RoundMissingTipsStats(24));
    final x = tester.getTopLeft(find.text('Name')).dx;
    final y = tester.getTopLeft(find.text('Name')).dy;
    final horizontal =
        tester
            .widget<SingleChildScrollView>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is SingleChildScrollView &&
                    widget.scrollDirection == Axis.horizontal,
              ),
            )
            .controller ??
        fail('The list has no scroll controller');
    horizontal.jumpTo(horizontal.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Name')).dx, x);
    expect(
      tester.getRect(find.text('AFL')).right,
      lessThanOrEqualTo(
        tester.getRect(find.byType(AppTable)).right -
            AppTableLayout.scrollbarLane,
      ),
    );
    (tester.widget<ListView>(find.byType(ListView)).controller ??
            fail('The list has no scroll controller'))
        .jumpTo(200);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Name')).dy, y);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing tips renders its AppTable', (tester) async {
    _populateMissing(env);
    await _expectPageRendersTable(tester, const RoundMissingTipsStats(1));
  });

  testWidgets('missing tips with nothing outstanding is just a note', (
    tester,
  ) async {
    final data = _populateMissing(env);
    for (final stats in data.values) {
      stats.nrlTipsOutstanding = 0;
      stats.aflTipsOutstanding = 0;
    }
    await _pumpRound(tester, page: const RoundMissingTipsStats(24));

    expect(tester.takeException(), isNull);
    expect(find.byType(AppTable), findsNothing);
    expect(find.textContaining('No missing tips'), findsOneWidget);
  });

  testWidgets('a round nobody has tipped yet says so, rather than that '
      'everyone has tipped it', (tester) async {
    // The setup's round leaderboard is empty: no stats for this round.
    await _pumpRound(tester, page: const RoundMissingTipsStats(1));

    expect(tester.takeException(), isNull);
    expect(find.byType(AppTable), findsNothing);
    expect(find.textContaining('No missing tips'), findsNothing);
    expect(find.text('No one has tipped round 1 yet.'), findsOneWidget);
  });

  _registerGoldenTests('round points', (tester, width, scale) async {
    _populatePoints(env);
    await _pumpRound(
      tester,
      width: width,
      scale: scale,
      page: StatRoundPointsForTipper(env.selectedTipper),
    );
  });

  testWidgets('round points sorting, cache and navigation survive updates', (
    tester,
  ) async {
    final points = _populatePoints(env);
    await _pumpRound(
      tester,
      width: 680,
      page: StatRoundPointsForTipper(env.selectedTipper),
    );
    AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
    final original = table().rows;
    final listeners = verify(
      () => env.dauCompsViewModel.addListener(captureAny()),
    ).captured.cast<VoidCallback>();
    void notify() {
      for (final listener in listeners) {
        listener();
      }
    }

    notify();
    await tester.pump();
    expect(identical(original, table().rows), isTrue);
    await _pumpRound(
      tester,
      page: StatRoundPointsForTipper(env.selectedTipper),
    );
    expect(identical(original, table().rows), isTrue);
    points.last.nrlPoints = 99;
    notify();
    await tester.pump();
    expect(table().rows.first.cells[3].text, '99');
    void expectSortedBy(int column, bool ascending) {
      final values = table().rows
          .map((row) => int.parse(textOf(row.cells[column])))
          .toList();
      final sorted = List.of(values)..sort();
      expect(values, orderedEquals(ascending ? sorted : sorted.reversed));
      // Ties go by round, first to last, whatever order the rounds arrive in.
      final rounds = table().rows
          .map((row) => int.parse(textOf(row.cells.first)))
          .toList();
      for (var i = 1; i < values.length; i++) {
        if (values[i - 1] == values[i]) {
          expect(rounds[i - 1], lessThan(rounds[i]));
        }
      }
    }

    for (final arriving in [points, points.reversed.toList()]) {
      env.roundStatsByRound = {
        for (final point in arriving)
          point.roundNumber: {env.selectedTipper: point},
      };
      notify();
      await tester.pump();
      for (var column = 0; column < 8; column++) {
        for (final ascending in [true, false]) {
          sortOf(table())(column, ascending);
          await tester.pump();
          expectSortedBy(column, ascending);
        }
      }
    }
    // Latest round first again: its season total is every round's points.
    sortOf(table())(0, false);
    await tester.pump();
    final everyRoundsPoints = points.fold<int>(
      0,
      (total, point) => total + point.nrlPoints + point.aflPoints,
    );
    expect(table().rows.first.cells[7].text, everyRoundsPoints.toString());
    expect(table().rows.first.cells[1].text, '${24 % 5 + 1}');
    final targetRound = int.parse(textOf(table().rows.first.cells.first));
    tapOf(table().rows.first)();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<StatRoundGameScoresForTipper>(
            find.byType(StatRoundGameScoresForTipper),
          )
          .roundNumberToDisplay,
      targetRound,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a comp change shows the new comp\'s round points', (
    tester,
  ) async {
    _populatePoints(env);
    await _pumpRound(
      tester,
      page: StatRoundPointsForTipper(env.selectedTipper),
    );
    AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
    expect(table().rows, isNotEmpty);
    final newStats = MockStatsViewModel();
    when(() => newStats.addListener(any())).thenAnswer((_) {});
    when(() => newStats.removeListener(any())).thenAnswer((_) {});
    when(() => newStats.hasLiveScoresInUse).thenReturn(false);
    when(() => newStats.standings).thenReturn(Standings.empty);
    when(() => env.dauCompsViewModel.statsViewModel).thenReturn(newStats);
    final listeners = verify(
      () => env.dauCompsViewModel.addListener(captureAny()),
    ).captured.cast<VoidCallback>();
    for (final listener in listeners) {
      listener();
    }
    await tester.pump();
    expect(table().rows, isEmpty);
  });

  testWidgets(
    'round points rebuilds row navigation when tipper metadata changes with same key',
    (tester) async {
      _populatePoints(env);
      await _pumpRound(
        tester,
        page: StatRoundPointsForTipper(env.selectedTipper),
      );
      AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
      final initialRows = table().rows;

      final refreshedTipper = Tipper(
        dbkey: env.selectedTipper.dbkey,
        compsPaidFor: env.selectedTipper.compsPaidFor,
        authuid: env.selectedTipper.authuid,
        email: env.selectedTipper.email,
        name: 'Refreshed Tipper',
        photoURL: '',
        tipperRole: env.selectedTipper.tipperRole,
      );
      await _pumpRound(tester, page: StatRoundPointsForTipper(refreshedTipper));
      expect(identical(initialRows, table().rows), isFalse);

      tapOf(table().rows.first)();
      await tester.pumpAndSettle();
      final pushed = tester.widget<StatRoundGameScoresForTipper>(
        find.byType(StatRoundGameScoresForTipper),
      );
      expect(pushed.statsTipper.name, 'Refreshed Tipper');
      expect(pushed.statsTipper.photoURL, '');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('round points freeze the round and clear the scrollbar', (
    tester,
  ) async {
    _populatePoints(env);
    await _pumpRound(
      tester,
      scale: 3.2,
      page: StatRoundPointsForTipper(env.selectedTipper),
    );
    final x = tester.getTopLeft(find.text('Round')).dx;
    final y = tester.getTopLeft(find.text('Round')).dy;
    final horizontal =
        tester
            .widget<SingleChildScrollView>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is SingleChildScrollView &&
                    widget.scrollDirection == Axis.horizontal,
              ),
            )
            .controller ??
        fail('The list has no scroll controller');
    horizontal.jumpTo(horizontal.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Round')).dx, x);
    expect(
      tester.getRect(find.text('UPS')).right,
      lessThanOrEqualTo(
        tester.getRect(find.byType(AppTable)).right -
            AppTableLayout.scrollbarLane,
      ),
    );
    (tester.widget<ListView>(find.byType(ListView)).controller ??
            fail('The list has no scroll controller'))
        .jumpTo(200);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Round')).dy, y);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tipper round points renders its AppTable', (tester) async {
    await _expectPageRendersTable(
      tester,
      StatRoundPointsForTipper(env.selectedTipper),
    );
  });

  _registerGoldenTests('round game scores', (tester, width, scale) async {
    final (page, _, _) = _populateGameScores(env);
    await _pumpRound(tester, width: width, scale: scale, page: page);
    expect(find.text('40 - 10'), findsOneWidget);
  });

  testWidgets('game scores retain cache and update both league results', (
    tester,
  ) async {
    final (page, games, tips) = _populateGameScores(env);
    await _pumpRound(tester, width: 680, page: page);
    AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
    final original = table().rows;
    expect(original[1].cells[1].text, 'Home 13+');
    expect(original[12].cells[1].text, 'Home 31+');
    expect(original[1].cells.first.maxLines, 2);
    expect(original[1].cells.first.text, contains('\n40 - 10'));
    expect(table().onSort, isNull);
    expect(original.every((row) => row.onTap == null), isTrue);
    final listeners = verify(() => tips.addListener(captureAny())).captured
        .cast<VoidCallback>();
    for (final listener in listeners) {
      listener();
    }
    await tester.pumpAndSettle();
    expect(identical(original, table().rows), isTrue);
    await _pumpRound(tester, page: page);
    expect(identical(original, table().rows), isTrue);
    (games.first.scoring ?? fail('The game has no scoring')).homeTeamScore = 0;
    for (final listener in listeners) {
      listener();
    }
    await tester.pumpAndSettle();
    expect(table().rows[1].cells.first.text, contains('\n0 - 10'));
    expect(table().rows[1].cells[1].text, 'Away');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'another tipper\'s tips are asked for one started game at a time',
    (tester) async {
      final (page, games, tips) = _populateGameScores(env);
      await _pumpRound(tester, width: 680, page: page);

      final watched =
          verify(() => tips.watchGames(captureAny())).captured.last
              as Iterable<Game>;
      expect(
        watched.map((game) => game.dbkey).toSet(),
        games.map((game) => game.dbkey).toSet(),
      );
    },
  );

  testWidgets('game scores freeze teams and clear max-points scrollbar lane', (
    tester,
  ) async {
    final (page, _, _) = _populateGameScores(env);
    await _pumpRound(tester, scale: 1.5, page: page);
    final x = tester.getTopLeft(find.text('Teams / Scores')).dx;
    final y = tester.getTopLeft(find.text('Teams / Scores')).dy;
    final horizontal =
        tester
            .widget<SingleChildScrollView>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is SingleChildScrollView &&
                    widget.scrollDirection == Axis.horizontal,
              ),
            )
            .controller ??
        fail('The list has no scroll controller');
    horizontal.jumpTo(horizontal.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Teams / Scores')).dx, x);
    expect(
      tester.getRect(find.text('Max Points')).right,
      lessThanOrEqualTo(
        tester.getRect(find.byType(AppTable)).right -
            AppTableLayout.scrollbarLane,
      ),
    );
    (tester.widget<ListView>(find.byType(ListView)).controller ??
            fail('The list has no scroll controller'))
        .jumpTo(200);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Teams / Scores')).dy, y);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tipper round games renders its AppTable', (tester) async {
    // A null competition deliberately avoids constructing a Firebase-backed
    // TipsViewModel; this smoke case only guards the table's Material ancestry.
    when(() => env.dauCompsViewModel.selectedDAUComp).thenReturn(null);

    await _expectPageRendersTable(
      tester,
      StatRoundGameScoresForTipper(env.selectedTipper, 1),
    );
  });

  testWidgets('a round still open for tipping says its games show at '
      'kickoff, not that the round has none', (tester) async {
    final (page, _, _) = _populateGameScores(
      env,
      kickoff: DateTime.now().toUtc().add(const Duration(days: 90)),
    );
    await _pumpRound(tester, width: 680, page: page);

    expect(find.text('No games this round'), findsNothing);
    expect(find.text('Games show here once they kick off'), findsNWidgets(2));
  });

  testWidgets('a league with no games in the round says so', (tester) async {
    when(() => env.dauCompsViewModel.selectedDAUComp).thenReturn(null);

    await _expectPageRendersTable(
      tester,
      StatRoundGameScoresForTipper(env.selectedTipper, 1),
    );

    expect(find.text('No games this round'), findsNWidgets(2));
  });

  _registerGoldenTests('matchup history', (tester, width, scale) async {
    await _pumpRound(
      tester,
      width: width,
      scale: scale,
      page: _populateMatchups(env),
    );
  });

  testWidgets('matchup cache, tip shading and tip outcome semantics', (
    tester,
  ) async {
    final page = _populateMatchups(env);
    await _pumpRound(tester, width: 680, page: page);
    AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
    final original = table().rows;
    // Newest first, which the heading now says and the page now does.
    expect(table().sort?.column, 0);
    expect(table().sort?.ascending, isFalse);
    expect(original[0].cells[1].text, 'N/A');
    expect(original[0].cells[2].text, 'Unknown');
    expect(original[1].cells[2].text, 'Draw');
    expect(original[2].cells[1].semanticLabel, 'Home Team, incorrect tip');
    expect(original[3].cells[1].semanticLabel, 'Home Team, correct tip');
    expect(original[3].cells[2].semanticLabel, 'Home, Home Team');
    // Only a correctly tipped game is shaded.
    expect(original[3].colour, isNotNull);
    expect(original[2].colour, isNull);
    expect(original[0].colour, isNull);
    await _pumpRound(tester, page: page);
    expect(identical(original, table().rows), isTrue);
    expect(table().rows.every((row) => row.onTap == null), isTrue);
    for (var column = 0; column < 4; column++) {
      for (final ascending in [true, false]) {
        sortOf(table())(column, ascending);
        await tester.pump();
        expect(table().sort?.column, column);
        expect(table().sort?.ascending, ascending);
      }
    }
    expect(table().rows.first.cells[3].text, '30 - 10');
    expect(tester.takeException(), isNull);
  });

  testWidgets('matchup dates stay frozen and scores clear the edge', (
    tester,
  ) async {
    await _pumpRound(tester, scale: 1.5, page: _populateMatchups(env));
    final x = tester.getTopLeft(find.text('Date')).dx;
    final y = tester.getTopLeft(find.text('Date')).dy;
    final horizontal =
        tester
            .widget<SingleChildScrollView>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is SingleChildScrollView &&
                    widget.scrollDirection == Axis.horizontal,
              ),
            )
            .controller ??
        fail('The list has no scroll controller');
    horizontal.jumpTo(horizontal.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Date')).dx, x);
    // As tall as its rows, it never scrolls them, so it keeps no lane for a bar.
    expect(
      tester.getRect(find.text('Score')).right,
      lessThanOrEqualTo(tester.getRect(find.byType(AppTable)).right),
    );
    expect(tester.getTopLeft(find.text('Date')).dy, y);
    expect(tester.takeException(), isNull);
  });

  testWidgets('historical matchups renders its AppTable', (tester) async {
    final game = Game(
      dbkey: 'nrl-01-001',
      league: League.nrl,
      homeTeam: env.homeTeam,
      awayTeam: env.awayTeam,
      location: 'Test Ground',
      startTimeUTC: DateTime.utc(2025, 5, 1),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
      scoring: Scoring(homeTeamScore: 20, awayTeamScore: 10),
    );

    when(() => env.dauCompsViewModel.gamesViewModel)
        .thenReturn(env.gamesViewModel);
    when(() => env.gamesViewModel.initialLoadComplete).thenAnswer((_) async {});
    when(() => env.gamesViewModel.teamsViewModel)
        .thenReturn(env.teamsViewModel);
    when(() => env.teamsViewModel.initialLoadComplete).thenAnswer((_) async {});
    when(() => env.teamsViewModel.findTeam(env.homeTeam.dbkey))
        .thenReturn(env.homeTeam);
    when(() => env.teamsViewModel.findTeam(env.awayTeam.dbkey))
        .thenReturn(env.awayTeam);
    when(
      () => env.gamesViewModel.getCompleteMatchupHistory(
        env.homeTeam,
        env.awayTeam,
        League.nrl,
      ),
    ).thenAnswer((_) async => <Game>[game]);

    await _expectPageRendersTable(
      tester,
      LeagueLadderHistoricalMatchups(
        league: League.nrl,
        teamDbKeys: <String>[env.homeTeam.dbkey, env.awayTeam.dbkey],
      ),
      pumpAsyncState: true,
    );
  });

  _registerGoldenTests('team history', (tester, width, scale) async {
    _populateHistory(env);
    await _pumpRound(
      tester,
      width: width,
      scale: scale,
      page: TeamGamesHistoryPage(team: env.homeTeam, league: League.nrl),
    );
  });

  testWidgets('team history cache and sorting hold across rebuilds', (
    tester,
  ) async {
    _populateHistory(env);
    final page = TeamGamesHistoryPage(team: env.homeTeam, league: League.nrl);
    await _pumpRound(tester, width: 680, page: page);
    AppTable table() => tester.widget<AppTable>(find.byType(AppTable));
    final original = table().rows;
    await _pumpRound(tester, page: page);
    expect(identical(original, table().rows), isTrue);
    // Newest first, which the heading now says and the page now does.
    expect(table().sort?.column, 0);
    expect(table().sort?.ascending, isFalse);
    expect(table().rows.first.cells.last.semanticLabel, 'R24');
    expect(table().rows.every((row) => row.onTap == null), isTrue);
    for (var column = 0; column < 4; column++) {
      for (final ascending in [true, false]) {
        sortOf(table())(column, ascending);
        await tester.pump();
        expect(table().sort?.column, column);
        expect(table().sort?.ascending, ascending);
      }
    }
    expect(table().rows.first.cells.last.semanticLabel, 'R24');
    sortOf(table())(3, true);
    await tester.pump();
    expect(table().rows.first.cells.last.semanticLabel, 'R1');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'team history shows home or away beside the opponent and shades wins',
    (tester) async {
      _populateHistory(env);
      await _pumpRound(
        tester,
        width: 680,
        page: TeamGamesHistoryPage(team: env.homeTeam, league: League.nrl),
      );
      final rows = tester.widget<AppTable>(find.byType(AppTable)).rows;
      for (final row in rows) {
        final opponent = textOf(row.cells[1]);
        final home = row.cells[1].semanticLabel.startsWith('Home');
        expect(opponent.startsWith(home ? 'v ' : '@ '), isTrue);
        final won = row.cells[2].semanticLabel.startsWith('Won');
        expect(row.colour != null, won);
      }
      expect(rows.any((row) => row.colour != null), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('team history freezes dates and keeps final badge clear', (
    tester,
  ) async {
    _populateHistory(env);
    await _pumpRound(
      tester,
      scale: 1.5,
      page: TeamGamesHistoryPage(team: env.homeTeam, league: League.nrl),
    );
    final x = tester.getTopLeft(find.text('Date')).dx;
    final y = tester.getTopLeft(find.text('Date')).dy;
    final horizontal =
        tester
            .widget<SingleChildScrollView>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is SingleChildScrollView &&
                    widget.scrollDirection == Axis.horizontal,
              ),
            )
            .controller ??
        fail('The list has no scroll controller');
    horizontal.jumpTo(horizontal.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Date')).dx, x);
    expect(
      tester.getRect(find.text('Round')).right,
      lessThanOrEqualTo(
        tester.getRect(find.byType(AppTable)).right -
            AppTableLayout.scrollbarLane,
      ),
    );
    (tester.widget<ListView>(find.byType(ListView)).controller ??
            fail('The list has no scroll controller'))
        .jumpTo(200);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Date')).dy, y);
    expect(tester.takeException(), isNull);
  });

  testWidgets('team game history renders its AppTable', (tester) async {
    final historyItem = TeamGameHistoryItem(
      opponentName: env.awayTeam.name,
      opponentDbKey: env.awayTeam.dbkey,
      teamScore: 20,
      opponentScore: 10,
      result: 'Won',
      ladderPoints: 2,
      gameDate: DateTime.utc(2025, 5, 1),
      roundNumber: 1,
      isHomeGame: true,
    );

    when(() => env.dauCompsViewModel.gamesViewModel)
        .thenReturn(env.gamesViewModel);
    when(
      () => env.gamesViewModel.getCompleteTeamGameHistory(
        env.homeTeam,
        League.nrl,
      ),
    ).thenAnswer((_) async => <TeamGameHistoryItem>[historyItem]);

    await _expectPageRendersTable(
      tester,
      TeamGamesHistoryPage(team: env.homeTeam, league: League.nrl),
      pumpAsyncState: true,
    );
  });

  for (final screen in [
    'winners',
    'points',
    'missing',
    'games',
    'history',
    'matchups',
  ]) {
    testWidgets('$screen retains rows when rotated into a 680px short pane', (
      tester,
    ) async {
      late Widget page;
      switch (screen) {
        case 'winners':
          _populateWinners(env);
          page = const StatRoundWinners();
        case 'points':
          _populatePoints(env);
          page = StatRoundPointsForTipper(env.selectedTipper);
        case 'missing':
          _populateMissing(env);
          page = const RoundMissingTipsStats(24);
        case 'games':
          page = _populateGameScores(env).$1;
        case 'history':
          _populateHistory(env);
          page = TeamGamesHistoryPage(team: env.homeTeam, league: League.nrl);
        case 'matchups':
          // This section is embedded in the ladder's vertically scrolling page.
          final section = _populateMatchups(env) as Scaffold;
          page = Scaffold(
            body: SingleChildScrollView(
              child: section.body ?? fail('The section has no body'),
            ),
          );
      }
      await _pumpRound(tester, scale: 1.5, page: page);
      final before = tester.widget<AppTable>(find.byType(AppTable)).rows;
      await _pumpRound(tester, width: 680, height: 360, scale: 1.5, page: page);
      expect(
        identical(before, tester.widget<AppTable>(find.byType(AppTable)).rows),
        isTrue,
      );
      expect(tester.getSize(find.byType(ListView)).height, greaterThan(40));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('AppTable text uses the app theme, not a light fallback', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: FlexThemeData.dark(scheme: FlexScheme.green),
        home: Scaffold(
          body: AppTable(
            columns: const [AppColumn.text('Tipper')],
            rows: const [
              AppRow(cells: [AppCell.text('Rich')]),
            ],
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    final BuildContext cellTextContext = tester.element(find.text('Rich'));
    expect(
      tester.widget<Text>(find.text('Rich')).style?.color,
      Theme.of(cellTextContext).textTheme.bodyMedium?.color,
    );
  });

  testWidgets('league ladders pair side by side on one line', (tester) async {
    await _pumpStatsTab(tester, const Size(900, 1400));
    final nrl = tester.getRect(find.text('NRL Ladder\nTeam rankings'));
    final afl = tester.getRect(find.text('AFL Ladder\nTeam rankings'));
    expect(nrl.top, afl.top);
    expect(afl.left, greaterThan(nrl.right));
    // Each takes about half, so neither spans the full content width.
    expect(nrl.width, lessThan(kFormContentWidth / 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('paired ladders survive a narrow pane at large text', (
    tester,
  ) async {
    await _pumpStatsTab(tester, const Size(360, 900), scale: 1.5);
    expect(tester.takeException(), isNull);
    final nrl = tester.getRect(find.text('NRL Ladder\nTeam rankings'));
    final afl = tester.getRect(find.text('AFL Ladder\nTeam rankings'));
    expect(nrl.top, afl.top);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stats menu scrolls on a short viewport instead of overflowing', (
    tester,
  ) async {
    await _pumpStatsTab(tester, const Size(900, 420));
    expect(tester.takeException(), isNull);
    final last = find.text('AFL Ladder\nTeam rankings');
    await tester.scrollUntilVisible(
      last,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(last, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stats menu stays bottom aligned when the viewport is tall', (
    tester,
  ) async {
    await _pumpStatsTab(tester, const Size(900, 1400));
    expect(tester.takeException(), isNull);
    // Bottom-focused layout: the final row sits near the bottom edge rather
    // than floating to the top of a tall pane.
    expect(
      tester.getRect(find.text('AFL Ladder\nTeam rankings')).bottom,
      greaterThan(1400 - 200),
    );
  });
}

Future<void> _expectPageRendersTable(
  WidgetTester tester,
  Widget page, {
  bool pumpAsyncState = false,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
  if (pumpAsyncState) {
    await tester.pump();
    await tester.pump();
  }

  expect(tester.takeException(), isNull);
  expect(find.byType(AppTable), findsOneWidget);
}
