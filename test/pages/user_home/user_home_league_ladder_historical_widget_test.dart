import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_league_ladder_historical.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/teams_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../../support/app_controls_test_app.dart';
import '../../support/seed_team_logos.dart';

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _MockTeamsViewModel extends Mock implements TeamsViewModel {}

class _MockTippersViewModel extends Mock implements TippersViewModel {}

class _MockTipsViewModel extends Mock implements TipsViewModel {}

final Team _broncos = Team(
  dbkey: 'nrl-broncos',
  name: 'Broncos',
  league: League.nrl,
);
final Team _storm = Team(dbkey: 'nrl-storm', name: 'Storm', league: League.nrl);
final Tipper _tipper = Tipper(
  dbkey: 'tipper-1',
  compsPaidFor: const [],
  authuid: 'auth-1',
  email: 'tipper@example.com',
  name: 'Tipper',
  tipperRole: TipperRole.tipper,
);

Game _game(String dbkey, DateTime kickoff, int home, int away) => Game(
  dbkey: dbkey,
  league: League.nrl,
  homeTeam: _broncos,
  awayTeam: _storm,
  location: 'Suncorp',
  startTimeUTC: kickoff,
  fixtureRoundNumber: 1,
  fixtureMatchNumber: 1,
  scoring: Scoring(homeTeamScore: home, awayTeamScore: away),
);

/// The rows as their cells' text, in the order shown.
List<List<String?>> _rowTexts(WidgetTester tester) => [
  for (final row in tester.widget<AppTable>(find.byType(AppTable)).rows)
    [for (final cell in row.cells) cell.text],
];

