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
  final teams = <String, Team>{
    for (final entry in (data['Teams'] as _JsonObject).entries)
      entry.key: Team.fromJson(Map.of(entry.value as _JsonObject), entry.key),
  };
  final allStats = data['Stats'] as _JsonObject;
  final stats = Map.of(allStats[compKey] as _JsonObject);
  final allGames = data['DAUCompsGames'] as _JsonObject;
  final games = <String, Game>{};
  for (final entry in (allGames[compKey] as _JsonObject).entries) {
    final key = entry.key;
    final raw = Map.of(entry.value as _JsonObject);
    final league = key.substring(0, 3);
    final game = Game.fromJson(
      key,
      raw,
      teams['$league-${raw['HomeTeam']}']!,
      teams['$league-${raw['AwayTeam']}']!,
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
  final tippers = <Tipper>[
    for (final entry in (data['AllTippers'] as _JsonObject).entries)
      Tipper.fromJson(Map.of(entry.value as _JsonObject), entry.key)
        ..compsPaidFor = [comp],
  ];
  final tipsByTipper = <String, Map<String, Tip>>{};
  for (final tipper in tippers) {
    final allTips = data['AllTips'] as _JsonObject;
    final compTips = allTips[compKey] as _JsonObject;
    final rawTips = compTips[tipper.dbkey] as _JsonObject;
    tipsByTipper[tipper.dbkey!] = {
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
    for (final game in games.values.where(
      (g) => !now.isBefore(g.startTimeUTC),
    )) {
      tipsByTipper[tipper.dbkey]!.putIfAbsent(
        game.dbkey,
        () => Tip(
          game: game,
          tipper: tipper,
          tip: GameResult.d,
          submittedTimeUTC: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        ),
      );
    }
  }
  stats['round_stats_backend_v1'] = {
    for (final round in rounds)
      '${round.dAUroundNumber}': {
        for (final tipper in tippers)
          tipper.dbkey!: ScoringCalculator.calculateRoundStatsForTipper(
            roundNumber: round.dAUroundNumber,
            games: round.games,
            tipsByGameKey: tipsByTipper[tipper.dbkey]!,
            now: now,
          ).toJson(),
      },
  };
  stats['game_stats_backend_v1'] = {
    'paid': {
      for (final game in games.values.where(
        (g) => !now.isBefore(g.startTimeUTC),
      ))
        game.dbkey: ScoringCalculator.calculateGameStatsEntry(
          cohortTippers: tippers,
          tipsForCohort: [
            for (final tipper in tippers)
              tipsByTipper[tipper.dbkey]![game.dbkey],
          ],
        ).toJson(),
    },
  };
  allStats[compKey] = stats;
  stdout.writeln(
    '$compKey: calculated ${rounds.length} rounds and ${games.length} games with shared scoring code.',
  );
}
