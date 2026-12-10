import '../models/game.dart';
import '../models/team.dart';
import '../models/league.dart';
import '../models/ladder_team.dart';
import '../models/league_ladder.dart';
import '../models/scoring.dart';

/// The name feeds give a team that is not known yet.
const String _toBeAnnounced = 'To be announced';

class LadderCalculationService {
  /// Builds [league]'s ladder from [allGames], counting only games that start
  /// before [cutoffDate] when one is given.
  ///
  /// The ladder lists the teams that play in those games, named as in
  /// [leagueTeams]. Returns null when [leagueTeams] has none of [league]'s
  /// teams, no known team plays, or no round is finished yet: every game
  /// scored and three hours past the last kickoff.
  LeagueLadder? calculateLadder({
    required List<Game> allGames,
    required List<Team> leagueTeams,
    required League league,
    DateTime? cutoffDate,
  }) {
    final seasonLeagueGames = [
      for (final game in allGames)
        if (game.league == league && _beforeCutoff(game, cutoffDate)) game,
    ];
    final seasonTeamsByKey = _seasonTeams(
      seasonLeagueGames,
      leagueTeams,
      league,
    );
    if (seasonTeamsByKey == null) {
      return null;
    }

    final completedRounds = _finishedRounds(
      seasonLeagueGames,
      DateTime.now().toUtc(),
    );
    if (completedRounds.isEmpty) {
      return null;
    }

    final ladderTeamsMap = {
      for (final team in seasonTeamsByKey.values)
        team.dbkey: LadderTeam(dbkey: team.dbkey, teamName: team.name),
    };
    if (league == League.nrl) {
      _awardByes(ladderTeamsMap, completedRounds);
    }
    _recordResults(ladderTeamsMap, seasonLeagueGames, league);

    for (final ladderTeam in ladderTeamsMap.values) {
      ladderTeam.calculatePercentage();
    }
    final leagueLadder = LeagueLadder(
      league: league,
      teams: ladderTeamsMap.values.toList(),
    );
    leagueLadder.sortLadder();
    leagueLadder.teams.removeWhere(
      (team) => team.points == 0 && team.played == 0,
    );
    return leagueLadder;
  }

  /// The known teams that play in [games], by key, taken from [leagueTeams]
  /// where it has them. Null when [leagueTeams] has none of [league]'s teams
  /// or no known team plays.
  Map<String, Team>? _seasonTeams(
    List<Game> games,
    List<Team> leagueTeams,
    League league,
  ) {
    final leagueTeamsByKey = {
      for (final team in leagueTeams)
        if (team.league == league && team.name != _toBeAnnounced)
          team.dbkey: team,
    };
    if (leagueTeamsByKey.isEmpty) {
      return null;
    }
    final seasonTeamsByKey = <String, Team>{
      for (final game in games)
        for (final team in [game.homeTeam, game.awayTeam])
          if (team.name != _toBeAnnounced)
            team.dbkey: leagueTeamsByKey[team.dbkey] ?? team,
    };
    return seasonTeamsByKey.isEmpty ? null : seasonTeamsByKey;
  }

  /// Whether [game] counts given [cutoffDate]: it starts before it, or there
  /// is none.
  bool _beforeCutoff(Game game, DateTime? cutoffDate) =>
      cutoffDate == null || game.startTimeUTC.isBefore(cutoffDate);

  /// The rounds of [games], each as its games, that are finished at [now].
  List<List<Game>> _finishedRounds(List<Game> games, DateTime now) {
    final gamesByRound = <int, List<Game>>{};
    for (final game in games) {
      gamesByRound.putIfAbsent(game.fixtureRoundNumber, () => []).add(game);
    }
    return [
      for (final roundGames in gamesByRound.values)
        if (_roundFinished(roundGames, now)) roundGames,
    ];
  }

  /// Adds every scored game between two teams on the ladder.
  void _recordResults(
    Map<String, LadderTeam> ladderTeams,
    List<Game> games,
    League league,
  ) {
    for (final game in games) {
      if (game.scoring case Scoring(
        homeTeamScore: final homeScore?,
        awayTeamScore: final awayScore?,
      )) {
        final home = ladderTeams[game.homeTeam.dbkey];
        final away = ladderTeams[game.awayTeam.dbkey];
        if (home != null && away != null) {
          _recordResult(home, away, homeScore, awayScore, league);
        }
      }
    }
  }

  /// Whether a round with [games] is finished at [now]: every game has both
  /// scores and three hours have passed since the last one started.
  bool _roundFinished(List<Game> games, DateTime now) {
    if (games.isEmpty) {
      return false;
    }
    final allScored = games.every(
      (game) =>
          game.scoring?.homeTeamScore != null &&
          game.scoring?.awayTeamScore != null,
    );
    if (!allScored) {
      return false;
    }
    final lastStart = games
        .map((game) => game.startTimeUTC)
        .reduce((a, b) => b.isAfter(a) ? b : a);
    return now.isAfter(lastStart.add(const Duration(hours: 3)));
  }

  /// NRL: two points and a bye for every team on the ladder that did not play
  /// in a finished round.
  void _awardByes(
    Map<String, LadderTeam> ladderTeams,
    List<List<Game>> completedRounds,
  ) {
    for (final games in completedRounds) {
      final teamsThatPlayed = {
        for (final game in games) ...[game.homeTeam.dbkey, game.awayTeam.dbkey],
      };
      for (final entry in ladderTeams.entries) {
        if (!teamsThatPlayed.contains(entry.key)) {
          entry.value.points += 2;
          entry.value.byes += 1;
        }
      }
    }
  }

  /// Adds one scored game to both teams: a win is worth four points in the
  /// AFL and two in the NRL, a draw half that to each.
  void _recordResult(
    LadderTeam home,
    LadderTeam away,
    int homeScore,
    int awayScore,
    League league,
  ) {
    home.played++;
    away.played++;
    home.pointsFor += homeScore;
    home.pointsAgainst += awayScore;
    away.pointsFor += awayScore;
    away.pointsAgainst += homeScore;

    final winPoints = league == League.afl ? 4 : 2;
    if (homeScore == awayScore) {
      home.drawn++;
      away.drawn++;
      home.points += winPoints ~/ 2;
      away.points += winPoints ~/ 2;
      return;
    }
    final (winner, loser) = homeScore > awayScore ? (home, away) : (away, home);
    winner.won++;
    loser.lost++;
    winner.points += winPoints;
  }
}
