import 'package:daufootytipping/models/scoring_leaderboard.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/scoring_roundwinners.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:flutter/foundation.dart' show immutable;

/// Immutable snapshot of competition standings for the viewer's cohort.
@immutable
class Standings {
  /// An empty standings snapshot shown before any round stats arrive.
  static const Standings empty = Standings._();

  const Standings._({
    List<LeaderboardEntry> compLeaderboard = const [],
    Map<int, List<RoundWinnerEntry>> roundWinners = const {},
    Map<int, Map<Tipper, RoundStats>> roundLeaderboards = const {},
    Map<int, Map<Tipper, RoundStats>> roundStatsByRound = const {},
    bool hasRoundStats = false,
  }) : _compLeaderboard = compLeaderboard,
       _roundWinners = roundWinners,
       _roundLeaderboards = roundLeaderboards,
       _roundStatsByRound = roundStatsByRound,
       _hasRoundStats = hasRoundStats;

  /// Creates an immutable snapshot of competition standings.
  factory Standings({
    List<LeaderboardEntry> compLeaderboard = const [],
    Map<int, List<RoundWinnerEntry>> roundWinners = const {},
    Map<int, Map<Tipper, RoundStats>> roundLeaderboards = const {},
    Map<int, Map<Tipper, RoundStats>>? roundStatsByRound,
  }) {
    final copiedLeaderboards = _copyRoundStatsMap(roundLeaderboards);
    final copiedRoundStats = roundStatsByRound == null
        ? copiedLeaderboards
        : _copyRoundStatsMap(roundStatsByRound);
    return Standings._(
      compLeaderboard: _copyLeaderboardList(compLeaderboard),
      roundWinners: _copyRoundWinnersMap(roundWinners),
      roundLeaderboards: copiedLeaderboards,
      roundStatsByRound: copiedRoundStats,
      hasRoundStats: copiedRoundStats.isNotEmpty,
    );
  }

  final List<LeaderboardEntry> _compLeaderboard;
  final Map<int, List<RoundWinnerEntry>> _roundWinners;

  /// Cohort-filtered ranked copies, keyed by 1-based round number.
  final Map<int, Map<Tipper, RoundStats>> _roundLeaderboards;

  /// All tippers' copies up to maxRound (cohort tippers ranked), keyed by
  /// 1-based round number in ascending round order.
  final Map<int, Map<Tipper, RoundStats>> _roundStatsByRound;

  final bool _hasRoundStats;

  /// Overall competition leaderboard for the viewer's cohort, including round
  /// win counts.
  List<LeaderboardEntry> get compLeaderboard =>
      _copyLeaderboardList(_compLeaderboard);

  /// Winners of each scored round within the viewer's cohort, keyed by
  /// zero-based round index.
  Map<int, List<RoundWinnerEntry>> get roundWinners =>
      _copyRoundWinnersMap(_roundWinners);

  /// Returns the round stats map for [roundNumber] filtered to the viewer's
  /// cohort.
  Map<Tipper, RoundStats> roundLeaderboard(int roundNumber) {
    assert(roundNumber != -1);
    final round = _roundLeaderboards[roundNumber];
    if (round == null) {
      return const {};
    }
    return Map.unmodifiable({
      for (final entry in round.entries)
        entry.key: _copyRoundStats(entry.value),
    });
  }

  /// Returns [tipper]'s round stats across all comp rounds included in this
  /// snapshot.
  List<RoundStats> tipperRoundPoints(Tipper tipper) {
    final matching = [
      for (final round in _roundStatsByRound.values) ?round[tipper],
    ];
    return List.unmodifiable([
      for (final stats in matching) _copyRoundStats(stats),
    ]);
  }

  /// Returns [tipper]'s stats for [roundNumber], or a zeroed fallback if none
  /// exist yet.
  RoundStats scoringRoundStats(int roundNumber, Tipper tipper) {
    if (!_hasRoundStats) {
      return _emptyRoundStats(0);
    }
    final stats = _roundStatsByRound[roundNumber]?[tipper];
    return stats == null
        ? _emptyRoundStats(roundNumber)
        : _copyRoundStats(stats);
  }
}

