// Offline demo enrichment using the same models/calculators as the backend.
import 'dart:convert';
import 'dart:io';
import 'package:dau_shared/dau_shared.dart';

typedef _JsonObject = Map<String, Object?>;

void main(List<String> args) {
  if (args.length != 2) {
    throw ArgumentError(
      'Usage: dart run bin/demo_stats.dart competition.json UTC-anchor',
    );
  }
  final file = File(args[0]);
  final data = jsonDecode(file.readAsStringSync()) as _JsonObject;
  final now = DateTime.parse(args[1]).toUtc();
  if ((data['AppConfig'] as _JsonObject)['currentDAUComp'] !=
      'demo-celebrity-2026') {
    throw ArgumentError('Not a demo dataset');
  }
  // The current comp and each past season the generator added.
  for (final compKey in (data['Stats'] as _JsonObject).keys) {
    _scoreComp(data, compKey, now);
  }
  file.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(data)}\n',
  );
}

/// A demo tipper with its database key and its tips for one comp.
typedef _DemoTipper = ({String key, Tipper tipper, Map<String, Tip> tips});

/// Writes the backend's round and game stats for one demo comp into `data`.
void _scoreComp(_JsonObject data, String compKey, DateTime now) {
  final allComps = data['AllDAUComps'] as _JsonObject;
  final rawComp = Map.of(allComps[compKey] as _JsonObject);
  final rounds = <DAURound>[
    for (final (index, raw)
        in (rawComp['combinedRounds2'] as List<Object?>).indexed)
      DAURound.fromJson(Map.of(raw as _JsonObject), index + 1),
  ];
  final comp = DAUComp.fromJson(rawComp, compKey, rounds);
  final games = _loadGames(data, compKey, comp);
  final startedGames = [
    for (final game in games.values)
      if (!now.isBefore(game.startTimeUTC)) game,
  ];
  final tippers = <_DemoTipper>[
    for (final entry in (data['AllTippers'] as _JsonObject).entries)
      _loadTipper(
        entry.key,
        Map.of(entry.value as _JsonObject),
        _tipsOf(data, compKey, entry.key),
        comp,
        games,
        startedGames,
      ),
  ];
  final cohortTippers = [for (final tipper in tippers) tipper.tipper];
  final allStats = data['Stats'] as _JsonObject;
  final stats = Map.of(allStats[compKey] as _JsonObject);
  stats['round_stats_backend_v1'] = {
    for (final round in rounds)
      '${round.dAUroundNumber}': {
        for (final tipper in tippers)
          tipper.key: ScoringCalculator.calculateRoundStatsForTipper(
            roundNumber: round.dAUroundNumber,
            games: round.games,
            tipsByGameKey: tipper.tips,
            now: now,
          ).toJson(),
      },
  };
  stats['game_stats_backend_v1'] = {
    'paid': {
      for (final game in startedGames)
        game.dbkey: ScoringCalculator.calculateGameStatsEntry(
          cohortTippers: cohortTippers,
          tipsForCohort: [
            for (final tipper in tippers) tipper.tips[game.dbkey],
          ],
        ).toJson(),
    },
  };
  allStats[compKey] = stats;
  stdout.writeln(
    '$compKey: calculated ${rounds.length} rounds and ${games.length} games with shared scoring code.',
  );
}

/// The raw tips one tipper made in one comp.
_JsonObject _tipsOf(_JsonObject data, String compKey, String tipperKey) {
  final allTips = data['AllTips'] as _JsonObject;
  return (allTips[compKey] as _JsonObject)[tipperKey] as _JsonObject;
}

/// Loads the comp's scored games by key and adds each to its round.
Map<String, Game> _loadGames(_JsonObject data, String compKey, DAUComp comp) {
  final teams = <String, Team>{
    for (final entry in (data['Teams'] as _JsonObject).entries)
      entry.key: Team.fromJson(Map.of(entry.value as _JsonObject), entry.key),
  };
  Team team(String teamKey) =>
      teams[teamKey] ?? (throw StateError('Unknown team $teamKey'));

  final allGames = data['DAUCompsGames'] as _JsonObject;
  final games = <String, Game>{};
  for (final entry in (allGames[compKey] as _JsonObject).entries) {
    final key = entry.key;
    final raw = Map.of(entry.value as _JsonObject);
    final league = key.substring(0, 3);
    final game = Game.fromJson(
      key,
      raw,
      team('$league-${raw['HomeTeam']}'),
      team('$league-${raw['AwayTeam']}'),
    );
    game.scoring = Scoring(
      homeTeamScore: raw['HomeTeamScore'] as int?,
      awayTeamScore: raw['AwayTeamScore'] as int?,
    );
    // A past season's finals come after its cutoff, so they belong to no
    // round and are not scored, as in the app.
    final matchedRound = game.getDAURound(comp);
    if (matchedRound == null) continue;
    games[key] = game;
    // DAURound's default games list is const; populate with a new list.
    matchedRound.games = [...matchedRound.games, game];
  }
  return games;
}

/// Loads one tipper and their tips on [games], defaulting started games.
_DemoTipper _loadTipper(
  String tipperKey,
  _JsonObject rawTipper,
  _JsonObject rawTips,
  DAUComp comp,
  Map<String, Game> games,
  List<Game> startedGames,
) {
  final tipper = Tipper.fromJson(rawTipper, tipperKey)..compsPaidFor = [comp];
  final tips = <String, Tip>{
    for (final entry in rawTips.entries)
      // Tips on unscored finals are left out with their games.
      if (games[entry.key] case final game?)
        entry.key: Tip.fromJson(
          entry.value as _JsonObject,
          entry.key,
          tipper,
          game,
        ),
  };
  // Match backend defaults: missing tips on started games become Away.
  for (final game in startedGames) {
    tips.putIfAbsent(
      game.dbkey,
      () => Tip(
        game: game,
        tipper: tipper,
        tip: GameResult.d,
        submittedTimeUTC: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      ),
    );
  }
  return (key: tipperKey, tipper: tipper, tips: tips);
}
