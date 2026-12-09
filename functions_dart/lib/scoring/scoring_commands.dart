/// The backend scoring commands: rescoring after a tip, an official or live
/// score, or an administrator's request, and deriving a game's live score.
library;

import 'dart:convert';

import 'package:dart_functions/comp_records.dart';
import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/backend_tippers.dart';
import 'package:dart_functions/live_scores/live_score_aggregation.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dart_functions/scoring/round_rebuild.dart';
import 'package:dart_functions/scoring/scoring_command_claim.dart';
import 'package:dart_functions/scoring/scoring_games.dart';
import 'package:dart_functions/scoring/scoring_tips.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';

/// Runs [command] against [db] at [now].
Future<BackendScoringCommandResult> executeBackendScoringCommand({
  required RestDatabase db,
  required BackendScoringCommand command,
  required DateTime now,
}) => switch (command.commandType) {
  BackendScoringCommandType.tipWritten => _claimed(db, command, now, _scoreTip),
  BackendScoringCommandType.officialScoreWritten ||
  BackendScoringCommandType.liveScoreWritten => _claimed(
    db,
    command,
    now,
    _scoreGameRound,
  ),
  BackendScoringCommandType.adminRescore => _claimed(
    db,
    command,
    now,
    _rescoreComp,
  ),
  BackendScoringCommandType.liveScoreHistoryWritten =>
    _aggregateLiveScoreHistory(db, command),
};

/// The id of the command raised by [sourceEventId]: the same event always
/// gives the same id, so its replay is recognised.
String buildBackendScoringCommandId(String sourceEventId) =>
    'event_${base64Url.encode(utf8.encode(sourceEventId))}';

/// A command handler, given the claim it runs under.
typedef _ClaimedCommandHandler =
    Future<BackendScoringCommandResult> Function(
      RestDatabase db,
      BackendScoringCommand command,
      DateTime now,
      ClaimedScoringCommand claim,
    );

/// Claims [command] and hands it to [handler], or answers a replay or a
/// duplicate without running it.
Future<BackendScoringCommandResult> _claimed(
  RestDatabase db,
  BackendScoringCommand command,
  DateTime now,
  _ClaimedCommandHandler handler,
) async => switch (await claimScoringCommand(db, command, now)) {
  SkippedScoringCommand(:final result) => result,
  final ClaimedScoringCommand claim => await handler(db, command, now, claim),
};

/// Derives the game's `current` live-score snapshot from its `history`.
///
/// There is no idempotency record: every run recomputes from the whole of
/// `history`, so a duplicated or replayed command is harmless, and a record per
/// submission would only be more writes.
Future<BackendScoringCommandResult> _aggregateLiveScoreHistory(
  RestDatabase db,
  BackendScoringCommand command,
) async {
  final gameKey = command.gameKey;
  if (gameKey == null) {
    throw InvalidArgumentError('liveScoreHistoryWritten requires gameKey');
  }
  final AggregationOutcome outcome;
  try {
    outcome = await runLiveScoreAggregation(
      database: db,
      compKey: command.compKey,
      gameKey: gameKey,
    );
  } on ArgumentError catch (error) {
    throw InvalidArgumentError(error.message.toString());
  }
  final changedNothing =
      outcome != AggregationOutcome.written &&
      outcome != AggregationOutcome.clearedForOfficial;
  return BackendScoringCommandResult(
    status: 'completed',
    skipped: changedNothing,
    commandId: command.commandId,
    commandType: command.commandType.apiValue,
    scopeKey: command.scopeKey,
    compKey: command.compKey,
    message: 'Live score aggregation: ${outcome.name}.',
  );
}

/// Rescores the round of the tipped game for the one tipper.
///
/// A missing comp or tipper fails before the claimed run starts, so it is not
/// recorded as a failure.
Future<BackendScoringCommandResult> _scoreTip(
  RestDatabase db,
  BackendScoringCommand command,
  DateTime now,
  ClaimedScoringCommand claim,
) async {
  final comp = await loadComp(db, command.compKey);
  final tipper = await loadBackendTipper(
    db,
    command.tipperId ?? (throw ArgumentError('tipWritten requires tipperId')),
  );

  return claim.run(() async {
    final games = await loadScoringGames(db, comp);
    final roundNumber = _roundOfCommandGame(command, comp, games);
    final roundGames = games
        .where((game) => game.getDAURound(comp)?.dAUroundNumber == roundNumber)
        .toList();
    final roundStats = ScoringCalculator.calculateRoundStatsForTipper(
      roundNumber: roundNumber,
      games: roundGames,
      tipsByGameKey: await loadTipsForTipper(
        db: db,
        compKey: command.compKey,
        tipper: tipper,
        gamesByKey: {for (final game in roundGames) game.dbkey: game},
        now: now,
      ),
      now: now,
    );
    await db
        .ref(
          '${paths.statsPathRoot}/${command.compKey}/'
          '${paths.roundStatsBackendRoot}/$roundNumber/${tipper.dbkey}',
        )
        .set(roundStats.toJson());
    return (
      message:
          'Round stats updated for round $roundNumber tipper ${tipper.dbkey}.',
      statusDetails: const <String, Object?>{},
    );
  });
}

