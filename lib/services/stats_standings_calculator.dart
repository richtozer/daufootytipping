import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/scoring_leaderboard.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/scoring_roundwinners.dart';
import 'package:daufootytipping/models/tipper.dart';

/// Builds the competition leaderboard for the viewer's cohort up to
/// [maxRoundNumber]. Returns an empty list if no round has any scoring yet.
List<LeaderboardEntry> calculateCompLeaderboard({
  required Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  required int maxRoundNumber,
  required bool Function(Tipper) isInViewersCohort,
}) {
  final latestScoredRound = _latestScoredRoundNumber(
    allTipperRoundStats,
    maxRoundNumber,
  );
  // A tip writes an all-zero round row; wait for a scored game (live too).
  if (latestScoredRound == 0) {
    return <LeaderboardEntry>[];
  }

  final previousRankRound = latestScoredRound - 1;
  final previousRoundRanks = previousRankRound > 0
      ? _calculateCumulativeRankUpToRound(
          allTipperRoundStats,
          previousRankRound,
          isInViewersCohort,
        )
      : const <Tipper, int>{};

  final leaderboardMap = _accumulateLeaderboardEntries(
    allTipperRoundStats: allTipperRoundStats,
    maxRoundNumber: maxRoundNumber,
    isInViewersCohort: isInViewersCohort,
    previousRoundRanks: previousRoundRanks,
  );

  return _rankedLeaderboard(leaderboardMap.values);
}

int _latestScoredRoundNumber(
  Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  int maxRoundNumber,
) {
  var latestRoundNumber = 0;
  for (final roundEntry in allTipperRoundStats.entries) {
    final roundNumber = roundEntry.key + 1;
    if (roundNumber > maxRoundNumber) {
      continue;
    }

    final hasScoring = roundEntry.value.values.any(
      (stats) =>
          stats.aflMaxPoints > 0 ||
          stats.nrlMaxPoints > 0 ||
          stats.aflPoints != 0 ||
          stats.nrlPoints != 0,
    );
    if (hasScoring && roundNumber > latestRoundNumber) {
      latestRoundNumber = roundNumber;
    }
  }
  return latestRoundNumber;
}

Map<Tipper, int> _calculateCumulativeRankUpToRound(
  Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  int upToRoundNumber,
  bool Function(Tipper) isInViewersCohort,
) {
  final cumulativePoints = <Tipper, int>{};
  for (final roundEntry in allTipperRoundStats.entries) {
    if (roundEntry.key + 1 > upToRoundNumber) {
      continue;
    }
    for (final tipperEntry in roundEntry.value.entries) {
      final tipper = tipperEntry.key;
      if (!isInViewersCohort(tipper)) {
        continue;
      }
      final roundPoints = tipperEntry.value;
      cumulativePoints[tipper] =
          (cumulativePoints[tipper] ?? 0) +
          roundPoints.aflPoints +
          roundPoints.nrlPoints;
    }
  }

  final pointEntries = cumulativePoints.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final ranks = _competitionRanks([
    for (final entry in pointEntries) entry.value,
  ]);
  return {
    for (var i = 0; i < pointEntries.length; i++) pointEntries[i].key: ranks[i],
  };
}

Map<Tipper, LeaderboardEntry> _accumulateLeaderboardEntries({
  required Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  required int maxRoundNumber,
  required bool Function(Tipper) isInViewersCohort,
  required Map<Tipper, int> previousRoundRanks,
}) {
  final leaderboardMap = <Tipper, LeaderboardEntry>{};
  for (final roundEntry in allTipperRoundStats.entries) {
    // Skip rounds past maxRoundNumber (e.g. finals rounds).
    if (roundEntry.key + 1 > maxRoundNumber) {
      continue;
    }
    for (final tipperEntry in roundEntry.value.entries) {
      final tipper = tipperEntry.key;
      if (!isInViewersCohort(tipper)) {
        continue;
      }
      _addRoundStatsToEntry(
        leaderboardMap: leaderboardMap,
        tipper: tipper,
        roundPoints: tipperEntry.value,
        previousRank: previousRoundRanks[tipper],
      );
    }
  }
  return leaderboardMap;
}

