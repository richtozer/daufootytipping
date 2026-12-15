import 'package:dau_shared/services/outstanding_tips_calculator.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';

/// Caches the most recent round's games grouped and sorted by [League] and
/// hands out defensive copies so callers cannot mutate the cached lists.
class RoundGamesCache {
  DAURound? _cachedRound;
  List<Game>? _cachedSource;
  int? _cachedCount;
  Map<League, List<Game>>? _cachedGrouped;

  /// Invalidates the cached grouped games.
  void clear() {
    _cachedRound = null;
    _cachedSource = null;
    _cachedCount = null;
    _cachedGrouped = null;
  }

  Map<League, List<Game>> _copyGroupedGames(Map<League, List<Game>> grouped) {
    return {
      League.nrl: List<Game>.of(grouped[League.nrl] ?? const <Game>[]),
      League.afl: List<Game>.of(grouped[League.afl] ?? const <Game>[]),
    };
  }

  /// Splits [combinedRound]'s games into sorted NRL and AFL lists, reusing the
  /// cached result while the round, list identity, and game count are unchanged.
  Map<League, List<Game>> groupGamesIntoLeagues(DAURound combinedRound) {
    final List<Game> allGamesInRound = combinedRound.games;
    final cachedGroupedGames = _cachedGrouped;
    if (cachedGroupedGames != null &&
        identical(_cachedRound, combinedRound) &&
        identical(_cachedSource, allGamesInRound) &&
        _cachedCount == allGamesInRound.length) {
      return _copyGroupedGames(cachedGroupedGames);
    }

    final List<Game> nrlGames = [];
    final List<Game> aflGames = [];
    for (var game in allGamesInRound) {
      if (game.league == League.nrl) {
        nrlGames.add(game);
      } else {
        aflGames.add(game);
      }
    }

    nrlGames.sort();
    aflGames.sort();

    _cachedRound = combinedRound;
    _cachedSource = allGamesInRound;
    _cachedCount = allGamesInRound.length;
    final groupedGames = {
      League.nrl: List<Game>.unmodifiable(nrlGames),
      League.afl: List<Game>.unmodifiable(aflGames),
    };
    _cachedGrouped = groupedGames;

    return _copyGroupedGames(groupedGames);
  }
}

/// Returns the number of untipped upcoming games in the current active or
/// upcoming round of [comp] for [tipsViewModel].
int currentRoundOutstandingTipsCount({
  required DAUComp? comp,
  required TipsViewModel? tipsViewModel,
}) {
  if (comp == null || tipsViewModel == null || comp.daurounds.isEmpty) {
    return 0;
  }

  final roundNumber = comp.firstNotEndedRoundNumber();
  if (roundNumber < 1 || roundNumber > comp.daurounds.length) {
    return 0;
  }
  final currentRound = comp.daurounds[roundNumber - 1];
  if (currentRound.roundState != RoundState.started &&
      currentRound.roundState != RoundState.notStarted) {
    return 0;
  }

  final outstanding =
      tipsViewModel.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
        currentRound,
        League.nrl,
      ) +
      tipsViewModel.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
        currentRound,
        League.afl,
      );

  return outstanding > 0 ? outstanding : 0;
}

/// Returns the number of untipped upcoming games across all rounds inside the
/// app badge activation window at [now] (defaults to `DateTime.now().toUtc()`).
int appBadgeOutstandingTipsCount({
  required DAUComp? comp,
  required TipsViewModel? tipsViewModel,
  DateTime? now,
}) {
  if (comp == null || tipsViewModel == null) {
    return 0;
  }

  final badgeRounds = OutstandingTipsCalculator.appBadgeRoundsForTime(
    rounds: comp.daurounds,
    now: now ?? DateTime.now().toUtc(),
  );
  if (badgeRounds.isEmpty) {
    return 0;
  }

  var outstanding = 0;
  for (final badgeRound in badgeRounds) {
    outstanding +=
        tipsViewModel.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
          badgeRound,
          League.nrl,
        ) +
        tipsViewModel.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
          badgeRound,
          League.afl,
        );
  }
  return outstanding > 0 ? outstanding : 0;
}

/// Returns every time at which the tips cards, upcoming-tip counts or round
/// badges may change for [rounds]: each round's 48-hour badge activation
/// boundary, and every game's kickoff and [tippingDeadline].
List<DateTime> refreshTimesForRounds(
  List<DAURound>? rounds, {
  required DateTime Function(DateTime kickoff) tippingDeadline,
}) {
  if (rounds == null) {
    return const [];
  }
  return [
    for (final round in rounds) ...<DateTime>[
      round.getRoundStartDate().subtract(
        OutstandingTipsCalculator.appBadgeActivationLeadTime,
      ),
      for (final game in round.games) ...[
        game.startTimeUTC,
        tippingDeadline(game.startTimeUTC),
      ],
    ],
  ];
}
