import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/scoring_roundwinners.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/services/stats_standings_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

Tipper _tipper(String key, {required String name}) => Tipper(
  dbkey: key,
  authuid: 'auth-$key',
  email: '$key@example.com',
  logon: '$key@example.com',
  name: name,
  tipperRole: TipperRole.tipper,
  compsPaidFor: const [],
);

RoundStats _stats(
  int roundNumber, {
  int afl = 0,
  int nrl = 0,
  int maxPoints = 4,
  int margins = 0,
  int ups = 0,
}) => RoundStats(
  roundNumber: roundNumber,
  aflPoints: afl,
  aflMaxPoints: maxPoints,
  aflMarginTips: margins,
  aflMarginUPS: ups,
  nrlPoints: nrl,
  nrlMaxPoints: maxPoints,
  nrlMarginTips: 0,
  nrlMarginUPS: 0,
  rank: 0,
  rankChange: 0,
  nrlTipsOutstanding: 0,
  aflTipsOutstanding: 0,
);

void main() {
  late Tipper alice;
  late Tipper bob;
  late Tipper charlie;
  late Tipper outsider;
  late Set<Tipper> viewerCohort;

  bool inCohort(Tipper tipper) => viewerCohort.contains(tipper);

  setUp(() {
    alice = _tipper('t1', name: 'alice');
    bob = _tipper('t2', name: 'Bob');
    charlie = _tipper('t3', name: 'charlie');
    outsider = _tipper('t4', name: 'outsider');
    viewerCohort = <Tipper>{alice, bob, charlie};
  });

  group('calculateCompLeaderboard', () {
    test('returns empty when no round has any scored games', () {
      final stats = <int, Map<Tipper, RoundStats>>{
        0: <Tipper, RoundStats>{alice: _stats(1, maxPoints: 0)},
      };

      final leaderboard = calculateCompLeaderboard(
        allTipperRoundStats: stats,
        maxRoundNumber: 1,
        isInViewersCohort: inCohort,
      );

      expect(leaderboard, isEmpty);
    });

    test(
      'assigns competition tie ranks (1, 1, 3), sorts ties by name, '
      'ignores outsider cohort and finals rounds, and computes rankChange',
      () {
        final stats = <int, Map<Tipper, RoundStats>>{
          0: <Tipper, RoundStats>{
            alice: _stats(1, afl: 5, nrl: 0, margins: 1),
            bob: _stats(1, afl: 3, nrl: 0, ups: 1),
            charlie: _stats(1, afl: 1, nrl: 0),
            outsider: _stats(1, afl: 99),
          },
          1: <Tipper, RoundStats>{
            alice: _stats(2, afl: 2, nrl: 0),
            bob: _stats(2, afl: 0, nrl: 4, margins: 2, ups: 1),
            charlie: _stats(2, afl: 2, nrl: 2),
            outsider: _stats(2, afl: 99),
          },
          // Round 3 exceeds maxRoundNumber = 2 and must be ignored.
          2: <Tipper, RoundStats>{charlie: _stats(3, afl: 100)},
        };

        final leaderboard = calculateCompLeaderboard(
          allTipperRoundStats: stats,
          maxRoundNumber: 2,
          isInViewersCohort: inCohort,
        );

        expect(leaderboard.map((e) => e.tipper), <Tipper>[alice, bob, charlie]);
        // Round 1 ranks: alice=1 (5), bob=2 (3), charlie=3 (1).
        // Round 2 totals: alice=7, bob=7, charlie=5 -> ranks 1, 1, 3.
        expect(leaderboard[0].rank, 1);
        expect(leaderboard[0].previousRank, 1);
        expect(leaderboard[0].rankChange, 0);
        expect(leaderboard[1].rank, 1);
        expect(leaderboard[1].previousRank, 2);
        expect(leaderboard[1].rankChange, 1);
        expect(leaderboard[2].rank, 3);
        expect(leaderboard[2].previousRank, 3);
        expect(leaderboard[2].rankChange, 0);
      },
    );
  });

  group('calculateRoundWinners and applyRoundWinsToLeaderboard', () {
    test('names all tied top scorers in cohort and updates numRoundsWon', () {
      final stats = <int, Map<Tipper, RoundStats>>{
        0: <Tipper, RoundStats>{
          alice: _stats(1, afl: 4, nrl: 2),
          bob: _stats(1, afl: 3, nrl: 3),
          charlie: _stats(1, afl: 1, nrl: 1),
          outsider: _stats(1, afl: 50),
        },
        1: <Tipper, RoundStats>{alice: _stats(2, afl: 0, nrl: 0, maxPoints: 0)},
        2: <Tipper, RoundStats>{charlie: _stats(3, afl: 20)},
      };

      final leaderboard = calculateCompLeaderboard(
        allTipperRoundStats: stats,
        maxRoundNumber: 2,
        isInViewersCohort: inCohort,
      );
      final winners = calculateRoundWinners(
        allTipperRoundStats: stats,
        maxRoundNumber: 2,
        isInViewersCohort: inCohort,
      );
      applyRoundWinsToLeaderboard(leaderboard, winners);

      expect(winners.keys, <int>[0]);
      expect(winners[0]?.map((w) => w.tipper).toSet(), <Tipper>{alice, bob});
      expect(leaderboard.singleWhere((e) => e.tipper == alice).numRoundsWon, 1);
      expect(leaderboard.singleWhere((e) => e.tipper == bob).numRoundsWon, 1);
      expect(
        leaderboard.singleWhere((e) => e.tipper == charlie).numRoundsWon,
        0,
      );
    });
  });

  group('rankTippersPerRound', () {
    test(
      'ranks each round in ascending round order even if keys are unordered',
      () {
        final stats = <int, Map<Tipper, RoundStats>>{
          1: <Tipper, RoundStats>{
            alice: _stats(2, afl: 2),
            bob: _stats(2, afl: 2),
            charlie: _stats(2, afl: 1),
          },
          0: <Tipper, RoundStats>{
            alice: _stats(1, afl: 5),
            bob: _stats(1, afl: 3),
            outsider: _stats(1, afl: 99),
          },
          2: <Tipper, RoundStats>{alice: _stats(3, afl: 10)},
        };

        rankTippersPerRound(
          allTipperRoundStats: stats,
          maxRoundNumber: 2,
          isInViewersCohort: inCohort,
        );

        expect(stats[0]?[alice]?.rank, 1);
        expect(stats[0]?[bob]?.rank, 2);
        expect(stats[0]?[outsider]?.rank, 0);
        expect(stats[1]?[alice]?.rank, 1);
        expect(stats[1]?[alice]?.rankChange, 0);
        expect(stats[1]?[bob]?.rank, 1);
        expect(stats[1]?[bob]?.rankChange, 1);
        expect(stats[1]?[charlie]?.rank, 3);
        expect(stats[1]?[charlie]?.rankChange, 0);
        // Round 3 > maxRoundNumber = 2 was skipped.
        expect(stats[2]?[alice]?.rank, 0);
      },
    );
  });

  group('sortRoundWinners', () {
    test('sorts by every supported column ascending and descending', () {
      final raw = <int, List<RoundWinnerEntry>>{
        0: <RoundWinnerEntry>[
          RoundWinnerEntry(
            roundNumber: 1,
            tipper: charlie,
            total: 20,
            nRL: 5,
            aFL: 15,
            aflMargins: 1,
            aflUPS: 4,
            nrlMargins: 0,
            nrlUPS: 0,
          ),
        ],
        1: <RoundWinnerEntry>[
          RoundWinnerEntry(
            roundNumber: 2,
            tipper: alice,
            total: 10,
            nRL: 8,
            aFL: 2,
            aflMargins: 3,
            aflUPS: 2,
            nrlMargins: 0,
            nrlUPS: 0,
          ),
        ],
      };

      List<int> order(int col, bool asc) => sortRoundWinners(
        raw,
        sortColumnIndex: col,
        ascending: asc,
      ).keys.toList();

      expect(order(0, true), <int>[0, 1]);
      expect(order(0, false), <int>[1, 0]);
      expect(order(1, true), <int>[1, 0]); // alice < charlie
      expect(order(1, false), <int>[0, 1]);
      expect(order(2, true), <int>[1, 0]); // total 10 < 20
      expect(order(2, false), <int>[0, 1]);
      expect(order(3, true), <int>[0, 1]); // nrl 5 < 8
      expect(order(3, false), <int>[1, 0]);
      expect(order(4, true), <int>[1, 0]); // afl 2 < 15
      expect(order(4, false), <int>[0, 1]);
      expect(order(5, true), <int>[0, 1]); // margins 1 < 3
      expect(order(5, false), <int>[1, 0]);
      expect(order(6, true), <int>[1, 0]); // ups 2 < 4
      expect(order(6, false), <int>[0, 1]);
      expect(order(99, true), <int>[0, 1]); // default -> round index
    });
  });

  group('round lookup helpers', () {
    test('getRoundLeaderBoard filters by cohort', () {
      final stats = <int, Map<Tipper, RoundStats>>{
        0: <Tipper, RoundStats>{
          alice: _stats(1, afl: 3),
          outsider: _stats(1, afl: 8),
        },
      };

      expect(
        getRoundLeaderBoard(
          allTipperRoundStats: stats,
          roundNumber: 1,
          isInViewersCohort: inCohort,
        ).keys,
        <Tipper>[alice],
      );
      expect(
        getRoundLeaderBoard(
          allTipperRoundStats: stats,
          roundNumber: 2,
          isInViewersCohort: inCohort,
        ),
        isEmpty,
      );
    });

    test('getTipperRoundPointsForComp skips rounds past maxRoundNumber', () {
      final stats = <int, Map<Tipper, RoundStats>>{
        0: <Tipper, RoundStats>{alice: _stats(1, afl: 2)},
        1: <Tipper, RoundStats>{bob: _stats(2, afl: 4)},
        2: <Tipper, RoundStats>{alice: _stats(3, afl: 9)},
      };

      final points = getTipperRoundPointsForComp(
        allTipperRoundStats: stats,
        tipper: alice,
        maxRoundNumber: 2,
      );

      expect(points.map((s) => s.roundNumber), <int>[1]);
    });

    test(
      'getScoringRoundStats returns empty-map and missing-round fallbacks',
      () {
        final round2 = DAURound(
          dAUroundNumber: 2,
          firstGameKickOffUTC: DateTime.utc(2026, 4, 1),
          lastGameKickOffUTC: DateTime.utc(2026, 4, 2),
        );

        final emptyFallback = getScoringRoundStats(
          allTipperRoundStats: const {},
          dauRound: round2,
          selectedTipper: alice,
        );
        expect(emptyFallback.roundNumber, 0);

        final missingRoundFallback = getScoringRoundStats(
          allTipperRoundStats: <int, Map<Tipper, RoundStats>>{
            0: <Tipper, RoundStats>{alice: _stats(1, afl: 5)},
          },
          dauRound: round2,
          selectedTipper: alice,
        );
        expect(missingRoundFallback.roundNumber, 2);
        expect(missingRoundFallback.aflPoints, 0);
      },
    );
  });
}
