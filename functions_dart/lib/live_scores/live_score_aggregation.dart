import 'dart:io';

import 'package:dart_functions/live_scores/live_score_aggregate.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';

/// What a run came to.
enum AggregationOutcome {
  /// `history` has nothing usable in it.
  nothingToDo,

  /// The game has an official score, which overrides all of this. Nothing is
  /// touched.
  skippedOfficial,

  /// `current` was written.
  written,

  /// `current` was left alone: it already shows this game, or a computation that
  /// saw at least as much history got there first.
  unchanged,

  /// `current` was written, an official score arrived while it was being
  /// written, and `current` was removed again.
  clearedForOfficial,
}

/// Derives a game's `current` snapshot from its `history`.
///
/// - An official score (both teams) overrides the crowd-sourced one, and the
///   fixture import clears the game's whole live node when it writes one, so a
///   game that has one is left alone. If one arrives *while* this is writing, the
///   snapshot is removed again, so an in-flight run cannot leave a stale one
///   behind.
/// - The write is a compare-and-set that is **skipped** when `current` already
///   shows this game (so an unchanged snapshot is never rewritten, which would
///   only trigger another rescore), or when it records that it was computed
///   from at least as much history (`basedOnCount`), so a slow, older
///   computation cannot undo a newer one.
///
/// Every run recomputes from the whole of `history`, so duplicated, shuffled or
/// concurrent runs agree.
Future<AggregationOutcome> runLiveScoreAggregation({
  required RestDatabase database,
  required String compKey,
  required String gameKey,
  void Function(String line)? log,
  Future<void> Function()? beforeWrite,
}) async {
  final write = log ?? (String line) => stdout.writeln(line);
  if (!isValidRtdbKey(compKey) || !isValidRtdbKey(gameKey)) {
    throw ArgumentError('not a competition and game key: $compKey, $gameKey');
  }
  final live = database.ref(
    '${paths.statsPathRoot}/$compKey/${paths.liveScoresBackendRoot}/$gameKey',
  );

  if (await _hasOfficialScore(database, compKey, gameKey)) {
    write('[liveScores] skipped comp=$compKey game=$gameKey: official score');
    return AggregationOutcome.skippedOfficial;
  }

  final node = (await live.once()).value;
  final history = node is Map ? node['history'] : null;
  final aggregate = computeLiveScoreAggregate(history);
  final snapshot = aggregate.snapshot;
  if (snapshot == null) {
    write(
      '[liveScores] nothing to do comp=$compKey game=$gameKey '
      'ignored=${aggregate.ignored}',
    );
    return AggregationOutcome.nothingToDo;
  }

  await beforeWrite?.call();
  final result = await live.child('current').atomicUpdate((existing) {
    if (liveScoreDifferences(existing, snapshot).isEmpty) {
      return keepCurrentValue;
    }
    final seen = existing is Map ? existing['basedOnCount'] : null;
    if (seen is num && seen >= aggregate.basedOnCount) {
      return keepCurrentValue;
    }
    return snapshot;
  });
  if (!result.applied) {
    write('[liveScores] unchanged comp=$compKey game=$gameKey');
    return AggregationOutcome.unchanged;
  }

  // An official score may have arrived while this was writing. The import clears
  // the live node in the same update that writes it, so a write that lands after
  // would leave a snapshot behind for a finished game.
  if (await _hasOfficialScore(database, compKey, gameKey)) {
    await live.child('current').remove();
    write('[liveScores] cleared comp=$compKey game=$gameKey: official arrived');
    return AggregationOutcome.clearedForOfficial;
  }
  write(
    '[liveScores] wrote comp=$compKey game=$gameKey '
    'basedOn=${aggregate.basedOnCount}',
  );
  return AggregationOutcome.written;
}

/// Whether the game has both official scores, as the scoring worker decides.
Future<bool> _hasOfficialScore(
  RestDatabase database,
  String compKey,
  String gameKey,
) async {
  final game =
      (await database.ref('${paths.gamesPathRoot}/$compKey/$gameKey').once())
          .value;
  return game is Map &&
      game['HomeTeamScore'] is num &&
      game['AwayTeamScore'] is num;
}