/// The historical matchups section of the ladder comparison: two teams' games
/// against each other, with the tipper's own tip on each.
void main() {
  late _MockDAUCompsViewModel dauComps;
  late _MockGamesViewModel games;
  late _MockTeamsViewModel teams;
  late List<Game> history;
  final thisYear = DateTime.now().year;
  final recent = _game('nrl-a', DateTime.utc(thisYear, 3, 8), 20, 10);
  final lastSeason = _game('nrl-b', DateTime.utc(2024, 6, 1), 6, 18);
  final drawn = _game('nrl-c', DateTime.utc(2023, 7, 15), 16, 16);

  setUp(() async {
    await di.reset();
    registerAppControlsViewModel();
    registerSeedTeamLogos();
    dauComps = _MockDAUCompsViewModel();
    games = _MockGamesViewModel();
    teams = _MockTeamsViewModel();
    // Out of order, so the newest-first listing is the widget's own doing.
    history = [lastSeason, drawn, recent];
    final comp = DAUComp(
      dbkey: 'comp-1',
      name: 'Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );
    when(() => dauComps.selectedDAUComp).thenReturn(comp);
    when(() => dauComps.daucomps).thenReturn([comp]);
    when(() => dauComps.gamesViewModel).thenReturn(games);
    when(() => dauComps.selectedTipperTipsViewModel).thenReturn(null);
    when(() => games.initialLoadComplete).thenAnswer((_) async {});
    when(() => games.teamsViewModel).thenReturn(teams);
    when(() => teams.initialLoadComplete).thenAnswer((_) async {});
    when(() => teams.findTeam(_broncos.dbkey)).thenReturn(_broncos);
    when(() => teams.findTeam(_storm.dbkey)).thenReturn(_storm);
    when(() => games.getCompleteMatchupHistory(_broncos, _storm, League.nrl))
        .thenAnswer((_) async => history);
    di.registerSingleton<DAUCompsViewModel>(dauComps);
  });

  tearDown(() async => di.reset());

  Future<void> pumpMatchups(
    WidgetTester tester, {
    List<String>? teamDbKeys,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LeagueLadderHistoricalMatchups(
              league: League.nrl,
              teamDbKeys: teamDbKeys ?? [_broncos.dbkey, _storm.dbkey],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists the games newest first, with no tips to show', (
    tester,
  ) async {
    await pumpMatchups(tester);

    expect(_rowTexts(tester), [
      ['Mar', 'N/A', 'Broncos', '20 - 10'],
      ['Jun 2024', 'N/A', 'Storm', '6 - 18'],
      ['Jul 2023', 'N/A', 'Draw', '16 - 16'],
    ]);
    final rows = tester.widget<AppTable>(find.byType(AppTable)).rows;
    expect(rows.map((row) => row.colour), [null, null, null]);
    expect(rows.map((row) => row.cells[2].leading != null), [
      true,
      true,
      false,
    ], reason: 'a winner shows its logo; a draw has none');
  });

  testWidgets('shows the tipper\'s own tip and shades the ones they got '
      'right', (tester) async {
    final tips = _MockTipsViewModel();
    final tippers = _MockTippersViewModel();
    when(() => dauComps.selectedTipperTipsViewModel).thenReturn(tips);
    when(() => tips.initialLoadCompleted).thenAnswer((_) async {});
    when(() => tippers.selectedTipper).thenReturn(_tipper);
    di.registerSingleton<TippersViewModel>(tippers);
    Tip homeTip(Game game) => Tip(
      game: game,
      tipper: _tipper,
      tip: GameResult.a,
      submittedTimeUTC: game.startTimeUTC.subtract(const Duration(days: 1)),
    );
    when(() => tips.findTipAcrossCompetitions(recent, _tipper, any()))
        .thenAnswer((_) async => homeTip(recent));
    when(() => tips.findTipAcrossCompetitions(lastSeason, _tipper, any()))
        .thenAnswer((_) async => homeTip(lastSeason));
    when(() => tips.findTipAcrossCompetitions(drawn, _tipper, any()))
        .thenThrow(StateError('unreadable'));

    await pumpMatchups(tester);

    expect(_rowTexts(tester).map((row) => row[1]), [
      'Broncos',
      'Broncos',
      'N/A',
    ]);
    final rows = tester.widget<AppTable>(find.byType(AppTable)).rows;
    expect(rows.map((row) => row.colour != null), [true, false, false]);
    expect(rows.map((row) => row.cells[1].semanticLabel), [
      'Broncos, correct tip',
      'Broncos, incorrect tip',
      'N/A',
    ]);
  });

  testWidgets('sorts by total score, and back again', (tester) async {
    await pumpMatchups(tester);
    final table = tester.widget<AppTable>(find.byType(AppTable));
    final onSort = table.onSort ?? fail('The table is not sortable');

    onSort(3, true);
    await tester.pump();
    expect(_rowTexts(tester).map((row) => row[3]), [
      '6 - 18',
      '20 - 10',
      '16 - 16',
    ]);

    onSort(3, false);
    await tester.pump();
    expect(_rowTexts(tester).map((row) => row[3]), [
      '16 - 16',
      '20 - 10',
      '6 - 18',
    ]);

    onSort(2, true);
    await tester.pump();
    expect(_rowTexts(tester).map((row) => row[2]), [
      'Broncos',
      'Draw',
      'Storm',
    ]);
  });

  testWidgets('says so when the teams have never met', (tester) async {
    history = [];

    await pumpMatchups(tester);

    expect(
      find.text('No historical matchups found between these teams.'),
      findsOneWidget,
    );
    expect(find.byType(AppTable), findsNothing);
  });

  testWidgets('shows why the history failed to load, and tries again', (
    tester,
  ) async {
    when(() => teams.findTeam(_storm.dbkey)).thenReturn(null);

    await pumpMatchups(tester);

    expect(
      find.text(
        'Error loading historical data: '
        'Exception: Could not find teams for comparison',
      ),
      findsOneWidget,
    );

    when(() => teams.findTeam(_storm.dbkey)).thenReturn(_storm);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(_rowTexts(tester), hasLength(3));
  });

  testWidgets('needs exactly two teams, and says so at once', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LeagueLadderHistoricalMatchups(
            league: League.nrl,
            teamDbKeys: [_broncos.dbkey],
          ),
        ),
      ),
    );

    // The first frame already shows the error, without a spinner first.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      find.textContaining('Two teams required for historical matchups'),
      findsOneWidget,
    );
  });
}