void _addRoundStatsToEntry({
  required Map<Tipper, LeaderboardEntry> leaderboardMap,
  required Tipper tipper,
  required RoundStats roundPoints,
  required int? previousRank,
}) {
  final entry = leaderboardMap.putIfAbsent(
    tipper,
    () => LeaderboardEntry(
      rank: 0,
      tipper: tipper,
      total: 0,
      nRL: 0,
      aFL: 0,
      numRoundsWon: 0,
      aflMargins: 0,
      aflUPS: 0,
      nrlMargins: 0,
      nrlUPS: 0,
      previousRank: previousRank,
    ),
  );
  entry.total += roundPoints.aflPoints + roundPoints.nrlPoints;
  entry.nRL += roundPoints.nrlPoints;
  entry.aFL += roundPoints.aflPoints;
  entry.aflMargins += roundPoints.aflMarginTips;
  entry.aflUPS += roundPoints.aflMarginUPS;
  entry.nrlMargins += roundPoints.nrlMarginTips;
  entry.nrlUPS += roundPoints.nrlMarginUPS;
}

List<LeaderboardEntry> _rankedLeaderboard(Iterable<LeaderboardEntry> entries) {
  final leaderboard = entries.toList()
    ..sort((a, b) => b.total.compareTo(a.total));
  final ranks = _competitionRanks([
    for (final entry in leaderboard) entry.total,
  ]);
  for (var i = 0; i < leaderboard.length; i++) {
    final entry = leaderboard[i]..rank = ranks[i];
    if (entry.previousRank case final previousRank?) {
      entry.rankChange = previousRank - ranks[i];
    }
  }
  return leaderboard..sort(
    (a, b) => a.rank != b.rank
        ? a.rank.compareTo(b.rank)
        : a.tipper.name.toLowerCase().compareTo(b.tipper.name.toLowerCase()),
  );
}

/// Identifies the winner(s) of each scored round up to [maxRoundNumber] within
/// the viewer's cohort.
Map<int, List<RoundWinnerEntry>> calculateRoundWinners({
  required Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  required int maxRoundNumber,
  required bool Function(Tipper) isInViewersCohort,
}) {
  final roundWinners = <int, List<RoundWinnerEntry>>{};
  final maxRoundPoints = _maxPointsByRound(
    allTipperRoundStats,
    isInViewersCohort,
  );

  for (final roundEntry in allTipperRoundStats.entries) {
    final roundIndex = roundEntry.key;
    if (roundIndex + 1 > maxRoundNumber) {
      continue;
    }
    final winners = _collectWinnersForRound(
      tipperStats: roundEntry.value,
      winningPoints: maxRoundPoints[roundIndex],
      isInViewersCohort: isInViewersCohort,
    );
    if (winners.isNotEmpty) {
      roundWinners[roundIndex] = winners;
    }
  }

  return roundWinners;
}

Map<int, int> _maxPointsByRound(
  Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  bool Function(Tipper) isInViewersCohort,
) {
  final maxRoundPoints = <int, int>{};
  for (final roundEntry in allTipperRoundStats.entries) {
    for (final tipperEntry in roundEntry.value.entries) {
      if (!isInViewersCohort(tipperEntry.key)) {
        continue;
      }
      final totalPoints =
          tipperEntry.value.aflPoints + tipperEntry.value.nrlPoints;
      final previousMax = maxRoundPoints[roundEntry.key];
      if (previousMax == null || totalPoints > previousMax) {
        maxRoundPoints[roundEntry.key] = totalPoints;
      }
    }
  }
  return maxRoundPoints;
}

