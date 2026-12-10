import 'package:test/test.dart';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/services/rounds_linking_service.dart';

void main() {
  group('RoundsLinkingService', () {
    Team nrlTeam(String id) =>
        Team(dbkey: 'nrl-$id', name: 'NRL $id', league: League.nrl);
    Team aflTeam(String id) =>
        Team(dbkey: 'afl-$id', name: 'AFL $id', league: League.afl);

    Game finishedNRL(String key, int round) => Game(
      dbkey: key,
      league: League.nrl,
      homeTeam: nrlTeam('h'),
      awayTeam: nrlTeam('a'),
      location: 'X',
      startTimeUTC: DateTime.now().toUtc().subtract(const Duration(hours: 5)),
      fixtureRoundNumber: round,
      fixtureMatchNumber: 1,
      scoring: Scoring(homeTeamScore: 10, awayTeamScore: 8),
    );
    Game finishedAFL(String key, int round) => Game(
      dbkey: key,
      league: League.afl,
      homeTeam: aflTeam('h'),
      awayTeam: aflTeam('a'),
      location: 'Y',
      startTimeUTC: DateTime.now().toUtc().subtract(const Duration(hours: 6)),
      fixtureRoundNumber: round,
      fixtureMatchNumber: 1,
      scoring: Scoring(homeTeamScore: 12, awayTeamScore: 3),
    );

    test('finalizes rounds, sets state/counts, and computes unassigned with cutoffs', () {
      final svc = const RoundsLinkingService();
      final now = DateTime.now().toUtc();

      final r1 = DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: now.subtract(const Duration(days: 2)),
        lastGameKickOffUTC: now.subtract(const Duration(days: 1)),
        games: [finishedNRL('nrl-01-001', 1), finishedAFL('afl-01-001', 1)],
      );

      // All games in r1 are finished => state should be allGamesEnded
      final extraNrl = Game(
        dbkey: 'nrl-99-001',
        league: League.nrl,
        homeTeam: nrlTeam('h2'),
        awayTeam: nrlTeam('a2'),
        location: 'Z',
        startTimeUTC: now.add(const Duration(days: 1)),
        fixtureRoundNumber: 99,
        fixtureMatchNumber: 1,
      );
      final extraAflBeyondCutoff = Game(
        dbkey: 'afl-99-001',
        league: League.afl,
        homeTeam: aflTeam('h2'),
        awayTeam: aflTeam('a2'),
        location: 'Q',
        startTimeUTC: now.add(const Duration(days: 5)),
        fixtureRoundNumber: 99,
        fixtureMatchNumber: 1,
      );

      final allGames = <Game>[...r1.games, extraNrl, extraAflBeyondCutoff];

      final unassigned = svc.finalizeRoundsAndComputeUnassigned(
        rounds: [r1],
        allGames: allGames,
        nrlCutoff: now.add(const Duration(days: 3)), // keep extra NRL
        aflCutoff: now.add(const Duration(days: 2)), // drop extra AFL
      );

      expect(r1.roundState, RoundState.allGamesEnded);
      expect(r1.nrlGameCount, 1);
      expect(r1.aflGameCount, 1);

      // Only extraNrl should remain in unassigned after cutoff filtering
      expect(unassigned.map((g) => g.dbkey), contains('nrl-99-001'));
      expect(unassigned.map((g) => g.dbkey), isNot(contains('afl-99-001')));
    });

    test('round with mixed states becomes started (not all ended)', () {
      final svc = const RoundsLinkingService();
      final now = DateTime.now().toUtc();

      final futureNRL = Game(
        dbkey: 'nrl-future',
        league: League.nrl,
        homeTeam: nrlTeam('h'),
        awayTeam: nrlTeam('a'),
        location: 'X',
        startTimeUTC: now.add(const Duration(hours: 3)),
        fixtureRoundNumber: 1,
        fixtureMatchNumber: 2,
      );

      final r = DAURound(
        dAUroundNumber: 2,
        firstGameKickOffUTC: now.subtract(const Duration(days: 1)),
        lastGameKickOffUTC: now.add(const Duration(days: 1)),
        games: [finishedNRL('nrl-01-001', 1), futureNRL],
      );

      final unassigned = svc.finalizeRoundsAndComputeUnassigned(
        rounds: [r],
        allGames: [finishedNRL('nrl-01-001', 1), futureNRL],
      );

      expect(r.roundState, RoundState.started);
      expect(r.nrlGameCount + r.aflGameCount, 2);
      expect(unassigned, isEmpty);
    });

    group('computeSplitRoundGames', () {
      const svc = RoundsLinkingService();
      final now = DateTime.utc(2026, 3, 1, 0, 0);

      Game makeGame(
        String key,
        League league,
        int fixtureRound,
        DateTime kickoff, {
        Scoring? scoring,
      }) => Game(
        dbkey: key,
        league: league,
        homeTeam: league == League.nrl ? nrlTeam('h') : aflTeam('h'),
        awayTeam: league == League.nrl ? nrlTeam('a') : aflTeam('a'),
        location: 'X',
        startTimeUTC: kickoff,
        fixtureRoundNumber: fixtureRound,
        fixtureMatchNumber: 1,
        scoring: scoring,
      );

      test('flags a game moved earlier into previous DAU round', () {
        final earlyGame = makeGame(
          'nrl-02-001',
          League.nrl,
          2,
          DateTime.utc(2026, 3, 2, 10, 0),
        );
        final home1 = makeGame(
          'nrl-02-002',
          League.nrl,
          2,
          DateTime.utc(2026, 3, 8, 10, 0),
        );
        final home2 = makeGame(
          'nrl-02-003',
          League.nrl,
          2,
          DateTime.utc(2026, 3, 9, 10, 0),
        );

        final r1 = DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 1),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 3),
          games: [earlyGame],
        );
        final r2 = DAURound(
          dAUroundNumber: 2,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 8),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 10),
          games: [home1, home2],
        );

        final split = svc.computeSplitRoundGames(rounds: [r1, r2], now: now);
        expect(split, hasLength(1));
        expect(split.single.game.dbkey, 'nrl-02-001');
        expect(split.single.assignedRoundNumber, 1);
        expect(split.single.homeRoundNumber, 2);
      });

      test('does not flag when whole league round sits in one DAU round', () {
        final g1 = makeGame(
          'afl-02-001',
          League.afl,
          2,
          DateTime.utc(2026, 3, 2),
        );
        final g2 = makeGame(
          'afl-02-002',
          League.afl,
          2,
          DateTime.utc(2026, 3, 3),
        );
        final r1 = DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 1),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 4),
          games: [g1, g2],
        );
        final r2 = DAURound(
          dAUroundNumber: 2,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 8),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 10),
          games: const [],
        );

        expect(svc.computeSplitRoundGames(rounds: [r1, r2], now: now), isEmpty);
      });

      test('ignores started games and games past league cutoff', () {
        final startedSplit = makeGame(
          'nrl-02-001',
          League.nrl,
          2,
          now.subtract(const Duration(hours: 1)),
        );
        final pastCutoffSplit = makeGame(
          'nrl-02-004',
          League.nrl,
          2,
          DateTime.utc(2026, 3, 20),
        );
        final home1 = makeGame(
          'nrl-02-002',
          League.nrl,
          2,
          DateTime.utc(2026, 3, 8),
        );
        final home2 = makeGame(
          'nrl-02-003',
          League.nrl,
          2,
          DateTime.utc(2026, 3, 9),
        );

        final r1 = DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 2, 28),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 3),
          games: [startedSplit],
        );
        final r2 = DAURound(
          dAUroundNumber: 2,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 8),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 10),
          games: [home1, home2],
        );
        final r3 = DAURound(
          dAUroundNumber: 3,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 15),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 21),
          games: [pastCutoffSplit],
        );

        final split = svc.computeSplitRoundGames(
          rounds: [r1, r2, r3],
          nrlCutoff: DateTime.utc(2026, 3, 12),
          now: now,
        );
        expect(split, isEmpty);
      });

      test('picks earlier DAU round on an even split', () {
        final g1 = makeGame(
          'nrl-02-001',
          League.nrl,
          2,
          DateTime.utc(2026, 3, 2),
        );
        final g2 = makeGame(
          'nrl-02-002',
          League.nrl,
          2,
          DateTime.utc(2026, 3, 9),
        );

        final r1 = DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 1),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 3),
          games: [g1],
        );
        final r2 = DAURound(
          dAUroundNumber: 2,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 8),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 10),
          games: [g2],
        );

        final split = svc.computeSplitRoundGames(rounds: [r1, r2], now: now);
        expect(split, hasLength(1));
        expect(split.single.game.dbkey, 'nrl-02-002');
        expect(split.single.assignedRoundNumber, 2);
        expect(split.single.homeRoundNumber, 1);
      });

      DAURound round(int number, List<Game> games) => DAURound(
        dAUroundNumber: number,
        firstGameKickOffUTC: DateTime.utc(2026, 3, number * 7),
        lastGameKickOffUTC: DateTime.utc(2026, 3, number * 7 + 2),
        games: games,
      );

      /// `(game key, assigned round, home round)` for each flagged game.
      List<(String, int, int)> flagged(List<SplitRoundGame> split) => [
        for (final s in split)
          (s.game.dbkey, s.assignedRoundNumber, s.homeRoundNumber),
      ];

      test('the even-split tie goes to the lower round number even when the '
          'rounds are listed out of order', () {
        final split = svc.computeSplitRoundGames(
          rounds: [
            round(2, [makeGame('nrl-02-002', League.nrl, 2, now.add(_day))]),
            round(1, [makeGame('nrl-02-001', League.nrl, 2, now.add(_day))]),
          ],
          now: now,
        );
        expect(flagged(split), [('nrl-02-002', 2, 1)]);
      });

      test('the home round is the one with the most games, not just more '
          'than the first', () {
        Game g(String key) => makeGame(key, League.nrl, 2, now.add(_day));
        final split = svc.computeSplitRoundGames(
          rounds: [
            round(1, [g('nrl-02-001')]),
            round(2, [g('nrl-02-002'), g('nrl-02-003'), g('nrl-02-004')]),
            round(3, [g('nrl-02-005'), g('nrl-02-006')]),
          ],
          now: now,
        );
        expect(flagged(split).map((f) => f.$3).toSet(), {2});
        expect(flagged(split).map((f) => f.$1), [
          'nrl-02-001',
          'nrl-02-005',
          'nrl-02-006',
        ]);
      });

      test('NRL and AFL rounds with the same number are counted apart', () {
        final split = svc.computeSplitRoundGames(
          rounds: [
            round(1, [
              makeGame('nrl-02-001', League.nrl, 2, now.add(_day)),
              makeGame('nrl-02-002', League.nrl, 2, now.add(_day)),
            ]),
            round(2, [makeGame('afl-02-001', League.afl, 2, now.add(_day))]),
          ],
          now: now,
        );
        expect(split, isEmpty);
      });

      for (final league in League.values) {
        test('only the ${league.name} cutoff applies to ${league.name} '
            'games', () {
          final other = league == League.nrl ? League.afl : League.nrl;
          final pastCutoff = DateTime.utc(2026, 3, 20);
          Game g(League l, String key) => makeGame(key, l, 2, pastCutoff);
          final cutoff = DateTime.utc(2026, 3, 12);
          final split = svc.computeSplitRoundGames(
            rounds: [
              round(1, [
                g(league, '${league.name}-a'),
                g(other, '${other.name}-a'),
              ]),
              round(2, [
                g(league, '${league.name}-b'),
                g(league, '${league.name}-c'),
                g(other, '${other.name}-b'),
                g(other, '${other.name}-c'),
              ]),
            ],
            nrlCutoff: league == League.nrl ? cutoff : null,
            aflCutoff: league == League.afl ? cutoff : null,
            now: now,
          );
          expect(flagged(split), [('${other.name}-a', 1, 2)]);
        });
      }

      test('each fixture round has its own home round', () {
        Game g(String key, int fixtureRound) =>
            makeGame(key, League.nrl, fixtureRound, now.add(_day));
        final split = svc.computeSplitRoundGames(
          rounds: [
            round(1, [g('nrl-02-001', 2), g('nrl-02-002', 2)]),
            round(2, [g('nrl-03-001', 3)]),
          ],
          now: now,
        );
        expect(split, isEmpty);
      });

      test('a game kicking off exactly at the cutoff can be flagged', () {
        final cutoff = DateTime.utc(2026, 3, 12);
        Game g(String key) => makeGame(key, League.nrl, 2, cutoff);
        final split = svc.computeSplitRoundGames(
          rounds: [
            round(1, [g('nrl-02-001')]),
            round(2, [g('nrl-02-002'), g('nrl-02-003')]),
          ],
          nrlCutoff: cutoff,
          now: now,
        );
        expect(flagged(split), [('nrl-02-001', 1, 2)]);
      });

      test('a higher round with more games wins even when listed first', () {
        Game g(String key) => makeGame(key, League.nrl, 2, now.add(_day));
        final split = svc.computeSplitRoundGames(
          rounds: [
            round(2, [g('nrl-02-002'), g('nrl-02-003')]),
            round(1, [g('nrl-02-001')]),
          ],
          now: now,
        );
        expect(flagged(split), [('nrl-02-001', 1, 2)]);
      });

      test('with both cutoffs set, each league uses its own', () {
        Game g(League league, String key, {int days = 1}) =>
            makeGame(key, league, 2, now.add(_day * days));
        final split = svc.computeSplitRoundGames(
          rounds: [
            round(1, [g(League.nrl, 'nrl-a'), g(League.afl, 'afl-a')]),
            round(2, [
              for (final key in ['b', 'c']) ...[
                g(League.nrl, 'nrl-$key'),
                g(League.afl, 'afl-$key'),
              ],
            ]),
            // Day 7 is after the NRL cutoff and before the AFL one.
            round(3, [
              g(League.nrl, 'nrl-d', days: 7),
              g(League.afl, 'afl-d', days: 7),
            ]),
          ],
          nrlCutoff: now.add(_day * 5),
          aflCutoff: now.add(_day * 9),
          now: now,
        );
        expect(flagged(split), [
          ('afl-a', 1, 2),
          ('nrl-a', 1, 2),
          ('afl-d', 3, 2),
        ]);
      });

      test('started games still decide the home round', () {
        Game g(String key, DateTime kickoff) =>
            makeGame(key, League.nrl, 2, kickoff);
        final started = now.subtract(_day);
        final split = svc.computeSplitRoundGames(
          rounds: [
            round(1, [g('nrl-02-001', started), g('nrl-02-002', started)]),
            round(2, [g('nrl-02-003', now.add(_day))]),
          ],
          now: now,
        );
        expect(flagged(split), [('nrl-02-003', 2, 1)]);
      });

      test('no rounds give no split games', () {
        expect(svc.computeSplitRoundGames(rounds: const [], now: now), isEmpty);
      });

      test('a game kicking off exactly now counts as started', () {
        Game g(String key, DateTime kickoff) =>
            makeGame(key, League.nrl, 2, kickoff);
        final split = svc.computeSplitRoundGames(
          rounds: [
            round(1, [g('nrl-02-001', now)]),
            round(2, [
              g('nrl-02-002', now.add(_day)),
              g('nrl-02-003', now.add(_day)),
            ]),
          ],
          now: now,
        );
        expect(split, isEmpty);
      });

      test('flagged games are sorted by kickoff, then by key', () {
        Game g(String key, DateTime kickoff) =>
            makeGame(key, League.nrl, 2, kickoff);
        final split = svc.computeSplitRoundGames(
          rounds: [
            round(1, [
              g('nrl-02-009', now.add(_day * 2)),
              g('nrl-02-008', now.add(_day)),
              g('nrl-02-001', now.add(_day * 2)),
            ]),
            round(2, [
              for (var i = 0; i < 4; i++) g('nrl-02-1$i', now.add(_day)),
            ]),
          ],
          now: now,
        );
        expect(flagged(split).map((f) => f.$1), [
          'nrl-02-008',
          'nrl-02-001',
          'nrl-02-009',
        ]);
      });
    });

    group('admin start and cutoff validation', () {
      const svc = RoundsLinkingService();

      DAUComp makeComp(List<DAURound> rounds, {DateTime? nrlCutoff}) => DAUComp(
        dbkey: 'c1',
        name: 'Comp',
        aflFixtureJsonURL: Uri.parse('https://afl'),
        nrlFixtureJsonURL: Uri.parse('https://nrl'),
        nrlRegularCompEndDateUTC: nrlCutoff,
        daurounds: rounds,
      );

      Game makeGame(
        String key,
        League league,
        DateTime kickoff, {
        Scoring? scoring,
      }) => Game(
        dbkey: key,
        league: league,
        homeTeam: league == League.nrl ? nrlTeam('h') : aflTeam('h'),
        awayTeam: league == League.nrl ? nrlTeam('a') : aflTeam('a'),
        location: 'X',
        startTimeUTC: kickoff,
        fixtureRoundNumber: 1,
        fixtureMatchNumber: 1,
        scoring: scoring,
      );

      test('rejects start edit that crosses a scored game (including scored <2h after kickoff)', () {
        final rounds = [
          DAURound(
            dAUroundNumber: 1,
            firstGameKickOffUTC: DateTime.utc(2026, 3, 1),
            lastGameKickOffUTC: DateTime.utc(2026, 3, 3),
          ),
          DAURound(
            dAUroundNumber: 2,
            firstGameKickOffUTC: DateTime.utc(2026, 3, 8),
            lastGameKickOffUTC: DateTime.utc(2026, 3, 10),
          ),
        ];
        final comp = makeComp(rounds);
        final scoredGame = makeGame(
          'nrl-01-001',
          League.nrl,
          DateTime.utc(2026, 3, 2, 10),
          scoring: Scoring(homeTeamScore: 20, awayTeamScore: 10),
        );

        final error = svc.validateRoundStartDateEdit(
          comp: comp,
          rounds: rounds,
          editedRoundNumber: 2,
          newStartDateUTC: DateTime.utc(2026, 3, 2, 9),
          allGames: [scoredGame],
        );

        expect(error, isNotNull);
      });

      test('allows start edit across a started, unscored game', () {
        final rounds = [
          DAURound(
            dAUroundNumber: 1,
            firstGameKickOffUTC: DateTime.utc(2026, 3, 1),
            lastGameKickOffUTC: DateTime.utc(2026, 3, 3),
          ),
          DAURound(
            dAUroundNumber: 2,
            firstGameKickOffUTC: DateTime.utc(2026, 3, 8),
            lastGameKickOffUTC: DateTime.utc(2026, 3, 10),
          ),
        ];
        final comp = makeComp(rounds);
        // Another scored game in R1 keeps R1 not fully scored? Even if R1 has an
        // unscored game at 10:00, moving R2 start to 09:00 must be allowed if R1
        // is not fully scored and no scored game moves.
        final startedUnscored = makeGame(
          'nrl-01-002',
          League.nrl,
          DateTime.utc(2026, 3, 2, 10),
        );
        final scoredEarlier = makeGame(
          'nrl-01-001',
          League.nrl,
          DateTime.utc(2026, 3, 1, 10),
          scoring: Scoring(homeTeamScore: 10, awayTeamScore: 4),
        );

        final error = svc.validateRoundStartDateEdit(
          comp: comp,
          rounds: rounds,
          editedRoundNumber: 2,
          newStartDateUTC: DateTime.utc(2026, 3, 2, 9),
          allGames: [scoredEarlier, startedUnscored],
        );

        expect(error, isNull);
      });

      test('rejects a start that is not strictly increasing, but a fully scored previous round whose padded end crosses midnight does not block a next-day start', () {
        // Round 1's only game kicks off at 22:30Z on 2 March, so its stored
        // end (kickoff + 3h) is 01:30Z on 3 March.
        final rounds = [
          DAURound(
            dAUroundNumber: 1,
            firstGameKickOffUTC: DateTime.utc(2026, 3, 1),
            lastGameKickOffUTC: DateTime.utc(2026, 3, 3, 1, 30),
          ),
          DAURound(
            dAUroundNumber: 2,
            firstGameKickOffUTC: DateTime.utc(2026, 3, 8),
            lastGameKickOffUTC: DateTime.utc(2026, 3, 10),
          ),
        ];
        final comp = makeComp(rounds);
        final scoredGame = makeGame(
          'nrl-01-001',
          League.nrl,
          DateTime.utc(2026, 3, 2, 22, 30),
          scoring: Scoring(homeTeamScore: 10, awayTeamScore: 8),
        );

        // Equal to Round 1 start -> rejected
        expect(
          svc.validateRoundStartDateEdit(
            comp: comp,
            rounds: rounds,
            editedRoundNumber: 2,
            newStartDateUTC: DateTime.utc(2026, 3, 1),
            allGames: const [],
          ),
          isNotNull,
        );

        // The day after Round 1's last game, before its padded end -> allowed
        expect(
          svc.validateRoundStartDateEdit(
            comp: comp,
            rounds: rounds,
            editedRoundNumber: 2,
            newStartDateUTC: DateTime.utc(2026, 3, 3),
            allGames: [scoredGame],
          ),
          isNull,
        );

        // The day of Round 1's scored game -> rejected, the game would move
        expect(
          svc.validateRoundStartDateEdit(
            comp: comp,
            rounds: rounds,
            editedRoundNumber: 2,
            newStartDateUTC: DateTime.utc(2026, 3, 2),
            allGames: [scoredGame],
          ),
          isNotNull,
        );
      });

      test(
        'rejects league cutoff edit earlier than a scored game in that league',
        () {
          final scoredNrl = makeGame(
            'nrl-20-001',
            League.nrl,
            DateTime.utc(2026, 8, 25, 10),
            scoring: Scoring(homeTeamScore: 22, awayTeamScore: 18),
          );
          final unscoredAfl = makeGame(
            'afl-20-001',
            League.afl,
            DateTime.utc(2026, 8, 26, 10),
          );

          expect(
            svc.validateLeagueCutoffEdit(
              league: League.nrl,
              newCutoffUTC: DateTime.utc(2026, 8, 24),
              allGames: [scoredNrl, unscoredAfl],
            ),
            isNotNull,
          );
          expect(
            svc.validateLeagueCutoffEdit(
              league: League.afl,
              newCutoffUTC: DateTime.utc(2026, 8, 24),
              allGames: [scoredNrl, unscoredAfl],
            ),
            isNull,
          );
        },
      );
    });
  });
}

const Duration _day = Duration(days: 1);
