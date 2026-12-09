/// Rebuilding a round's stats: each tipper's round stats, and how each cohort
/// tipped each game.
library;

import 'dart:io';

import 'package:dart_functions/comp_records.dart';
import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/backend_tippers.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dart_functions/scoring/scoring_tips.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';

/// One round's rebuild.
class RoundRebuildResult {
  /// The result for [roundNumber].
  const RoundRebuildResult({
    required this.roundNumber,
    required this.tipperCount,
    this.skipped = false,
  });

  /// The round rebuilt.
  final int roundNumber;

  /// The tippers scored: those with a submitted tip, or for a skipped round
  /// every tipper known.
  final int tipperCount;

  /// Whether the round had no games and was skipped.
  final bool skipped;
}

/// Rebuilds rounds of [comp] from [games].
///
/// The tippers and their tips are read for each round that has games, unless
/// they are given: a caller rebuilding every round reads them once and gives
/// them.
class RoundRebuilder {
  /// A rebuilder for [comp]'s [games] at [now]. [allTippers] and
  /// [tipsByTipperRaw], when given, are used instead of reading them.
  RoundRebuilder({
    required this.db,
    required this.comp,
    required this.games,
    required this.now,
    List<Tipper>? allTippers,
    Map<String, dynamic>? tipsByTipperRaw,
  }) : _allTippers = allTippers,
       _tipsByTipperRaw = tipsByTipperRaw;

  /// The database read from and written to.
  final RestDatabase db;

  /// The comp the rounds belong to.
  final DAUComp comp;

  /// The comp's games, from which each round takes its own.
  final List<Game> games;

  /// The time the rebuild scores at.
  final DateTime now;

  final List<Tipper>? _allTippers;
  final Map<String, dynamic>? _tipsByTipperRaw;

  /// Rebuilds round [roundNumber].
  ///
  /// A round with no games throws [NotFoundError], unless [allowEmptyRound],
  /// when it is skipped (and its stats cleared, with [replaceRoundStats]).
  /// [replaceRoundStats] replaces the round's stats rather than updating them.
  /// The game stats go into [gameStatsUpdatesSink] when one is given, and are
  /// written otherwise.
  Future<RoundRebuildResult> rebuild(
    int roundNumber, {
    bool allowEmptyRound = false,
    bool replaceRoundStats = false,
    Map<String, dynamic>? gameStatsUpdatesSink,
  }) async {
    final roundGames = games
        .where((game) => game.getDAURound(comp)?.dAUroundNumber == roundNumber)
        .toList();
    if (roundGames.isEmpty) {
      if (!allowEmptyRound) {
        throw NotFoundError(
          'No games found for round $roundNumber in comp ${comp.dbkey}',
        );
      }
      if (replaceRoundStats) {
        await _roundStatsRef(roundNumber).set(null);
      }
      return RoundRebuildResult(
        roundNumber: roundNumber,
        tipperCount: _allTippers?.length ?? 0,
        skipped: true,
      );
    }

    final allTippers = _allTippers ?? await loadBackendTippers(db);
    final rawTips =
        _tipsByTipperRaw ?? await loadTipsByTipperRaw(db, compKeyOf(comp));
    final tippers = tippersWithSubmittedTips(
      allTippers: allTippers,
      tipsByTipperRaw: rawTips,
    );
    await _writeRoundStats(
      roundNumber,
      roundGames,
      tippers: tippers,
      rawTips: rawTips,
      replace: replaceRoundStats,
    );
    await _writeGameStats(
      roundGames,
      allTippers: allTippers,
      rawTips: rawTips,
      sink: gameStatsUpdatesSink,
    );
    return RoundRebuildResult(
      roundNumber: roundNumber,
      tipperCount: tippers.length,
    );
  }

  RestDatabaseReference _roundStatsRef(int roundNumber) => db.ref(
    '${paths.statsPathRoot}/${comp.dbkey}/'
    '${paths.roundStatsBackendRoot}/$roundNumber',
  );

  /// Scores each of [tippers] on [roundGames].
  Future<void> _writeRoundStats(
    int roundNumber,
    List<Game> roundGames, {
    required List<Tipper> tippers,
    required Map<String, dynamic> rawTips,
    required bool replace,
  }) async {
    final tipsByTipper = buildTipsForRound(
      allTippers: tippers,
      gamesByKey: {for (final game in roundGames) game.dbkey: game},
      tipsByTipperRaw: rawTips,
      now: now,
    );
    final roundStatsUpdates = <String, dynamic>{};
    for (final tipper in tippers) {
      final tipperDbKey = tipper.dbkey;
      if (tipperDbKey == null) {
        continue;
      }
      roundStatsUpdates[tipperDbKey] =
          ScoringCalculator.calculateRoundStatsForTipper(
            roundNumber: roundNumber,
            games: roundGames,
            tipsByGameKey: tipsByTipper[tipperDbKey] ?? <String, Tip>{},
            now: now,
          ).toJson();
    }
    if (roundStatsUpdates.isEmpty) {
      return;
    }
    final roundStatsRef = _roundStatsRef(roundNumber);
    if (replace) {
      await roundStatsRef.set(roundStatsUpdates);
    } else {
      await roundStatsRef.update(roundStatsUpdates);
    }
  }