List<RoundWinnerEntry> _collectWinnersForRound({
  required Map<Tipper, RoundStats> tipperStats,
  required int? winningPoints,
  required bool Function(Tipper) isInViewersCohort,
}) {
  final winners = <RoundWinnerEntry>[];
  for (final tipperEntry in tipperStats.entries) {
    final tipper = tipperEntry.key;
    if (!isInViewersCohort(tipper)) {
      continue;
    }
    final roundPoints = tipperEntry.value;
    final totalPoints = roundPoints.aflPoints + roundPoints.nrlPoints;
    if (totalPoints == winningPoints &&
        roundPoints.nrlMaxPoints + roundPoints.aflMaxPoints > 0) {
      winners.add(
        RoundWinnerEntry(
          roundNumber: roundPoints.roundNumber,
          tipper: tipper,
          total: totalPoints,
          nRL: roundPoints.nrlPoints,
          aFL: roundPoints.aflPoints,
          aflMargins: roundPoints.aflMarginTips,
          aflUPS: roundPoints.aflMarginUPS,
          nrlMargins: roundPoints.nrlMarginTips,
          nrlUPS: roundPoints.nrlMarginUPS,
        ),
      );
    }
  }
  return winners;
}

/// Updates `numRoundsWon` on each entry in [leaderboard] from [roundWinners].
void applyRoundWinsToLeaderboard(
  List<LeaderboardEntry> leaderboard,
  Map<int, List<RoundWinnerEntry>> roundWinners,
) {
  if (leaderboard.isEmpty) {
    return;
  }
  final byTipper = <Tipper, LeaderboardEntry>{
    for (final entry in leaderboard) entry.tipper: entry..numRoundsWon = 0,
  };
  for (final winners in roundWinners.values) {
    for (final winner in winners) {
      byTipper[winner.tipper]?.numRoundsWon++;
    }
  }
}

/// Ranks tippers in each scored round up to [maxRoundNumber] and computes each
/// tipper's rank change from the previous round.
void rankTippersPerRound({
  required Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  required int maxRoundNumber,
  required bool Function(Tipper) isInViewersCohort,
}) {
  if (allTipperRoundStats.isEmpty) {
    return;
  }

  final sortedRoundIndices = allTipperRoundStats.keys.toList()..sort();
  for (final roundIndex in sortedRoundIndices) {
    if (roundIndex + 1 > maxRoundNumber) {
      continue;
    }
    _rankSingleRound(
      allTipperRoundStats: allTipperRoundStats,
      roundIndex: roundIndex,
      isInViewersCohort: isInViewersCohort,
    );
  }
}

void _rankSingleRound({
  required Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  required int roundIndex,
  required bool Function(Tipper) isInViewersCohort,
}) {
  final tipperStats = allTipperRoundStats[roundIndex] ?? const {};
  final roundPoints = <({Tipper tipper, RoundStats stats, int points})>[
    for (final entry in tipperStats.entries)
      if (isInViewersCohort(entry.key))
        (
          tipper: entry.key,
          stats: entry.value,
          points: entry.value.aflPoints + entry.value.nrlPoints,
        ),
  ]..sort((a, b) => b.points.compareTo(a.points));

  final ranks = _competitionRanks([
    for (final entry in roundPoints) entry.points,
  ]);
  for (var i = 0; i < roundPoints.length; i++) {
    final (:tipper, :stats, points: _) = roundPoints[i];
    final rank = ranks[i];
    stats.rank = rank;

    // A tipper with no stats for the previous round has no rank change.
    if (allTipperRoundStats[roundIndex - 1]?[tipper]
        case final previousStats?) {
      stats.rankChange = previousStats.rank - rank;
    }
  }
}

/// Returns a copy of [roundWinners] sorted by [sortColumnIndex] and
/// [ascending].
Map<int, List<RoundWinnerEntry>> sortRoundWinners(
  Map<int, List<RoundWinnerEntry>> roundWinners, {
  required int sortColumnIndex,
  required bool ascending,
}) {
  final sortedEntries = roundWinners.entries.toList()
    ..sort(
      (a, b) => _compareRoundWinnerEntries(
        a,
        b,
        sortColumnIndex: sortColumnIndex,
        ascending: ascending,
      ),
    );
  return Map<int, List<RoundWinnerEntry>>.fromEntries(sortedEntries);
}