/// Computes an immutable [Standings] snapshot for the viewer's cohort up to
/// [maxRound] without mutating any [RoundStats] in [roundStats].
Standings computeStandings({
  required Map<int, Map<Tipper, RoundStats>> roundStats,
  required int maxRound,
  required bool Function(Tipper) isInViewersCohort,
}) {
  if (roundStats.isEmpty) {
    return .empty;
  }
  if (maxRound <= 0) {
    return const Standings._(hasRoundStats: true);
  }

  final winners = _calculateRoundWinners(
    allTipperRoundStats: roundStats,
    maxRoundNumber: maxRound,
    isInViewersCohort: isInViewersCohort,
  );
  final leaderboard = _calculateCompLeaderboard(
    allTipperRoundStats: roundStats,
    maxRoundNumber: maxRound,
    isInViewersCohort: isInViewersCohort,
  );
  _applyRoundWinsToLeaderboard(leaderboard, winners);

  final rankedRounds = _buildRankedRoundMaps(
    roundStats: roundStats,
    maxRound: maxRound,
    isInViewersCohort: isInViewersCohort,
  );

  return Standings._(
    compLeaderboard: List.unmodifiable(leaderboard),
    roundWinners: Map.unmodifiable({
      for (final entry in winners.entries)
        entry.key: List<RoundWinnerEntry>.unmodifiable(entry.value),
    }),
    roundLeaderboards: rankedRounds.roundLeaderboards,
    roundStatsByRound: rankedRounds.roundStatsByRound,
    hasRoundStats: true,
  );
}

({
  Map<int, Map<Tipper, RoundStats>> roundLeaderboards,
  Map<int, Map<Tipper, RoundStats>> roundStatsByRound,
})
_buildRankedRoundMaps({
  required Map<int, Map<Tipper, RoundStats>> roundStats,
  required int maxRound,
  required bool Function(Tipper) isInViewersCohort,
}) {
  final roundLeaderboards = <int, Map<Tipper, RoundStats>>{};
  final roundStatsByRound = <int, Map<Tipper, RoundStats>>{};
  final sortedRoundIndices = roundStats.keys.toList()..sort();

  for (final roundIndex in sortedRoundIndices) {
    final roundNumber = roundIndex + 1;
    if (roundNumber < 1 || roundNumber > maxRound) {
      continue;
    }
    final ranked = _rankSingleRound(
      rawTipperStats: roundStats[roundIndex] ?? const {},
      previousCohortRound: roundLeaderboards[roundNumber - 1] ?? const {},
      isInViewersCohort: isInViewersCohort,
    );
    roundLeaderboards[roundNumber] = Map.unmodifiable(ranked.cohortCopies);
    roundStatsByRound[roundNumber] = Map.unmodifiable(ranked.allCopies);
  }

  return (
    roundLeaderboards: Map.unmodifiable(roundLeaderboards),
    roundStatsByRound: Map.unmodifiable(roundStatsByRound),
  );
}

({Map<Tipper, RoundStats> cohortCopies, Map<Tipper, RoundStats> allCopies})
_rankSingleRound({
  required Map<Tipper, RoundStats> rawTipperStats,
  required Map<Tipper, RoundStats> previousCohortRound,
  required bool Function(Tipper) isInViewersCohort,
}) {
  final cohortEntries = <({Tipper tipper, RoundStats stats, int points})>[
    for (final entry in rawTipperStats.entries)
      if (isInViewersCohort(entry.key))
        (
          tipper: entry.key,
          stats: entry.value,
          points: entry.value.aflPoints + entry.value.nrlPoints,
        ),
  ]..sort((a, b) => b.points.compareTo(a.points));

  final ranks = _competitionRanks([
    for (final entry in cohortEntries) entry.points,
  ]);

  final cohortCopies = <Tipper, RoundStats>{};
  for (var i = 0; i < cohortEntries.length; i++) {
    final (:tipper, :stats, points: _) = cohortEntries[i];
    final rank = ranks[i];
    final previousStats = previousCohortRound[tipper];
    final rankChange = previousStats == null ? 0 : previousStats.rank - rank;
    cohortCopies[tipper] = _copyRoundStats(
      stats,
      rank: rank,
      rankChange: rankChange,
    );
  }

  final allCopies = <Tipper, RoundStats>{
    for (final entry in rawTipperStats.entries)
      entry.key:
          cohortCopies[entry.key] ??
          _copyRoundStats(entry.value, rank: 0, rankChange: 0),
  };

  return (cohortCopies: cohortCopies, allCopies: allCopies);
}

