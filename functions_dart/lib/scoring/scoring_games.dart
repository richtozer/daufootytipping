/// Loading a comp's games for scoring: each with its teams, its official
/// score and the crowd's live scores.
library;

import 'dart:io';

import 'package:dart_functions/comp_records.dart';
import 'package:dart_functions/errors.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';

/// The games of [comp] in its regular season, sorted, each with its teams and
/// scores. Throws [NotFoundError] when a game names a team with no record.
Future<List<Game>> loadScoringGames(RestDatabase db, DAUComp comp) async {
  final teamsByKey = await _loadTeamsByKey(db);
  final liveScoresByGame = _deserializeLiveScores(
    (await db
            .ref(
              '${paths.statsPathRoot}/${comp.dbkey}/${paths.liveScoresBackendRoot}',
            )
            .once())
        .value,
  );

  final gamesValue =
      (await db.ref('${paths.gamesPathRoot}/${comp.dbkey}').once()).value;
  final games = <Game>[];
  if (gamesValue == null) {
    return games;
  }

  final gamesRaw = Map<String, dynamic>.from(gamesValue as Map);
  for (final entry in gamesRaw.entries) {
    final gameRaw = Map<String, dynamic>.from(entry.value as Map);
    final game = _gameWithTeams(entry.key, gameRaw, teamsByKey);
    if (_isOutsideRegularComp(comp, game)) {
      continue;
    }
    game.scoring = Scoring(
      homeTeamScore: (gameRaw['HomeTeamScore'] as num?)?.toInt(),
      awayTeamScore: (gameRaw['AwayTeamScore'] as num?)?.toInt(),
      crowdSourcedScores: _crowdScoresForGame(liveScoresByGame[entry.key]),
    );
    games.add(game);
  }

  games.sort();
  return games;
}

/// Every team, by its lower-cased key.
Future<Map<String, Team>> _loadTeamsByKey(RestDatabase db) async {
  final teamsValue = (await db.ref(paths.teamsPathRoot).once()).value;
  final teamsByKey = <String, Team>{};
  if (teamsValue is! Map) {
    return teamsByKey;
  }
  final teamsRaw = Map<String, dynamic>.from(teamsValue);
  for (final MapEntry(:key, :value) in teamsRaw.entries) {
    if (value is Map) {
      teamsByKey[key.toLowerCase()] = Team.fromJson(
        Map<String, dynamic>.from(value),
        key,
      );
    }
  }
  return teamsByKey;
}

Game _gameWithTeams(
  String gameKey,
  Map<String, dynamic> gameRaw,
  Map<String, Team> teamsByKey,
) {
  final leagueName = gameKey.split('-').first;
  final homeTeamKey = teamLookupKey(leagueName, gameRaw['HomeTeam']);
  final awayTeamKey = teamLookupKey(leagueName, gameRaw['AwayTeam']);
  final homeTeam = teamsByKey[homeTeamKey];
  final awayTeam = teamsByKey[awayTeamKey];
  if (homeTeam == null || awayTeam == null) {
    throw NotFoundError(
      'Team records missing for game $gameKey: $homeTeamKey / $awayTeamKey',
    );
  }
  return Game.fromJson(gameKey, gameRaw, homeTeam, awayTeam);
}

bool _isOutsideRegularComp(DAUComp comp, Game game) {
  final cutoff = switch (game.league) {
    League.afl => comp.aflRegularCompEndDateUTC,
    League.nrl => comp.nrlRegularCompEndDateUTC,
  };
  return cutoff != null && game.startTimeUTC.isAfter(cutoff);
}

/// Each game's `current` live-score snapshot, or the whole entry when it has
/// none.
Map<String, Map<String, dynamic>> _deserializeLiveScores(Object? value) {
  final liveScores = <String, Map<String, dynamic>>{};
  if (value == null) {
    return liveScores;
  }

  final raw = Map<String, dynamic>.from(value as Map);
  for (final entry in raw.entries) {
    final entryValue = entry.value;
    if (entryValue is Map) {
      final current = entryValue['current'];
      liveScores[entry.key] = current is Map
          ? Map<String, dynamic>.from(current)
          : Map<String, dynamic>.from(entryValue);
    }
  }

  return liveScores;
}

List<CrowdSourcedScore>? _crowdScoresForGame(Map<String, dynamic>? current) {
  if (current == null) {
    return null;
  }

  final scores = <CrowdSourcedScore>[];
  for (final rawScore in _crowdScoreValues(current['crowdSourcedScores'])) {
    final score = _tryParseCrowdSourcedScore(rawScore);
    if (score != null) {
      scores.add(score);
    }
  }

  if (scores.isEmpty) {
    scores.addAll(_crowdScoresFromCurrentSnapshot(current));
  }

  return scores.isEmpty ? null : scores;
}

Iterable<Object?> _crowdScoreValues(Object? rawScores) {
  if (rawScores is List) {
    return rawScores;
  }
  if (rawScores is Map) {
    final entries = rawScores.entries.toList()
      ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
    return entries.map((entry) => entry.value);
  }
  return const [];
}

CrowdSourcedScore? _tryParseCrowdSourcedScore(Object? rawScore) {
  if (rawScore is! Map) {
    return null;
  }

  try {
    final data = Map<String, dynamic>.from(rawScore);
    final submittedTimeRaw = data['submittedTimeUTC'];
    final scoreTeamRaw = data['scoreTeam'];
    final tipperIdRaw = data['tipperID'];
    final interimScore = _tryParseInt(data['interimScore']);
    if (submittedTimeRaw is! String ||
        scoreTeamRaw is! String ||
        tipperIdRaw is! String ||
        interimScore == null) {
      return null;
    }

    return CrowdSourcedScore(
      DateTime.parse(submittedTimeRaw),
      ScoringTeam.values.byName(scoreTeamRaw),
      tipperIdRaw,
      interimScore,
      data['gameComplete'] == true,
    );
  } catch (error) {
    stdout.writeln(
      '[backendScoringCommand] ignored malformed live score: $error',
    );
    return null;
  }
}

/// The scores of a `current` snapshot that holds one submission's interim
/// scores directly rather than a list of submissions.
List<CrowdSourcedScore> _crowdScoresFromCurrentSnapshot(
  Map<String, dynamic> current,
) {
  final submittedTimeRaw = current['submittedTimeUTC'];
  final tipperIdRaw = current['tipperID'];
  if (submittedTimeRaw is! String || tipperIdRaw is! String) {
    return const [];
  }

  final submittedTime = DateTime.tryParse(submittedTimeRaw);
  if (submittedTime == null) {
    return const [];
  }

  return [
    for (final (team, rawScore) in [
      (ScoringTeam.home, current['homeInterimScore']),
      (ScoringTeam.away, current['awayInterimScore']),
    ])
      if (_tryParseInt(rawScore) case final interimScore?)
        CrowdSourcedScore(
          submittedTime,
          team,
          tipperIdRaw,
          interimScore,
          current['gameComplete'] == true,
        ),
  ];
}

int? _tryParseInt(Object? value) => switch (value) {
  int() => value,
  num() => value.toInt(),
  String() => int.tryParse(value),
  _ => null,
};