/// Rescores the whole round of the scored game, for every tipper.
///
/// A missing comp, game or round fails before the claimed run starts, so it is
/// not recorded as a failure.
Future<BackendScoringCommandResult> _scoreGameRound(
  RestDatabase db,
  BackendScoringCommand command,
  DateTime now,
  ClaimedScoringCommand claim,
) async {
  final comp = await loadComp(db, command.compKey);
  final games = await loadScoringGames(db, comp);
  final roundNumber = _roundOfCommandGame(command, comp, games);

  return claim.run(() async {
    final rebuildResult = await RoundRebuilder(
      db: db,
      comp: comp,
      games: games,
      now: now,
    ).rebuild(roundNumber);
    return (
      message:
          'Round stats updated for round $roundNumber across ${rebuildResult.tipperCount} tippers.',
      statusDetails: const <String, Object?>{},
    );
  });
}

/// Rescores one round, or every round of the comp, for every tipper.
Future<BackendScoringCommandResult> _rescoreComp(
  RestDatabase db,
  BackendScoringCommand command,
  DateTime now,
  ClaimedScoringCommand claim,
) => claim.run(() async {
  final comp = await loadComp(db, command.compKey);
  final games = await loadScoringGames(db, comp);
  final allTippers = await loadBackendTippers(db);
  final tipsByTipperRaw = await loadTipsByTipperRaw(db, command.compKey);
  final rebuilder = RoundRebuilder(
    db: db,
    comp: comp,
    games: games,
    now: now,
    allTippers: allTippers,
    tipsByTipperRaw: tipsByTipperRaw,
  );
  final requestedRoundNumber = command.roundNumber;
  final (rebuilt, skipped) = requestedRoundNumber == null
      ? await _rescoreAllRounds(db, rebuilder)
      : (await _rescoreOneRound(rebuilder, requestedRoundNumber), <int>[]);

  final tipperCount = rebuilt.isNotEmpty
      ? rebuilt.first.tipperCount
      : tippersWithSubmittedTips(
          allTippers: allTippers,
          tipsByTipperRaw: tipsByTipperRaw,
        ).length;
  return (
    message: requestedRoundNumber != null
        ? 'Admin rescore completed for round $requestedRoundNumber across $tipperCount tippers.'
        : 'Admin rescore completed for ${rebuilt.length} rounds across $tipperCount tippers; skipped ${skipped.length} empty rounds.',
    statusDetails: <String, Object?>{
      'roundsRebuilt': [for (final result in rebuilt) result.roundNumber],
      'roundsSkipped': skipped,
    },
  );
});

Future<List<RoundRebuildResult>> _rescoreOneRound(
  RoundRebuilder rebuilder,
  int roundNumber,
) async {
  if (_findRoundByNumber(rebuilder.comp, roundNumber) == null) {
    throw NotFoundError(
      'Round $roundNumber not found for comp ${compKeyOf(rebuilder.comp)}',
    );
  }
  return [await rebuilder.rebuild(roundNumber, replaceRoundStats: true)];
}

/// Rebuilds every round, skipping those with no games, and replaces the comp's
/// game stats with what the rounds publish.
Future<(List<RoundRebuildResult>, List<int>)> _rescoreAllRounds(
  RestDatabase db,
  RoundRebuilder rebuilder,
) async {
  final rebuilt = <RoundRebuildResult>[];
  final skipped = <int>[];
  final gameStatsUpdates = <String, dynamic>{};
  for (final round in rebuilder.comp.daurounds) {
    final result = await rebuilder.rebuild(
      round.dAUroundNumber,
      allowEmptyRound: true,
      replaceRoundStats: true,
      gameStatsUpdatesSink: gameStatsUpdates,
    );
    if (result.skipped) {
      skipped.add(round.dAUroundNumber);
    } else {
      rebuilt.add(result);
    }
  }
  await db
      .ref(
        '${paths.statsPathRoot}/${compKeyOf(rebuilder.comp)}/'
        '${paths.gameStatsBackendRoot}',
      )
      .set(nestGameStatsUpdates(gameStatsUpdates));
  return (rebuilt, skipped);
}

/// The round of the command's game. Throws [NotFoundError] when the game, or
/// its round, is not in [games].
int _roundOfCommandGame(
  BackendScoringCommand command,
  DAUComp comp,
  List<Game> games,
) {
  final targetGame = games
      .where((game) => game.dbkey == command.gameKey)
      .firstOrNull;
  if (targetGame == null) {
    throw NotFoundError(
      'Game ${command.gameKey} not found for comp ${command.compKey}',
    );
  }
  final roundNumber = targetGame.getDAURound(comp)?.dAUroundNumber;
  if (roundNumber == null) {
    throw NotFoundError(
      'Round for game ${command.gameKey} not found for comp ${command.compKey}',
    );
  }
  if (_findRoundByNumber(comp, roundNumber) == null) {
    throw NotFoundError(
      'Round $roundNumber not found for comp ${command.compKey}',
    );
  }
  return roundNumber;
}

DAURound? _findRoundByNumber(DAUComp comp, int roundNumber) => comp.daurounds
    .where((round) => round.dAUroundNumber == roundNumber)
    .firstOrNull;
