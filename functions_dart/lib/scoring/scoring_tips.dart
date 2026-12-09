/// Loading tippers' tips for scoring, with the default tip each is given for a
/// game they did not tip.
library;

import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';

/// Every tipper's raw tips in [compKey], by tipper key.
Future<Map<String, dynamic>> loadTipsByTipperRaw(
  RestDatabase db,
  String compKey,
) async {
  final value = (await db.ref('${paths.tipsPathRoot}/$compKey').once()).value;
  return value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
}

/// [tipper]'s tips for [gamesByKey], with a default tip for each started game
/// they did not tip.
Future<Map<String, Tip>> loadTipsForTipper({
  required RestDatabase db,
  required String compKey,
  required Tipper tipper,
  required Map<String, Game> gamesByKey,
  required DateTime now,
}) async {
  final value =
      (await db.ref('${paths.tipsPathRoot}/$compKey/${tipper.dbkey}').once())
          .value;
  return _withDefaultTips(
    games: gamesByKey.values,
    tipsByGameKey: _parseTips(value, tipper, gamesByKey),
    tipper: tipper,
    now: now,
  );
}

/// Each tipper's tips for [gamesByKey], by tipper key, with a default tip for
/// each game they did not tip.
///
/// The games defaulted are those [defaultTipGamePredicate] accepts (all of
/// them without one), and of those only the started ones unless
/// [requireStartedGameForDefaultTips] is false.
Map<String, Map<String, Tip>> buildTipsForRound({
  required List<Tipper> allTippers,
  required Map<String, Game> gamesByKey,
  required Map<String, dynamic> tipsByTipperRaw,
  required DateTime now,
  bool Function(Game game)? defaultTipGamePredicate,
  bool requireStartedGameForDefaultTips = true,
}) {
  final defaultableGames = defaultTipGamePredicate == null
      ? gamesByKey.values
      : gamesByKey.values.where(defaultTipGamePredicate);
  final tipsByTipper = <String, Map<String, Tip>>{};
  for (final tipper in allTippers) {
    final tipperDbKey = tipper.dbkey;
    if (tipperDbKey == null) {
      continue;
    }
    tipsByTipper[tipperDbKey] = _withDefaultTips(
      games: defaultableGames,
      tipsByGameKey: _parseTips(
        tipsByTipperRaw[tipperDbKey],
        tipper,
        gamesByKey,
      ),
      tipper: tipper,
      now: now,
      requireStartedGame: requireStartedGameForDefaultTips,
    );
  }
  return tipsByTipper;
}

/// The tippers who have submitted at least one tip.
List<Tipper> tippersWithSubmittedTips({
  required List<Tipper> allTippers,
  required Map<String, dynamic> tipsByTipperRaw,
}) => allTippers.where((tipper) {
  final tipperTipsRaw = tipsByTipperRaw[tipper.dbkey];
  return tipper.dbkey != null &&
      tipperTipsRaw is Map &&
      tipperTipsRaw.isNotEmpty;
}).toList();

/// Whether [game] has an official or crowd-sourced result.
bool hasKnownGameResult(Game game) {
  final scoring = game.scoring;
  if (scoring == null) {
    return false;
  }
  return scoring.getGameResultCalculated(game.league) != GameResult.z;
}

/// [tipper]'s tips in [rawTips] for the games in [gamesByKey], by game key.
Map<String, Tip> _parseTips(
  Object? rawTips,
  Tipper tipper,
  Map<String, Game> gamesByKey,
) {
  if (rawTips is! Map) {
    return <String, Tip>{};
  }
  final tipsByGameKey = <String, Tip>{};
  for (final entry in Map<String, dynamic>.from(rawTips).entries) {
    final game = gamesByKey[entry.key];
    final tipRaw = entry.value;
    if (game == null || tipRaw is! Map) {
      continue;
    }
    tipsByGameKey[entry.key] = Tip.fromJson(
      Map<String, dynamic>.from(tipRaw),
      entry.key,
      tipper,
      game,
    );
  }
  return tipsByGameKey;
}

Map<String, Tip> _withDefaultTips({
  required Iterable<Game> games,
  required Map<String, Tip> tipsByGameKey,
  required Tipper tipper,
  required DateTime now,
  bool requireStartedGame = true,
}) {
  final augmentedTips = <String, Tip>{...tipsByGameKey};
  for (final game in games) {
    if (augmentedTips.containsKey(game.dbkey)) {
      continue;
    }
    if (!requireStartedGame || _hasStarted(game, now)) {
      augmentedTips[game.dbkey] = Tip(
        game: game,
        tipper: tipper,
        tip: GameResult.d,
        submittedTimeUTC: DateTime.fromMicrosecondsSinceEpoch(0, isUtc: true),
      );
    }
  }
  return augmentedTips;
}

bool _hasStarted(Game game, DateTime now) {
  final gameState = game.getGameState(now);
  return gameState == GameState.startedResultKnown ||
      gameState == GameState.startedResultNotKnown;
}
