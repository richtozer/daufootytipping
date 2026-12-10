import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/ladder_team.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/league_ladder.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/services/ladder_calculation_service.dart';
import 'package:flutter_test/flutter_test.dart';

// Helper function to create a Team (makes test setup cleaner)
Team _createTeam(String dbkey, String name, League league) {
  return Team(dbkey: dbkey, name: name, league: league);
}

// Helper function to create a Game (makes test setup cleaner)
Game _createGame({
  required String dbkey,
  required League league,
  required Team homeTeam,
  required Team awayTeam,
  required DateTime startTime,
  int? homeScore,
  int? awayScore,
  int roundNumber = 1,
}) {
  Scoring? scoring;
  if (homeScore != null && awayScore != null) {
    scoring = Scoring(homeTeamScore: homeScore, awayTeamScore: awayScore);
  }
  return Game(
    dbkey: dbkey,
    league: league,
    homeTeam: homeTeam,
    awayTeam: awayTeam,
    location: 'Test Location',
    startTimeUTC: startTime,
    fixtureRoundNumber: roundNumber,
    fixtureMatchNumber: 1,
    scoring: scoring,
  );
}

void main() {
  group('LadderCalculationService Tests', () {
    late LadderCalculationService service;
    // Define some teams for NRL
    final teamNrlA = _createTeam('nrl-teamA', 'NRL Team A', League.nrl);
    final teamNrlB = _createTeam('nrl-teamB', 'NRL Team B', League.nrl);
    // Define some teams for AFL
    final teamAflA = _createTeam('afl-teamA', 'AFL Team A', League.afl);
    final teamAflB = _createTeam('afl-teamB', 'AFL Team B', League.afl);
    final teamAflC = _createTeam('afl-teamC', 'AFL Team C', League.afl);

    setUp(() {
      service = LadderCalculationService();
    });

    test('should return null if no games are provided', () {
      final ladder = service.calculateLadder(
        allGames: [],
        leagueTeams: [teamNrlA, teamNrlB],
        league: League.nrl,
      );
      expect(ladder, isNull);
    });

    test('should return null if no league teams are provided', () {
      final game1 = _createGame(
        dbkey: 'nrl-1-1',
        homeTeam: teamNrlA,
        awayTeam: teamNrlB,
        league: League.nrl,
        startTime: DateTime.now().subtract(const Duration(days: 1)),
        homeScore: 10,
        awayScore: 0,
      );
      final ladder = service.calculateLadder(
        allGames: [game1],
        leagueTeams: [],
        league: League.nrl,
      );
      expect(ladder, isNull);
    });

    test('should correctly calculate NRL ladder for multiple rounds', () {
      // Create games across 3 rounds to satisfy the minimum requirement
      final game1 = _createGame(
        dbkey: 'nrl-1-1',
        homeTeam: teamNrlA,
        awayTeam: teamNrlB,
        league: League.nrl,
        startTime: DateTime.now().subtract(const Duration(days: 3)),
        homeScore: 12,
        awayScore: 6,
        roundNumber: 1,
      );

      final game2 = _createGame(
        dbkey: 'nrl-2-1',
        homeTeam: teamNrlB,
        awayTeam: teamNrlA,
        league: League.nrl,
        startTime: DateTime.now().subtract(const Duration(days: 2)),
        homeScore: 8,
        awayScore: 14,
        roundNumber: 2,
      );

      final game3 = _createGame(
        dbkey: 'nrl-3-1',
        homeTeam: teamNrlA,
        awayTeam: teamNrlB,
        league: League.nrl,
        startTime: DateTime.now().subtract(const Duration(days: 1)),
        homeScore: 10,
        awayScore: 10,
        roundNumber: 3,
      );

      final ladder = service.calculateLadder(
        allGames: [game1, game2, game3],
        leagueTeams: [teamNrlA, teamNrlB],
        league: League.nrl,
      );

      expect(ladder?.teams.length, 2);
      final ladderTeamA = ladder?.teams.firstWhere(
        (t) => t.teamName == 'NRL Team A',
      );
      final ladderTeamB = ladder?.teams.firstWhere(
        (t) => t.teamName == 'NRL Team B',
      );

      // Team A (Won 2, Drew 1)
      expect(ladderTeamA?.played, 3);
      expect(ladderTeamA?.won, 2);
      expect(ladderTeamA?.lost, 0);
      expect(ladderTeamA?.drawn, 1);
      expect(ladderTeamA?.pointsFor, 36); // 12 + 14 + 10
      expect(ladderTeamA?.pointsAgainst, 24); // 6 + 8 + 10
      expect(ladderTeamA?.points, 5); // NRL: 2 + 2 + 1 = 5 points
      expect(ladderTeamA?.percentage, closeTo(150.0, 0.01));

      // Team B (Lost 2, Drew 1)
      expect(ladderTeamB?.played, 3);
      expect(ladderTeamB?.won, 0);
      expect(ladderTeamB?.lost, 2);
      expect(ladderTeamB?.drawn, 1);
      expect(ladderTeamB?.pointsFor, 24); // 6 + 8 + 10
      expect(ladderTeamB?.pointsAgainst, 36); // 12 + 14 + 10
      expect(ladderTeamB?.points, 1); // NRL: 0 + 0 + 1 = 1 point
      expect(ladderTeamB?.percentage, closeTo(66.67, 0.1));

      // Check sorting (A should be above B)
      expect(ladder?.teams.first.teamName, 'NRL Team A');
    });

    test('should correctly calculate AFL ladder for multiple rounds with wins and draws', () {
      // Round 1 games
      final game1 = _createGame(
        dbkey: 'afl-1-1',
        homeTeam: teamAflA,
        awayTeam: teamAflB,
        league: League.afl,
        startTime: DateTime.now().subtract(const Duration(days: 4)),
        homeScore: 60,
        awayScore: 90,
        roundNumber: 1,
      );
      final game2 = _createGame(
        dbkey: 'afl-1-2',
        homeTeam: teamAflA,
        awayTeam: teamAflC,
        league: League.afl,
        startTime: DateTime.now().subtract(const Duration(days: 3)),
        homeScore: 70,
        awayScore: 70,
        roundNumber: 1,
      );

      // Round 2 games
      final game3 = _createGame(
        dbkey: 'afl-2-1',
        homeTeam: teamAflB,
        awayTeam: teamAflC,
        league: League.afl,
        startTime: DateTime.now().subtract(const Duration(days: 2)),
        homeScore: 85,
        awayScore: 75,
        roundNumber: 2,
      );

      // Round 3 games
      final game4 = _createGame(
        dbkey: 'afl-3-1',
        homeTeam: teamAflC,
        awayTeam: teamAflA,
        league: League.afl,
        startTime: DateTime.now().subtract(const Duration(days: 1)),
        homeScore: 80,
        awayScore: 65,
        roundNumber: 3,
      );

      final ladder = service.calculateLadder(
        allGames: [game1, game2, game3, game4],
        leagueTeams: [teamAflA, teamAflB, teamAflC],
        league: League.afl,
      );

      expect(ladder?.teams.length, 3);
      final ltA = ladder?.teams.firstWhere((t) => t.teamName == 'AFL Team A');
      final ltB = ladder?.teams.firstWhere((t) => t.teamName == 'AFL Team B');
      final ltC = ladder?.teams.firstWhere((t) => t.teamName == 'AFL Team C');

      // Team B (Won 2)
      expect(ltB?.played, 2);
      expect(ltB?.won, 2);
      expect(ltB?.lost, 0);
      expect(ltB?.drawn, 0);
      expect(ltB?.pointsFor, 175); // 90 + 85
      expect(ltB?.pointsAgainst, 135); // 60 + 75
      expect(ltB?.points, 8); // AFL: 4 + 4 = 8 points
      expect(ltB?.percentage, closeTo((175 / 135) * 100, 0.1));

      // Team C (Won 1, Lost 1, Drew 1)
      expect(ltC?.played, 3);
      expect(ltC?.won, 1);
      expect(ltC?.lost, 1);
      expect(ltC?.drawn, 1);
      expect(ltC?.pointsFor, 225); // 70 + 75 + 80
      expect(ltC?.pointsAgainst, 220); // 70 + 85 + 65
      expect(ltC?.points, 6); // AFL: 2 + 0 + 4 = 6 points
      expect(ltC?.percentage, closeTo((225 / 220) * 100, 0.1));

      // Team A (Lost 2, Drew 1)
      expect(ltA?.played, 3);
      expect(ltA?.won, 0);
      expect(ltA?.lost, 2);
      expect(ltA?.drawn, 1);
      expect(ltA?.pointsFor, 195); // 60 + 70 + 65
      expect(ltA?.pointsAgainst, 240); // 90 + 70 + 80
      expect(ltA?.points, 2); // AFL: 0 + 2 + 0 = 2 points
      expect(ltA?.percentage, closeTo((195 / 240) * 100, 0.1));

      // Check sorting: B (8pts), then C (6pts), then A (2pts)
      expect(ladder?.teams[0].teamName, 'AFL Team B');
      expect(ladder?.teams[1].teamName, 'AFL Team C');
      expect(ladder?.teams[2].teamName, 'AFL Team A');
    });

    test('should return null when requesting ladder for different league', () {
      final nrlGame = _createGame(
        dbkey: 'nrl-1-1',
        homeTeam: teamNrlA,
        awayTeam: teamNrlB,
        league: League.nrl,
        startTime: DateTime.now().subtract(const Duration(days: 1)),
        homeScore: 10,
        awayScore: 0,
      );
      final aflLadder = service.calculateLadder(
        allGames: [nrlGame], // Game from NRL
        leagueTeams: [teamAflA, teamAflB], // AFL teams
        league: League.afl, // Requesting AFL ladder
      );
      expect(aflLadder, isNull); // No completed AFL rounds, so null
    });

    test('a game with only one score does not count towards the ladder', () {
      Game scored(String dbkey, int round, int days, int home, int away) =>
          _createGame(
            dbkey: dbkey,
            homeTeam: teamNrlA,
            awayTeam: teamNrlB,
            league: League.nrl,
            startTime: DateTime.now().subtract(Duration(days: days)),
            homeScore: home,
            awayScore: away,
            roundNumber: round,
          );
      final halfScored = Game(
        dbkey: 'nrl-4-1',
        league: League.nrl,
        homeTeam: teamNrlB,
        awayTeam: teamNrlA,
        location: 'Test Location',
        startTimeUTC: DateTime.now().subtract(const Duration(hours: 12)),
        fixtureRoundNumber: 4,
        fixtureMatchNumber: 1,
        scoring: Scoring(homeTeamScore: 30),
      );

      final ladder = service.calculateLadder(
        allGames: [
          scored('nrl-1-1', 1, 3, 12, 6),
          scored('nrl-2-1', 2, 2, 14, 8),
          scored('nrl-3-1', 3, 1, 10, 10),
          halfScored,
        ],
        leagueTeams: [teamNrlA, teamNrlB],
        league: League.nrl,
      );

      final teamA = ladder?.teams.firstWhere((t) => t.teamName == 'NRL Team A');
      final teamB = ladder?.teams.firstWhere((t) => t.teamName == 'NRL Team B');
      expect(teamA?.played, 3);
      expect(teamA?.pointsFor, 36);
      expect(teamA?.pointsAgainst, 24);
      expect(teamB?.played, 3);
      expect(teamB?.pointsFor, 24);
      expect(teamB?.lost, 2);
    });

    test('should return null when games have no scores', () {
      final gameNoScore = _createGame(
        dbkey: 'nrl-1-1',
        homeTeam: teamNrlA,
        awayTeam: teamNrlB,
        league: League.nrl,
        startTime: DateTime.now().subtract(
          const Duration(days: 1),
        ), // No scores
      );
      final ladder = service.calculateLadder(
        allGames: [gameNoScore],
        leagueTeams: [teamNrlA, teamNrlB],
        league: League.nrl,
      );
      expect(ladder, isNull); // No completed rounds with scores, so null
    });

    // Add more tests for percentage edge cases, multiple games, complex sorting scenarios etc.

    test('should correctly award 2 points for an NRL bye', () {
      final teamNrlC = _createTeam('nrl-teamC', 'NRL Team C', League.nrl);
      // 3 rounds of games, where each team has one bye
      final allGames = [
        // Round 1 (C has a bye)
        _createGame(
          dbkey: 'nrl-1-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 3)),
          homeScore: 10,
          awayScore: 0,
          roundNumber: 1,
        ),
        // Round 2 (B has a bye)
        _createGame(
          dbkey: 'nrl-2-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlC,
          startTime: DateTime.now().subtract(const Duration(days: 2)),
          homeScore: 10,
          awayScore: 20,
          roundNumber: 2,
        ),
        // Round 3 (A has a bye)
        _createGame(
          dbkey: 'nrl-3-1',
          league: League.nrl,
          homeTeam: teamNrlB,
          awayTeam: teamNrlC,
          startTime: DateTime.now().subtract(const Duration(days: 1)),
          homeScore: 10,
          awayScore: 0,
          roundNumber: 3,
        ),
      ];

      final ladder = service.calculateLadder(
        allGames: allGames,
        leagueTeams: [teamNrlA, teamNrlB, teamNrlC],
        league: League.nrl,
      );

      expect(ladder, isNotNull);
      final ltA = (ladder ?? fail('No ladder was calculated')).teams.firstWhere(
        (t) => t.teamName == 'NRL Team A',
      );
      final ltB = ladder.teams.firstWhere((t) => t.teamName == 'NRL Team B');
      final ltC = ladder.teams.firstWhere((t) => t.teamName == 'NRL Team C');

      // Team A: 1 win, 1 loss, 1 bye = 2 + 0 + 2 = 4 points
      expect(ltA.byes, 1);
      expect(ltA.points, 4);
      // Team B: 1 win, 1 loss, 1 bye = 2 + 0 + 2 = 4 points
      expect(ltB.byes, 1);
      expect(ltB.points, 4);
      // Team C: 1 win, 1 loss, 1 bye = 2 + 0 + 2 = 4 points
      expect(ltC.byes, 1);
      expect(ltC.points, 4);

      // Check played count (should not include byes)
      expect(ltA.played, 2);
      expect(ltB.played, 2);
      expect(ltC.played, 2);
    });

    test('should not award byes for a round that is not yet fully past', () {
      final teamNrlC = _createTeam('nrl-teamC', 'NRL Team C', League.nrl);
      final allGames = [
        _createGame(
          dbkey: 'nrl-1-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 10)),
          homeScore: 10,
          awayScore: 0,
          roundNumber: 1,
        ),
        _createGame(
          dbkey: 'nrl-2-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlC,
          startTime: DateTime.now().subtract(const Duration(days: 9)),
          homeScore: 10,
          awayScore: 20,
          roundNumber: 2,
        ),
        _createGame(
          dbkey: 'nrl-3-1',
          league: League.nrl,
          homeTeam: teamNrlB,
          awayTeam: teamNrlC,
          startTime: DateTime.now().subtract(const Duration(days: 8)),
          homeScore: 10,
          awayScore: 0,
          roundNumber: 3,
        ),
        // Round 4 is in the future, so C's bye should not be counted
        _createGame(
          dbkey: 'nrl-4-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().add(const Duration(days: 1)),
          roundNumber: 4,
        ),
      ];

      final ladder = service.calculateLadder(
        allGames: allGames,
        leagueTeams: [teamNrlA, teamNrlB, teamNrlC],
        league: League.nrl,
      );

      expect(ladder, isNotNull);
      final ltC = (ladder ?? fail('No ladder was calculated')).teams.firstWhere(
        (t) => t.teamName == 'NRL Team C',
      );
      // Team C has a bye in round 1 (completed) and round 4 (future)
      // Only the bye from round 1 should be counted.
      expect(ltC.byes, 1);
      expect(ltC.points, 4); // 2 from bye, 2 from win
      expect(ltC.played, 2);
    });

    test('should exclude expansion teams that do not appear in the selected season games', () {
      final expansionTeam = _createTeam('nrl-dolphins', 'Dolphins', League.nrl);
      final allGames = [
        _createGame(
          dbkey: 'nrl-1-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 3)),
          homeScore: 12,
          awayScore: 0,
          roundNumber: 1,
        ),
        _createGame(
          dbkey: 'nrl-2-1',
          league: League.nrl,
          homeTeam: teamNrlB,
          awayTeam: teamNrlA,
          startTime: DateTime.now().subtract(const Duration(days: 2)),
          homeScore: 8,
          awayScore: 20,
          roundNumber: 2,
        ),
        _createGame(
          dbkey: 'nrl-3-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 1)),
          homeScore: 10,
          awayScore: 4,
          roundNumber: 3,
        ),
      ];

      final ladder = service.calculateLadder(
        allGames: allGames,
        leagueTeams: [teamNrlA, teamNrlB, expansionTeam],
        league: League.nrl,
      );

      expect(ladder, isNotNull);
      expect(ladder?.teams.length, 2);
      expect(ladder?.teams.any((t) => t.teamName == 'Dolphins'), isFalse);
    });

    test('should ignore "To be announced" teams in ladder calculation', () {
      final dummyTeam = _createTeam('nrl-tba', 'To be announced', League.nrl);
      final allGames = [
        _createGame(
          dbkey: 'nrl-1-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 3)),
          homeScore: 10,
          awayScore: 0,
          roundNumber: 1,
        ),
        _createGame(
          dbkey: 'nrl-2-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 2)),
          homeScore: 10,
          awayScore: 20,
          roundNumber: 2,
        ),
        _createGame(
          dbkey: 'nrl-3-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 1)),
          homeScore: 10,
          awayScore: 10,
          roundNumber: 3,
        ),
      ];
      final ladder = service.calculateLadder(
        allGames: allGames,
        leagueTeams: [teamNrlA, teamNrlB, dummyTeam],
        league: League.nrl,
      );
      expect(ladder, isNotNull);
      expect(ladder?.teams.length, 2);
      final hasDummyTeam = (ladder ?? fail('No ladder was calculated')).teams
          .any((t) => t.teamName == 'To be announced');
      expect(hasDummyTeam, isFalse);
    });

    test('should exclude games after the cutoff date', () {
      final cutoffDate = DateTime.now().subtract(const Duration(days: 2));
      final allGames = [
        // 3 completed rounds before cutoff
        _createGame(
          dbkey: 'nrl-1-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 5)),
          homeScore: 10,
          awayScore: 0,
          roundNumber: 1,
        ),
        _createGame(
          dbkey: 'nrl-2-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 4)),
          homeScore: 10,
          awayScore: 0,
          roundNumber: 2,
        ),
        _createGame(
          dbkey: 'nrl-3-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 3)),
          homeScore: 10,
          awayScore: 0,
          roundNumber: 3,
        ),
        // This game is after cutoff, should be excluded
        _createGame(
          dbkey: 'nrl-4-1',
          league: League.nrl,
          homeTeam: teamNrlA,
          awayTeam: teamNrlB,
          startTime: DateTime.now().subtract(const Duration(days: 1)),
          homeScore: 10,
          awayScore: 10,
          roundNumber: 4,
        ),
      ];

      final ladder = service.calculateLadder(
        allGames: allGames,
        leagueTeams: [teamNrlA, teamNrlB],
        league: League.nrl,
        cutoffDate: cutoffDate,
      );

      // Ladder should be calculated, but only with games before the cutoff.
      expect(ladder, isNotNull);
      expect(ladder?.teams.length, 2);
      final ladderTeamA = (ladder ?? fail('No ladder was calculated')).teams
          .firstWhere((t) => t.teamName == 'NRL Team A');
      // Team A won 3 games before the cutoff.
      expect(ladderTeamA.won, 3);
      expect(ladderTeamA.played, 3);
    });
  });

  group('which games and teams count', () {
    final service = LadderCalculationService();
    final teamA = _createTeam('nrl-teamA', 'NRL Team A', League.nrl);
    final teamB = _createTeam('nrl-teamB', 'NRL Team B', League.nrl);
    final teamC = _createTeam('nrl-teamC', 'NRL Team C', League.nrl);
    final tba = _createTeam('nrl-tba', 'To be announced', League.nrl);
    final aflA = _createTeam('afl-teamA', 'AFL Team A', League.afl);
    final aflB = _createTeam('afl-teamB', 'AFL Team B', League.afl);
    final aflC = _createTeam('afl-teamC', 'AFL Team C', League.afl);
    final now = DateTime.now().toUtc();

    Game game(
      Team home,
      Team away, {
      required DateTime start,
      (int, int)? score,
      int round = 1,
      League league = League.nrl,
    }) => _createGame(
      dbkey: '${home.dbkey}-${away.dbkey}-$round',
      league: league,
      homeTeam: home,
      awayTeam: away,
      startTime: start,
      homeScore: score?.$1,
      awayScore: score?.$2,
      roundNumber: round,
    );

    /// Round 1, played a day ago: A beat B.
    Game aBeatB() => game(
      teamA,
      teamB,
      start: now.subtract(const Duration(days: 1)),
      score: (20, 10),
    );

    test('a game that starts exactly at the cutoff is left out', () {
      final cutoff = now.subtract(const Duration(days: 1));
      final ladder = service.calculateLadder(
        allGames: [
          game(
            teamA,
            teamB,
            start: now.subtract(const Duration(days: 2)),
            score: (20, 10),
          ),
          game(teamB, teamA, start: cutoff, score: (30, 0), round: 2),
        ],
        leagueTeams: [teamA, teamB],
        league: League.nrl,
        cutoffDate: cutoff,
      );
      expect(ladder?.teams.first.played, 1);
    });

    test('a team list with only "To be announced" gives no ladder', () {
      final ladder = service.calculateLadder(
        allGames: [aBeatB()],
        leagueTeams: [tba],
        league: League.nrl,
      );
      expect(ladder, isNull);
    });

    test('a team list with only the other league\'s teams gives no ladder', () {
      final ladder = service.calculateLadder(
        allGames: [aBeatB()],
        leagueTeams: [aflA, aflB],
        league: League.nrl,
      );
      expect(ladder, isNull);
    });

    test('games with only "To be announced" teams give no ladder', () {
      final ladder = service.calculateLadder(
        allGames: [
          game(
            tba,
            tba,
            start: now.subtract(const Duration(days: 1)),
            score: (1, 0),
          ),
        ],
        leagueTeams: [teamA, teamB],
        league: League.nrl,
      );
      expect(ladder, isNull);
    });

    test('a team takes its name from the team list, not the game', () {
      final renamedA = _createTeam('nrl-teamA', 'Old Name A', League.nrl);
      final ladder = service.calculateLadder(
        allGames: [
          game(
            renamedA,
            teamB,
            start: now.subtract(const Duration(days: 1)),
            score: (20, 10),
          ),
        ],
        leagueTeams: [teamA, teamB],
        league: League.nrl,
      );
      expect(ladder?.teams.map((t) => t.teamName), contains('NRL Team A'));
    });

    for (final (home, away) in [(teamC, tba), (tba, teamC)]) {
      test('a scored game ${home.name} v ${away.name} is skipped, and C gets '
          'no bye for that round', () {
        final ladder = service.calculateLadder(
          allGames: [
            // Listed first, so the games after it must still be counted.
            game(
              home,
              away,
              start: now.subtract(const Duration(days: 1)),
              score: (5, 3),
            ),
            aBeatB(),
          ],
          leagueTeams: [teamA, teamB, teamC],
          league: League.nrl,
        );
        expect(
          ladder?.teams.map((t) => t.dbkey),
          ['nrl-teamA', 'nrl-teamB'],
          reason:
              'C played only "To be announced", so it has no result and no '
              'bye',
        );
      });
    }

    for (final (missing, scoring) in [
      ('home', Scoring(awayTeamScore: 3)),
      ('away', Scoring(homeTeamScore: 3)),
    ]) {
      test(
        'a round where one game lacks its $missing score is not finished',
        () {
          final halfScored = Game(
            dbkey: 'nrl-1-2',
            league: League.nrl,
            homeTeam: teamC,
            awayTeam: teamA,
            location: 'Test Location',
            startTimeUTC: now.subtract(const Duration(days: 1)),
            fixtureRoundNumber: 1,
            fixtureMatchNumber: 2,
            scoring: scoring,
          );
          final ladder = service.calculateLadder(
            allGames: [aBeatB(), halfScored],
            leagueTeams: [teamA, teamB, teamC],
            league: League.nrl,
          );
          expect(ladder, isNull);
        },
      );
    }

    for (final latestFirst in [false, true]) {
      test('a round is unfinished while its latest game is under three hours '
          'old (latest listed ${latestFirst ? 'first' : 'last'})', () {
        final recent = game(
          teamC,
          teamA,
          start: now.subtract(const Duration(hours: 1)),
          score: (5, 3),
        );
        final ladder = service.calculateLadder(
          allGames: latestFirst ? [recent, aBeatB()] : [aBeatB(), recent],
          leagueTeams: [teamA, teamB, teamC],
          league: League.nrl,
        );
        expect(ladder, isNull);
      });
    }

    for (final (ago, finished) in [
      (const Duration(hours: 2, minutes: 59), false),
      (const Duration(hours: 3, minutes: 1), true),
    ]) {
      test('a game that started $ago ago ${finished ? 'has' : 'has not'} '
          'finished its round', () {
        final ladder = service.calculateLadder(
          allGames: [
            game(
              teamA,
              teamB,
              start: DateTime.now().toUtc().subtract(ago),
              score: (2, 1),
            ),
          ],
          leagueTeams: [teamA, teamB],
          league: League.nrl,
        );
        expect(ladder != null, finished);
      });
    }

    test('a team missing from the team list keeps the game\'s name', () {
      final ladder = service.calculateLadder(
        allGames: [aBeatB()],
        leagueTeams: [teamA],
        league: League.nrl,
      );
      expect(ladder?.teams.map((t) => t.teamName), [
        'NRL Team A',
        'NRL Team B',
      ]);
    });

    test('the other league\'s games and teams change nothing', () {
      LeagueLadder? ladderOf(List<Game> games, List<Team> teams) =>
          service.calculateLadder(
            allGames: games,
            leagueTeams: teams,
            league: League.nrl,
          );
      final nrlOnly = ladderOf([aBeatB()], [teamA, teamB, teamC]);
      final mixed = ladderOf(
        [
          game(
            aflA,
            aflC,
            start: now.subtract(const Duration(days: 1)),
            score: (90, 10),
            league: League.afl,
          ),
          aBeatB(),
          game(
            aflB,
            aflA,
            start: now.subtract(const Duration(days: 2)),
            score: (50, 60),
            round: 2,
            league: League.afl,
          ),
        ],
        [aflA, teamA, aflB, teamB, aflC, teamC],
      );
      String summary(LeagueLadder? ladder) => [
        for (final t in ladder?.teams ?? const <LadderTeam>[])
          '${t.dbkey} ${t.played} ${t.points} ${t.byes} ${t.pointsFor}',
      ].join(', ');
      expect(nrlOnly, isNotNull);
      expect(summary(mixed), summary(nrlOnly));
    });

    test('a scored game counts even while its round is unfinished, but that '
        'round gives no byes', () {
      final ladder = service.calculateLadder(
        allGames: [
          aBeatB(),
          game(
            teamC,
            teamA,
            start: now.subtract(const Duration(hours: 1)),
            score: (5, 3),
            round: 2,
          ),
        ],
        leagueTeams: [teamA, teamB, teamC],
        league: League.nrl,
      );
      final a = ladder?.teams.firstWhere((t) => t.dbkey == 'nrl-teamA');
      final b = ladder?.teams.firstWhere((t) => t.dbkey == 'nrl-teamB');
      final c = ladder?.teams.firstWhere((t) => t.dbkey == 'nrl-teamC');
      expect(a?.played, 2);
      expect(b?.byes, 0, reason: 'round 2 is not finished');
      expect((c?.played, c?.byes), (1, 1));
    });

    test('an NRL team with only byes stays on the ladder', () {
      final ladder = service.calculateLadder(
        allGames: [
          aBeatB(),
          game(teamC, teamA, start: now.add(const Duration(days: 6)), round: 2),
        ],
        leagueTeams: [teamA, teamB, teamC],
        league: League.nrl,
      );
      final c = ladder?.teams.firstWhere((t) => t.dbkey == 'nrl-teamC');
      expect((c?.played, c?.points, c?.byes), (0, 2, 1));
    });

    test('an AFL team with no finished game is left off the ladder', () {
      final ladder = service.calculateLadder(
        allGames: [
          game(
            aflA,
            aflB,
            start: now.subtract(const Duration(days: 1)),
            score: (80, 70),
            league: League.afl,
          ),
          game(
            aflC,
            aflA,
            start: now.add(const Duration(days: 6)),
            round: 2,
            league: League.afl,
          ),
        ],
        leagueTeams: [aflA, aflB, aflC],
        league: League.afl,
      );
      expect(ladder?.teams.map((t) => t.dbkey), ['afl-teamA', 'afl-teamB']);
    });
  });
}
