/// App badge count HTTP endpoint and outstanding-tip count calculation.
library;

import 'dart:convert';

import 'package:dart_functions/comp_records.dart';
import 'package:dart_functions/errors.dart';
import 'package:dart_functions/http/secret_command.dart';
import 'package:dart_functions/identity/backend_tippers.dart';
import 'package:dart_functions/identity/callables.dart';
import 'package:dart_functions/runtime_config.dart';
import 'package:dart_functions/scoring/scoring_games.dart';
import 'package:dart_functions/scoring/scoring_tips.dart';
import 'package:dau_shared/dau_shared.dart';
import 'package:firebase_functions/firebase_functions.dart'
    show Request, Response;

/// The app badge counts, asked for by the TypeScript notification functions.
const SecretCommandEndpoint appBadgeCountRequests = SecretCommandEndpoint(
  logName: 'appBadgeCount',
  secretHeader: 'x-app-badge-secret',
  secretLabel: 'App badge command',
  requestLabel: 'app badge count',
);

/// Handles an authenticated POST request for tippers' outstanding badge counts.
Future<Response> handleAppBadgeCountRequest(
  Request request,
  DatabaseOpener openDatabase, {
  Map<String, String>? environment,
  DateTime? now,
}) => appBadgeCountRequests.serve(
  request,
  expectedSecret: resolveAppBadgeCommandSecret(environment: environment),
  run: () async {
    final payload = await readJsonObjectBody(request);
    final compKey = payload['compKey'];
    if (compKey is! String || compKey.trim().isEmpty) {
      throw InvalidArgumentError('compKey is required');
    }
    final requestedTipperIds = _parseRequestedAppBadgeTipperIds(
      payload['tipperIds'],
    );

    final effectiveNow = (now ?? DateTime.now()).toUtc();
    final db = await openDatabase();
    final comp = await loadComp(db, compKey);
    final results = calculateOutstandingTipCounts(
      comp: comp,
      games: await loadScoringGames(db, comp),
      allTippers: await loadBackendTippers(db),
      tipsByTipperRaw: await loadTipsByTipperRaw(db, compKey),
      now: effectiveNow,
      requestedTipperIds: requestedTipperIds,
    );
    return Response.ok(
      jsonEncode(<String, Object?>{
        'compKey': compKey,
        'calculatedAt': effectiveNow.toIso8601String(),
        'counts': results,
      }),
      headers: jsonHeaders,
    );
  },
);

Set<String>? _parseRequestedAppBadgeTipperIds(Object? rawTipperIds) {
  if (rawTipperIds == null) {
    return null;
  }
  if (rawTipperIds is! List) {
    throw InvalidArgumentError('tipperIds must be an array');
  }
  final result = <String>{};
  for (final rawTipperId in rawTipperIds) {
    if (rawTipperId is! String || rawTipperId.trim().isEmpty) {
      throw InvalidArgumentError('tipperIds must contain non-empty strings');
    }
    result.add(rawTipperId);
  }
  return result;
}

/// Calculates outstanding untipped game counts per tipper for active badge rounds.
Map<String, int> calculateOutstandingTipCounts({
  required DAUComp comp,
  required List<Game> games,
  required List<Tipper> allTippers,
  required Map<String, Object?> tipsByTipperRaw,
  required DateTime now,
  Set<String>? requestedTipperIds,
}) {
  final badgeRounds = _badgeRoundsForComp(comp: comp, games: games, now: now);
  final tippersById = <String, Tipper>{
    for (final tipper in allTippers) ?tipper.dbkey: tipper,
  };
  final result = <String, int>{};
  final targetTipperIds = requestedTipperIds ?? tippersById.keys.toSet();
  for (final tipperId in targetTipperIds) {
    final tipper = tippersById[tipperId];
    final eligible =
        tipper != null && !tipper.isAnonymous && tipper.paidForComp(comp);
    if (!eligible) {
      if (requestedTipperIds != null) {
        result[tipperId] = 0;
      }
      continue;
    }

    result[tipperId] = _countOutstandingTipsForTipper(
      badgeRounds: badgeRounds,
      rawTips: tipsByTipperRaw[tipperId],
      now: now,
    );
  }
  return result;
}

List<DAURound> _badgeRoundsForComp({
  required DAUComp comp,
  required List<Game> games,
  required DateTime now,
}) {
  for (final round in comp.daurounds) {
    round.games = games
        .where(
          (game) =>
              game.getDAURound(comp)?.dAUroundNumber == round.dAUroundNumber,
        )
        .toList();
  }
  const RoundsLinkingService().finalizeRoundsAndComputeUnassigned(
    rounds: comp.daurounds,
    allGames: games,
    nrlCutoff: comp.nrlRegularCompEndDateUTC,
    aflCutoff: comp.aflRegularCompEndDateUTC,
    now: now,
  );

  return OutstandingTipsCalculator.appBadgeRoundsForTime(
    rounds: comp.daurounds,
    now: now,
  );
}

int _countOutstandingTipsForTipper({
  required List<DAURound> badgeRounds,
  required Object? rawTips,
  required DateTime now,
}) {
  final submittedGameKeys = <String>{};
  if (rawTips is Map) {
    submittedGameKeys.addAll(rawTips.keys.map((key) => key.toString()));
  }
  var count = 0;
  for (final badgeRound in badgeRounds) {
    count += OutstandingTipsCalculator.countUpcomingUntippedGames(
      games: badgeRound.games,
      submittedGameKeys: submittedGameKeys,
      now: now,
    );
  }
  return count;
}
