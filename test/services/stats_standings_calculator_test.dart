import 'package:daufootytipping/models/scoring_leaderboard.dart';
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
    viewerCohort = {alice, bob, charlie};
  });

  group('computeStandings', () {
    test('returns Standings.empty when no round has any data', () {
      final standings = computeStandings(
        roundStats: const {},
        maxRound: 2,
        isInViewersCohort: inCohort,
      );

      expect(standings.compLeaderboard, isEmpty);
      expect(standings.roundWinners, isEmpty);
      expect(standings.roundLeaderboard(1), isEmpty);
      expect(standings.tipperRoundPoints(alice), isEmpty);
      expect(standings.scoringRoundStats(2, alice).roundNumber, 0);
    });

    test('leaves compLeaderboard and roundWinners empty when no round has scored games', () {
      final standings = computeStandings(
        roundStats: <int, Map<Tipper, RoundStats>>{
          0: <Tipper, RoundStats>{alice: _stats(1, maxPoints: 0)},
        },
        maxRound: 1,
        isInViewersCohort: inCohort,
      );

      expect(standings.compLeaderboard, isEmpty);
      expect(standings.roundWinners, isEmpty);
      expect(standings.roundLeaderboard(1).keys, [alice]);
      expect(standings.scoringRoundStats(2, alice).roundNumber, 2);
      expect(standings.scoringRoundStats(2, alice).aflPoints, 0);
    });

    test(
      'computes competition tie ranks (1, 1, 3), sorts ties by name, applies '
      'round wins, excludes outsider cohort and rounds past maxRound, and sets rankChange',
      () {
        final stats = <int, Map<Tipper, RoundStats>>{
          0: <Tipper, RoundStats>{
            alice: _stats(1, afl: 5, margins: 1),
            bob: _stats(1, afl: 3, ups: 1),
            charlie: _stats(1, afl: 1),
            outsider: _stats(1, afl: 99),
          },
          1: <Tipper, RoundStats>{
            alice: _stats(2, afl: 2),
            bob: _stats(2, afl: 0, nrl: 4, margins: 2, ups: 1),
            charlie: _stats(2, afl: 2, nrl: 2),
            outsider: _stats(2, afl: 99),
          },
          // Round 3 exceeds maxRound = 2 and must be ignored.
          2: <Tipper, RoundStats>{charlie: _stats(3, afl: 100)},
        };

        final standings = computeStandings(
          roundStats: stats,
          maxRound: 2,
          isInViewersCohort: inCohort,
        );

        expect(standings.compLeaderboard.map((e) => e.tipper), [
          alice,
          bob,
          charlie,
        ]);
        // Round 1 cumulative: alice=1 (5), bob=2 (3), charlie=3 (1).
        // Round 2 cumulative: alice=7, bob=7, charlie=5 -> ranks 1, 1, 3.
        expect(standings.compLeaderboard[0].rank, 1);
        expect(standings.compLeaderboard[0].previousRank, 1);
        expect(standings.compLeaderboard[0].rankChange, 0);
        expect(standings.compLeaderboard[0].numRoundsWon, 1);
        expect(standings.compLeaderboard[1].rank, 1);
        expect(standings.compLeaderboard[1].previousRank, 2);
        expect(standings.compLeaderboard[1].rankChange, 1);
        expect(standings.compLeaderboard[1].numRoundsWon, 1);
        expect(standings.compLeaderboard[2].rank, 3);
        expect(standings.compLeaderboard[2].previousRank, 3);
        expect(standings.compLeaderboard[2].rankChange, 0);
        expect(standings.compLeaderboard[2].numRoundsWon, 1);

        expect(standings.roundWinners.keys, [0, 1]);
        expect(standings.roundWinners[0]?.single.tipper, alice);
        expect(standings.roundWinners[1]?.map((w) => w.tipper).toSet(), {
          bob,
          charlie,
        });
      },
    );

    test('ranks each round in ascending round order without mutating input RoundStats', () {
      final r1Alice = _stats(1, afl: 5);
      final r1Bob = _stats(1, afl: 3);
      final r1Outsider = _stats(1, afl: 99);
      final r2Alice = _stats(2, afl: 2);
      final r2Bob = _stats(2, afl: 2);
      final r2Charlie = _stats(2, afl: 1);
      final r3Alice = _stats(3, afl: 10);

      final stats = <int, Map<Tipper, RoundStats>>{
        1: <Tipper, RoundStats>{alice: r2Alice, bob: r2Bob, charlie: r2Charlie},
        0: <Tipper, RoundStats>{
          alice: r1Alice,
          bob: r1Bob,
          outsider: r1Outsider,
        },
        2: <Tipper, RoundStats>{alice: r3Alice},
      };

      final standings = computeStandings(
        roundStats: stats,
        maxRound: 2,
        isInViewersCohort: inCohort,
      );

      // Input objects remain unmutated.
      for (final source in [
        r1Alice,
        r1Bob,
        r1Outsider,
        r2Alice,
        r2Bob,
        r2Charlie,
        r3Alice,
      ]) {
        expect(source.rank, 0);
        expect(source.rankChange, 0);
      }

      final roundOne = standings.roundLeaderboard(1);
      final roundTwo = standings.roundLeaderboard(2);
      expect(roundOne[alice]?.rank, 1);
      expect(roundOne[bob]?.rank, 2);
      expect(roundOne.containsKey(outsider), isFalse);
      expect(roundTwo[alice]?.rank, 1);
      expect(roundTwo[alice]?.rankChange, 0);
      expect(roundTwo[bob]?.rank, 1);
      expect(roundTwo[bob]?.rankChange, 1);
      expect(roundTwo[charlie]?.rank, 3);
      expect(roundTwo[charlie]?.rankChange, 0);
      expect(standings.scoringRoundStats(1, alice).rank, 1);
      expect(standings.scoringRoundStats(2, bob).rankChange, 1);
      expect(standings.scoringRoundStats(1, outsider).rank, 0);
      expect(standings.tipperRoundPoints(alice).map((s) => s.roundNumber), [
        1,
        2,
      ]);
    });

    test('returns unmodifiable standings collections', () {
      final standings = computeStandings(
        roundStats: <int, Map<Tipper, RoundStats>>{
          0: <Tipper, RoundStats>{alice: _stats(1, afl: 3)},
        },
        maxRound: 1,
        isInViewersCohort: inCohort,
      );

      expect(() => standings.compLeaderboard.clear(), throwsUnsupportedError);
      expect(() => standings.roundWinners.clear(), throwsUnsupportedError);
      final roundZeroWinners = standings.roundWinners[0];
      if (roundZeroWinners == null) {
        fail('Expected round 0 winners');
      }
      expect(() => roundZeroWinners.clear(), throwsUnsupportedError);
      expect(
        () => standings.roundLeaderboard(1).clear(),
        throwsUnsupportedError,
      );
    });

    test(
      'defensively copies returned models so caller mutations do not leak',
      () {
        final standings = computeStandings(
          roundStats: <int, Map<Tipper, RoundStats>>{
            0: <Tipper, RoundStats>{alice: _stats(1, afl: 3)},
          },
          maxRound: 1,
          isInViewersCohort: inCohort,
        );

        final entry = standings.compLeaderboard.first;
        entry.total = 999;
        expect(standings.compLeaderboard.first.total, 3);

        final roundZeroWinners = standings.roundWinners[0];
        if (roundZeroWinners == null) {
          fail('Expected round 0 winners');
        }
        roundZeroWinners.first.total = 999;
        expect(standings.roundWinners[0]?.first.total, 3);

        final scoring = standings.scoringRoundStats(1, alice);
        scoring.rank = 999;
        expect(standings.scoringRoundStats(1, alice).rank, 1);
        expect(standings.roundLeaderboard(1)[alice]?.rank, 1);
        expect(standings.tipperRoundPoints(alice).single.rank, 1);

        final fromRoundMap = standings.roundLeaderboard(1)[alice];
        if (fromRoundMap == null) {
          fail('Expected alice in round 1 leaderboard');
        }
        fromRoundMap.rank = 888;
        expect(standings.roundLeaderboard(1)[alice]?.rank, 1);

        final fromHistory = standings.tipperRoundPoints(alice).single;
        fromHistory.rank = 777;
        expect(standings.tipperRoundPoints(alice).single.rank, 1);
      },
    );

    test('defensively copies Standings constructor inputs', () {
      final entry = LeaderboardEntry(
        rank: 1,
        tipper: alice,
        total: 10,
        nRL: 6,
        aFL: 4,
        numRoundsWon: 1,
        aflMargins: 1,
        aflUPS: 0,
        nrlMargins: 2,
        nrlUPS: 1,
      );
      final winner = RoundWinnerEntry(
        roundNumber: 1,
        tipper: alice,
        total: 10,
        nRL: 6,
        aFL: 4,
        aflMargins: 1,
        aflUPS: 0,
        nrlMargins: 2,
        nrlUPS: 1,
      );
      final stats = _stats(1, afl: 4, nrl: 6);
      final compList = [entry];
      final winnersMap = <int, List<RoundWinnerEntry>>{
        0: [winner],
      };
      final roundMap = <int, Map<Tipper, RoundStats>>{
        1: {alice: stats},
      };

      final standings = Standings(
        compLeaderboard: compList,
        roundWinners: winnersMap,
        roundLeaderboards: roundMap,
      );

      compList.clear();
      winnersMap[0]?.clear();
      roundMap.clear();
      entry.total = 999;
      winner.total = 999;
      stats.aflPoints = 999;

      expect(standings.compLeaderboard.single.total, 10);
      expect(standings.roundWinners[0]?.single.total, 10);
      expect(standings.roundLeaderboard(1)[alice]?.aflPoints, 4);
      expect(standings.scoringRoundStats(1, alice).aflPoints, 4);
    });

    test(
      'scoringRoundStats returns requested round when only higher rounds exist',
      () {
        final onlyFutureRound = computeStandings(
          roundStats: <int, Map<Tipper, RoundStats>>{
            1: <Tipper, RoundStats>{alice: _stats(2, afl: 2)},
          },
          maxRound: 1,
          isInViewersCohort: inCohort,
        );

        expect(onlyFutureRound.scoringRoundStats(1, alice).roundNumber, 1);
        expect(Standings.empty.scoringRoundStats(1, alice).roundNumber, 0);
      },
    );
  });
}
