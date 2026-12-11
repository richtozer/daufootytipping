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

  /// Links [allRounds] with games from [gamesViewModel] for [selectedComp].
  Future<DauCompRoundLinkResult> link({
    required List<DAURound> allRounds,
    required DAUComp selectedComp,
    required GamesViewModel gamesViewModel,
  }) async {
    for (final round in allRounds) {
      round.games = await gamesViewModel.getGamesForRound(round);
    }

    final allGames = await gamesViewModel.getGames();
    final unassignedGames = _roundsLinking.finalizeRoundsAndComputeUnassigned(
      rounds: allRounds,
      allGames: allGames,
      nrlCutoff: selectedComp.nrlRegularCompEndDateUTC,
      aflCutoff: selectedComp.aflRegularCompEndDateUTC,
    );
    final splitRoundGames = _roundsLinking.computeSplitRoundGames(
      rounds: allRounds,
      nrlCutoff: selectedComp.nrlRegularCompEndDateUTC,
      aflCutoff: selectedComp.aflRegularCompEndDateUTC,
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