int _compareRoundWinnerEntries(
  MapEntry<int, List<RoundWinnerEntry>> a,
  MapEntry<int, List<RoundWinnerEntry>> b, {
  required int sortColumnIndex,
  required bool ascending,
}) {
  final direction = ascending ? 1 : -1;
  final comparison = switch (sortColumnIndex) {
    1 => a.value[0].tipper.name.toLowerCase().compareTo(
      b.value[0].tipper.name.toLowerCase(),
    ),
    2 => a.value[0].total.compareTo(b.value[0].total),
    3 => a.value[0].nRL.compareTo(b.value[0].nRL),
    4 => a.value[0].aFL.compareTo(b.value[0].aFL),
    5 => (a.value[0].aflMargins + a.value[0].nrlMargins).compareTo(
      b.value[0].aflMargins + b.value[0].nrlMargins,
    ),
    6 => (a.value[0].aflUPS + a.value[0].nrlUPS).compareTo(
      b.value[0].aflUPS + b.value[0].nrlUPS,
    ),
    _ => a.key.compareTo(b.key),
  };
  return direction * comparison;
}

/// Returns the round stats map for [roundNumber] filtered to the viewer's
/// cohort.
Map<Tipper, RoundStats> getRoundLeaderBoard({
  required Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  required int roundNumber,
  required bool Function(Tipper) isInViewersCohort,
}) {
  assert(roundNumber != -1);
  // A round nobody has tipped yet has no stats, even when a later one does.
  final roundStats = allTipperRoundStats[roundNumber - 1] ?? const {};
  return {
    for (final tipperEntry in roundStats.entries)
      if (isInViewersCohort(tipperEntry.key))
        tipperEntry.key: tipperEntry.value,
  };
}

/// Returns [tipper]'s round stats across all comp rounds up to
/// [maxRoundNumber].
List<RoundStats> getTipperRoundPointsForComp({
  required Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  required Tipper tipper,
  required int maxRoundNumber,
}) {
  final tipperRoundPoints = <RoundStats>[];
  for (final round in allTipperRoundStats.entries) {
    if (round.key + 1 > maxRoundNumber) {
      continue;
    }
    if (round.value[tipper] case final roundStats?) {
      tipperRoundPoints.add(roundStats);
    }
  }
  return tipperRoundPoints;
}

/// Returns [selectedTipper]'s stats for [dauRound], or a zeroed fallback if
/// none exist yet.
RoundStats getScoringRoundStats({
  required Map<int, Map<Tipper, RoundStats>> allTipperRoundStats,
  required DAURound dauRound,
  required Tipper selectedTipper,
}) {
  if (allTipperRoundStats.isEmpty) {
    return _emptyRoundStats(0);
  }
  return allTipperRoundStats[dauRound.dAUroundNumber - 1]?[selectedTipper] ??
      _emptyRoundStats(dauRound.dAUroundNumber);
}

RoundStats _emptyRoundStats(int roundNumber) {
  return RoundStats(
    roundNumber: roundNumber,
    aflPoints: 0,
    nrlPoints: 0,
    aflMaxPoints: 0,
    nrlMaxPoints: 0,
    aflMarginTips: 0,
    nrlMarginTips: 0,
    aflMarginUPS: 0,
    nrlMarginUPS: 0,
    aflTipsOutstanding: 0,
    nrlTipsOutstanding: 0,
    rank: 0,
    rankChange: 0,
  );
}

/// Competition ranks for [totalsHighestFirst]: equal totals share a rank, and
/// the next lower total takes the rank after all of them, as in 1, 1, 3.
List<int> _competitionRanks(List<int> totalsHighestFirst) {
  final ranks = <int>[];
  for (var i = 0; i < totalsHighestFirst.length; i++) {
    final tiesThePrevious =
        i > 0 && totalsHighestFirst[i] == totalsHighestFirst[i - 1];
    ranks.add(tiesThePrevious ? ranks[i - 1] : i + 1);
  }
  return ranks;
}
