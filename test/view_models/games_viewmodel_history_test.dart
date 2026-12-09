import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/teams_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class _MockDatabaseReference extends Mock implements DatabaseReference {}

class _MockDatabaseEvent extends Mock implements DatabaseEvent {}

class _MockDataSnapshot extends Mock implements DataSnapshot {}

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockTeamsViewModel extends Mock implements TeamsViewModel {}

void main() {
  late GamesViewModel gamesViewModel;
  late Map<Object?, Object?> storedGames;

  DAUComp comp(String? key) => DAUComp(
    dbkey: key,
    name: 'Comp $key',
    aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
    nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
    daurounds: [],
  );

  Map<String, Object?> gameJson(
    String home,
    String away,
    int round, {
    int? homeScore,
    int? awayScore,
    int? dayOfMarch,
  }) => {
    'HomeTeam': home,
    'AwayTeam': away,
    'DateUtc':
        '2025-03-${(dayOfMarch ?? round + 1).toString().padLeft(2, '0')}T09:00:00Z',
    'RoundNumber': round,
    'MatchNumber': 1,
    'Location': 'Ground',
    'HomeTeamScore': ?homeScore,
    'AwayTeamScore': ?awayScore,
  };

  setUp(() async {
    await di.reset();
    final teams = <String, Team>{
      for (final (league, name) in [
        (League.nrl, 'Broncos'),
        (League.nrl, 'Storm'),
        (League.nrl, 'Roosters'),
        (League.afl, 'Crows'),
        (League.afl, 'Swans'),
      ])
        '${league.name}-$name': Team(
          dbkey: '${league.name}-$name',
          name: name,
          league: league,
        ),
    };
    final teamsViewModel = _MockTeamsViewModel();
    when(() => teamsViewModel.initialLoadComplete).thenAnswer((_) async {});
    when(
      () => teamsViewModel.findTeam(any()),
    ).thenAnswer((invocation) => teams[invocation.positionalArguments.single]);

    final snapshot = _MockDataSnapshot();
    when(() => snapshot.exists).thenReturn(true);
    when(() => snapshot.value).thenAnswer((_) => storedGames);
    storedGames = <Object?, Object?>{
      'nrl-01-001': gameJson(
        'Broncos',
        'Storm',
        1,
        homeScore: 20,
        awayScore: 10,
      ),
      'nrl-02-001': gameJson(
        'Storm',
        'Broncos',
        2,
        homeScore: 12,
        awayScore: 12,
        // Played last, so newest despite its round.
        dayOfMarch: 28,
      ),
      'nrl-03-001': gameJson(
        'Storm',
        'Broncos',
        3,
        homeScore: 30,
        awayScore: 6,
      ),
      // Not played yet, or only half scored, so in no history.
      'nrl-04-001': gameJson('Broncos', 'Storm', 4),
      'nrl-07-001': gameJson('Broncos', 'Storm', 7, homeScore: 4),
      // An unknown team: the game is skipped.
      'nrl-05-001': gameJson(
        'Broncos',
        'Dragons',
        5,
        homeScore: 1,
        awayScore: 0,
      ),
      'nrl-06-001': gameJson(
        'Roosters',
        'Storm',
        6,
        homeScore: 10,
        awayScore: 8,
      ),
      'afl-01-001': gameJson('Crows', 'Swans', 1, homeScore: 80, awayScore: 70),
    };
    final event = _MockDatabaseEvent();
    when(() => event.snapshot).thenReturn(snapshot);
    final database = _MockDatabaseReference();
    final gamesReference = _MockDatabaseReference();
    when(() => database.child('${p.gamesPathRoot}/comp-2025'))
        .thenReturn(gamesReference);
    when(() => gamesReference.once()).thenAnswer((_) async => event);

    final comps = _MockDAUCompsViewModel();
    // A comp that was never saved has no games to read.
    when(() => comps.daucomps).thenReturn([comp('comp-2025'), comp(null)]);

    gamesViewModel = GamesViewModel(
      comp('comp-2025'),
      comps,
      teamsViewModel: teamsViewModel,
      database: database,
      autoInitialize: false,
    )..completeInitialLoadForTest();
  });

  tearDown(() async => di.reset());

  test(
    'a team history scores each played game from that team\'s side',
    () async {
      final history = await gamesViewModel.getCompleteTeamGameHistory(
        Team(dbkey: 'nrl-Broncos', name: 'Broncos', league: League.nrl),
        League.nrl,
      );

      expect(
        [
          for (final item in history)
            (
              item.roundNumber,
              item.opponentName,
              item.teamScore,
              item.opponentScore,
              item.result,
              item.ladderPoints,
              item.isHomeGame,
              item.competitionName,
            ),
        ],
        [
          (2, 'Storm', 12, 12, 'Draw', 1, false, 'Comp comp-2025'),
          (3, 'Storm', 6, 30, 'Lost', 0, false, 'Comp comp-2025'),
          (1, 'Storm', 20, 10, 'Won', 2, true, 'Comp comp-2025'),
        ],
      );
    },
  );

  test('an AFL win is worth four ladder points', () async {
    final history = await gamesViewModel.getCompleteTeamGameHistory(
      Team(dbkey: 'afl-Crows', name: 'Crows', league: League.afl),
      League.afl,
    );

    expect(
      [for (final item in history) (item.result, item.ladderPoints)],
      [('Won', 4)],
    );
  });

  test(
    'a matchup history has only the two teams\' played games, newest first',
    () async {
      final matchups = await gamesViewModel.getCompleteMatchupHistory(
        Team(dbkey: 'nrl-Storm', name: 'Storm', league: League.nrl),
        Team(dbkey: 'nrl-Broncos', name: 'Broncos', league: League.nrl),
        League.nrl,
      );

      expect([for (final game in matchups) game.fixtureRoundNumber], [2, 3, 1]);
      expect(matchups.last.scoring?.homeTeamScore, 20);
      expect(matchups.last.scoring?.awayTeamScore, 10);
    },
  );

  test('a comp whose games cannot all be read gives no history', () async {
    storedGames = <Object?, Object?>{
      'nrl-01-001': gameJson(
        'Broncos',
        'Storm',
        1,
        homeScore: 20,
        awayScore: 10,
      ),
      // No kickoff time, so the game cannot be built.
      'nrl-02-001': <String, Object?>{
        'HomeTeam': 'Storm',
        'AwayTeam': 'Broncos',
        'RoundNumber': 2,
      },
    };

    final history = await gamesViewModel.getCompleteTeamGameHistory(
      Team(dbkey: 'nrl-Broncos', name: 'Broncos', league: League.nrl),
      League.nrl,
    );

    expect(history, isEmpty);
  });
}
