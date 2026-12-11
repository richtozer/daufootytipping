import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/league_ladder.dart';
import 'package:daufootytipping/services/ladder_calculation_service.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:flutter/foundation.dart';

/// Availability state of a cached [LeagueLadder] for a [League].
enum LeagueLadderAvailability { unknown, ready, insufficientData, unavailable }

/// Caches calculated [LeagueLadder] instances per [League], deduplicates
/// concurrent calculations, and guards against stale writes when the selected
/// comp changes mid-calculation.
class LeagueLadderCache {
  final Map<League, LeagueLadder> _cachedLadders = {};
  final Map<League, Future<LeagueLadder?>> _inFlightLadderCalculations = {};
  final Map<League, LeagueLadderAvailability> _cachedLadderAvailability = {};

  /// Monotonically increasing counter bumped whenever game updates invalidate
  /// cached ladders so listeners can rebuild.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Clears cached ladders, in-flight lookups, and availability for [league],
  /// or for all leagues when [league] is null.
  void clear({League? league}) {
    if (league != null) {
      _cachedLadders.remove(league);
      // Whoever started a calculation awaits it; this only forgets it.
      unawaited(_inFlightLadderCalculations.remove(league));
      _cachedLadderAvailability.remove(league);
      log('LeagueLadderCache: Cleared ladder cache for ${league.name}');
    } else {
      _cachedLadders.clear();
      _inFlightLadderCalculations.clear();
      _cachedLadderAvailability.clear();
      log('LeagueLadderCache: Cleared all ladder caches');
    }
  }

  /// Returns the cached availability state for [league].
  LeagueLadderAvailability availability(League league) {
    return _cachedLadderAvailability[league] ??
        LeagueLadderAvailability.unknown;
  }

  /// Increments [revision] to notify ladder observers of an invalidation.
  void bumpRevision() {
    revision.value++;
  }

  /// Returns a cached [LeagueLadder] for [league], awaits an in-flight
  /// calculation if one is already running, or calculates and caches a new one.
  Future<LeagueLadder?> getOrCalculate({
    required League league,
    required DAUComp? selectedComp,
    required GamesViewModel? gamesViewModel,
    required bool Function(DAUComp comp, GamesViewModel gamesVm) isStillShowing,
    bool forceRecalculate = false,
  }) async {
    if (forceRecalculate) {
      clear(league: league);
    }

    if (_cachedLadders[league] case final cachedLadder?) {
      return cachedLadder;
    }

    if (_cachedLadderAvailability[league] ==
        LeagueLadderAvailability.insufficientData) {
      return null;
    }

    final inFlightCalculation = _inFlightLadderCalculations[league];
    if (inFlightCalculation != null) {
      return inFlightCalculation;
    }

    if (selectedComp == null) {
      _cachedLadderAvailability[league] = LeagueLadderAvailability.unavailable;
      log(
        'LeagueLadderCache: Cannot calculate ladder, selectedDAUComp is null.',
      );
      return null;
    }

    if (gamesViewModel == null) {
      _cachedLadderAvailability[league] = LeagueLadderAvailability.unavailable;
      log(
        'LeagueLadderCache: Cannot calculate ladder, gamesViewModel is null for DAUComp ${selectedComp.name}.',
      );
      return null;
    }

    final calculationFuture = _calculateAndCache(
      league: league,
      selectedComp: selectedComp,
      currentGamesViewModel: gamesViewModel,
      isStillShowing: isStillShowing,
    );
    _inFlightLadderCalculations[league] = calculationFuture;

    try {
      return await calculationFuture;
    } finally {
      if (identical(_inFlightLadderCalculations[league], calculationFuture)) {
        // This call awaited the calculation above; this only forgets it.
        unawaited(_inFlightLadderCalculations.remove(league));
      }
    }
  }

  Future<LeagueLadder?> _calculateAndCache({
    required League league,
    required DAUComp selectedComp,
    required GamesViewModel currentGamesViewModel,
    required bool Function(DAUComp comp, GamesViewModel gamesVm) isStillShowing,
  }) async {
    try {
      final calculatedLadder = LadderCalculationService().calculateLadder(
        allGames: await currentGamesViewModel.getGames(),
        leagueTeams:
            currentGamesViewModel.teamsViewModel.groupedTeams[league.name
                .toLowerCase()] ??
            [],
        league: league,
        cutoffDate: switch (league) {
          League.nrl => selectedComp.nrlRegularCompEndDateUTC,
          League.afl => selectedComp.aflRegularCompEndDateUTC,
        },
      );

      if (!isStillShowing(selectedComp, currentGamesViewModel)) {
        log(
          'LeagueLadderCache: Calculated the ${league.name} ladder but skipped caching it because the selected comp changed.',
        );
      } else if (calculatedLadder != null) {
        _cachedLadders[league] = calculatedLadder;
        _cachedLadderAvailability[league] = LeagueLadderAvailability.ready;
        log(
          'LeagueLadderCache: Calculated and cached ladder for ${league.name}. Teams count: ${calculatedLadder.teams.length}',
        );
      } else {
        _cachedLadderAvailability[league] =
            LeagueLadderAvailability.insufficientData;
        log(
          'LeagueLadderCache: Insufficient completed rounds to calculate ladder for ${league.name}.',
        );
      }
      return calculatedLadder;
    } catch (e) {
      log('LeagueLadderCache: Error calculating ladder for ${league.name}: $e');
      return null;
    }
  }

  /// Releases the [revision] notifier.
  void dispose() {
    revision.dispose();
  }
}