  /// Works out how each cohort tipped [roundGames]. A game with a result
  /// counts every tipper's missing tip as the default.
  Future<void> _writeGameStats(
    List<Game> roundGames, {
    required List<Tipper> allTippers,
    required Map<String, dynamic> rawTips,
    required Map<String, dynamic>? sink,
  }) async {
    final updates = await backendGameStatsForRound(
      db: db,
      comp: comp,
      roundGames: roundGames,
      allTippers: allTippers,
      tipsByTipper: buildTipsForRound(
        allTippers: allTippers,
        gamesByKey: {for (final game in roundGames) game.dbkey: game},
        tipsByTipperRaw: rawTips,
        now: now,
        defaultTipGamePredicate: hasKnownGameResult,
        requireStartedGameForDefaultTips: false,
      ),
      now: now,
    );
    if (sink != null) {
      sink.addAll(updates);
      return;
    }
    if (updates.isNotEmpty) {
      await db
          .ref(
            '${paths.statsPathRoot}/${comp.dbkey}/'
            '${paths.gameStatsBackendRoot}',
          )
          .update(updates);
    }
  }
}

/// How each started game of [roundGames] was tipped, for the paid and the free
/// cohort, keyed `cohort/gameKey`. A game without a result is published only
/// once tipping has closed for it (see [tippingHasClosed]) and someone in the
/// cohort has tipped it. Public so that the timing can be tested directly.
Future<Map<String, dynamic>> backendGameStatsForRound({
  required RestDatabase db,
  required DAUComp comp,
  required List<Game> roundGames,
  required List<Tipper> allTippers,
  required Map<String, Map<String, Tip>> tipsByTipper,
  required DateTime now,
}) async {
  if (roundGames.isEmpty || allTippers.isEmpty) {
    return <String, dynamic>{};
  }

  final cohorts = <(String, List<Tipper>)>[
    ('paid', allTippers.where((tipper) => tipper.paidForComp(comp)).toList()),
    ('free', allTippers.where((tipper) => !tipper.paidForComp(comp)).toList()),
  ];
  final updates = <String, dynamic>{};
  final tipGraceSeconds = await _loadTipGracePeriodSeconds(db);
  for (final game in roundGames) {
    final hasKnownResult = hasKnownGameResult(game);
    // How the field tipped is published only once tipping has closed (kickoff
    // plus the grace period), not at kickoff: until then a tipper could still
    // see the crowd's choice and change their own.
    final hasTippingClosed = tippingHasClosed(
      game.startTimeUTC,
      now,
      tipGraceSeconds,
    );
    for (final (cohortKey, cohortTippers) in cohorts) {
      final tipsForCohort = cohortTippers
          .map((tipper) => tipsByTipper[tipper.dbkey]?[game.dbkey])
          .toList();
      final hasSubmittedTips = tipsForCohort.any((tip) => tip != null);
      if (!hasKnownResult && (!hasTippingClosed || !hasSubmittedTips)) {
        continue;
      }
      updates['$cohortKey/${game.dbkey}'] =
          ScoringCalculator.calculateGameStatsEntry(
            cohortTippers: cohortTippers,
            tipsForCohort: tipsForCohort,
          ).toJson();
    }
  }
  return updates;
}

/// Turns `cohort/gameKey` updates into one map per cohort. A key without both
/// parts is dropped.
Map<String, dynamic> nestGameStatsUpdates(Map<String, dynamic> flatUpdates) {
  final nestedUpdates = <String, Map<String, dynamic>>{};
  for (final entry in flatUpdates.entries) {
    final separatorIndex = entry.key.indexOf('/');
    if (separatorIndex <= 0 || separatorIndex == entry.key.length - 1) {
      continue;
    }
    final cohortKey = entry.key.substring(0, separatorIndex);
    final gameKey = entry.key.substring(separatorIndex + 1);
    nestedUpdates.putIfAbsent(cohortKey, () => <String, dynamic>{})[gameKey] =
        entry.value;
  }
  return nestedUpdates;
}

/// The tip grace period set under `/AppConfig`: the default when the setting is
/// absent or not valid (as the database rules read it), and the longest allowed
/// when it cannot be read at all, so that a failed read holds the crowd's tips
/// back longer instead of publishing them early.
Future<int> _loadTipGracePeriodSeconds(RestDatabase db) async {
  try {
    final snapshot = await db
        .ref('${paths.configPathRoot}/$tipGracePeriodSecondsKey')
        .once();
    return parseTipGracePeriodSeconds(snapshot.value);
  } on Object catch (error) {
    stdout.writeln(
      '[backendScoring] Tip grace period not read, using the maximum: $error',
    );
    return maxTipGracePeriodSeconds;
  }
}
