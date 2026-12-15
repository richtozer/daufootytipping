import 'dart:developer';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/services/rounds_linking_service.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';

/// Outcome of linking a comp's rounds with its loaded games.
class DauCompRoundLinkResult {
  const DauCompRoundLinkResult({
    required this.unassignedGames,
    required this.splitRoundGames,
  });

  final List<Game> unassignedGames;
  final List<SplitRoundGame> splitRoundGames;
}

/// Assigns games from [GamesViewModel] to each [DAURound] and computes
/// unassigned and split-round games respecting league cutoffs.
class DauCompRoundLinker {
  const DauCompRoundLinker();

  static const RoundsLinkingService _roundsLinking = RoundsLinkingService();

  /// Synchronously assigns [allGames] to [allRounds] using [comp]'s cutoffs,
  /// then computes unassigned and split-round games for draft previews.
  DauCompRoundLinkResult linkGames({
    required List<DAURound> allRounds,
    required DAUComp comp,
    required List<Game> allGames,
    DateTime? now,
  }) {
    final roundGames = <int, List<Game>>{
      for (final round in allRounds) round.dAUroundNumber: <Game>[],
    };
    for (final game in allGames) {
      final matched = Game.roundForKickoff(
        kickoffUTC: game.startTimeUTC,
        league: game.league,
        rounds: allRounds,
        aflCutoffUTC: comp.aflRegularCompEndDateUTC,
        nrlCutoffUTC: comp.nrlRegularCompEndDateUTC,
      );
      if (matched != null) {
        roundGames[matched.dAUroundNumber]?.add(game);
      }
    }
    for (final round in allRounds) {
      round.games = roundGames[round.dAUroundNumber] ?? const [];
    }

    final unassignedGames = _roundsLinking.finalizeRoundsAndComputeUnassigned(
      rounds: allRounds,
      allGames: allGames,
      nrlCutoff: comp.nrlRegularCompEndDateUTC,
      aflCutoff: comp.aflRegularCompEndDateUTC,
      now: now,
    );
    final splitRoundGames = _roundsLinking.computeSplitRoundGames(
      rounds: allRounds,
      nrlCutoff: comp.nrlRegularCompEndDateUTC,
      aflCutoff: comp.aflRegularCompEndDateUTC,
      now: now,
    );
    return DauCompRoundLinkResult(
      unassignedGames: unassignedGames,
      splitRoundGames: splitRoundGames,
    );
  }

  /// Links [allRounds] with games from [gamesViewModel] for [selectedComp].
  ///
  /// Both are read afresh after each wait: a comp change while linking
  /// replaces them.
  Future<DauCompRoundLinkResult> link({
    required List<DAURound> allRounds,
    required DAUComp Function() selectedComp,
    required GamesViewModel Function() gamesViewModel,
  }) async {
    for (final round in allRounds) {
      round.games = await gamesViewModel().getGamesForRound(round);
    }

    final allGames = await gamesViewModel().getGames();
    final comp = selectedComp();
    final unassignedGames = _roundsLinking.finalizeRoundsAndComputeUnassigned(
      rounds: allRounds,
      allGames: allGames,
      nrlCutoff: comp.nrlRegularCompEndDateUTC,
      aflCutoff: comp.aflRegularCompEndDateUTC,
    );
    final splitRoundGames = _roundsLinking.computeSplitRoundGames(
      rounds: allRounds,
      nrlCutoff: comp.nrlRegularCompEndDateUTC,
      aflCutoff: comp.aflRegularCompEndDateUTC,
    );
    log(
      'Unassigned games count: ${unassignedGames.length}, split round games count: ${splitRoundGames.length}',
    );
    return DauCompRoundLinkResult(
      unassignedGames: unassignedGames,
      splitRoundGames: splitRoundGames,
    );
  }
}