List<LeaderboardEntry> _calculateCompLeaderboard({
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
    return const [];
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

Map<int, List<RoundWinnerEntry>> _calculateRoundWinners({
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

void _applyRoundWinsToLeaderboard(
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

RoundStats _copyRoundStats(RoundStats source, {int? rank, int? rankChange}) {
  return RoundStats(
    roundNumber: source.roundNumber,
    aflPoints: source.aflPoints,
    aflMaxPoints: source.aflMaxPoints,
    aflMarginTips: source.aflMarginTips,
    aflMarginUPS: source.aflMarginUPS,
    nrlPoints: source.nrlPoints,
    nrlMaxPoints: source.nrlMaxPoints,
    nrlMarginTips: source.nrlMarginTips,
    nrlMarginUPS: source.nrlMarginUPS,
    rank: rank ?? source.rank,
    rankChange: rankChange ?? source.rankChange,
    nrlTipsOutstanding: source.nrlTipsOutstanding,
    aflTipsOutstanding: source.aflTipsOutstanding,
  );
}

List<LeaderboardEntry> _copyLeaderboardList(List<LeaderboardEntry> source) {
  return List.unmodifiable([
    for (final entry in source) _copyLeaderboardEntry(entry),
  ]);
}

Map<int, List<RoundWinnerEntry>> _copyRoundWinnersMap(
  Map<int, List<RoundWinnerEntry>> source,
) {
  return Map.unmodifiable({
    for (final entry in source.entries)
      entry.key: List<RoundWinnerEntry>.unmodifiable([
        for (final winner in entry.value) _copyRoundWinnerEntry(winner),
      ]),
  });
}

LeaderboardEntry _copyLeaderboardEntry(LeaderboardEntry source) {
  return LeaderboardEntry(
    rank: source.rank,
    tipper: source.tipper,
    total: source.total,
    nRL: source.nRL,
    aFL: source.aFL,
    numRoundsWon: source.numRoundsWon,
    aflMargins: source.aflMargins,
    aflUPS: source.aflUPS,
    nrlMargins: source.nrlMargins,
    nrlUPS: source.nrlUPS,
    previousRank: source.previousRank,
    rankChange: source.rankChange,
  );
}

RoundWinnerEntry _copyRoundWinnerEntry(RoundWinnerEntry source) {
  return RoundWinnerEntry(
    roundNumber: source.roundNumber,
    tipper: source.tipper,
    total: source.total,
    nRL: source.nRL,
    aFL: source.aFL,
    aflMargins: source.aflMargins,
    aflUPS: source.aflUPS,
    nrlMargins: source.nrlMargins,
    nrlUPS: source.nrlUPS,
  );
}

Map<int, Map<Tipper, RoundStats>> _copyRoundStatsMap(
  Map<int, Map<Tipper, RoundStats>> source,
) {
  return Map.unmodifiable({
    for (final roundEntry in source.entries)
      roundEntry.key: Map<Tipper, RoundStats>.unmodifiable({
        for (final tipperEntry in roundEntry.value.entries)
          tipperEntry.key: _copyRoundStats(tipperEntry.value),
      }),
  });
}

RoundStats _emptyRoundStats(int roundNumber) {
  return RoundStats(
    roundNumber: roundNumber,
    aflPoints: 0,
    aflMaxPoints: 0,
    aflMarginTips: 0,
    aflMarginUPS: 0,
    nrlPoints: 0,
    nrlMaxPoints: 0,
    nrlMarginTips: 0,
    nrlMarginUPS: 0,
    rank: 0,
    rankChange: 0,
    nrlTipsOutstanding: 0,
    aflTipsOutstanding: 0,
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
