import 'dart:math';

import 'package:dart_functions/live_scores/live_score_aggregate.dart';
import 'package:dau_shared/dau_shared.dart';
import 'package:test/test.dart';

/// A `history` entry as the app writes it, with `t` as the database's
/// timestamp in milliseconds.
Map<String, Object?> submitted({
  required DateTime at,
  required ScoringTeam team,
  required int score,
  String tipper = 'tipperA',
}) => {
  'tipperID': tipper,
  'scoreTeam': team.name,
  'interimScore': score,
  't': at.millisecondsSinceEpoch,
};

String keyFor(DateTime at, ScoringTeam team) =>
    '${at.microsecondsSinceEpoch}-${team.name}';

final DateTime _kickoff = DateTime.utc(2027, 3, 7, 2, 30);

void main() {
  group('reading an entry', () {
    test(
      'a t in milliseconds, as the R2 rules force it to be, is read as such',
      () {
        final at = _kickoff.add(const Duration(minutes: 5));
        final entry =
            LiveScoreEntry.tryParse('-OaBcD', <String, Object?>{
              't': at.millisecondsSinceEpoch,
              'tipperID': 'a',
              'scoreTeam': 'home',
              'interimScore': 7,
            }) ??
            fail('Expected a valid live score entry');
        expect(entry.micros, at.microsecondsSinceEpoch);
        expect(entry.toJson()['submittedTimeUTC'], at.toIso8601String());
      },
    );

    test('the server time orders entries, not the key', () {
      final early = _kickoff.add(const Duration(minutes: 1));
      final late = _kickoff.add(const Duration(minutes: 9));
      // The later submission has the key that sorts first; only `t` says
      // when it really was.
      final aggregate = computeLiveScoreAggregate(<String, Object?>{
        keyFor(early, ScoringTeam.away): submitted(
          at: late,
          team: ScoringTeam.home,
          score: 20,
          tipper: 'late',
        ),
        keyFor(late, ScoringTeam.away): submitted(
          at: early,
          team: ScoringTeam.home,
          score: 10,
          tipper: 'early',
        ),
      });
      expect(aggregate.snapshot?['homeInterimScore'], 20);
      expect(aggregate.snapshot?['tipperID'], 'late');
    });

    test('a t that is not milliseconds makes the entry unusable', () {
      for (final t in <Object?>[
        1772000000, // seconds
        _kickoff.microsecondsSinceEpoch, // microseconds
        _kickoff.toIso8601String(), // text
      ]) {
        expect(
          LiveScoreEntry.tryParse(
            'k',
            submitted(at: _kickoff, team: ScoringTeam.home, score: 1)
              ..['t'] = t,
          ),
          isNull,
          reason: '$t',
        );
      }
    });

    test('an entry that cannot be used is ignored, not guessed at', () {
      Map<String, Object?> base() =>
          submitted(at: _kickoff, team: ScoringTeam.home, score: 1);
      expect(LiveScoreEntry.tryParse('k', 'text'), isNull);
      expect(
        LiveScoreEntry.tryParse('k', base()..['scoreTeam'] = 'middle'),
        isNull,
      );
      expect(
        LiveScoreEntry.tryParse('k', base()..['interimScore'] = 'many'),
        isNull,
      );
      expect(LiveScoreEntry.tryParse('k', base()..remove('tipperID')), isNull);
      expect(LiveScoreEntry.tryParse('k', base()..['tipperID'] = ''), isNull);
      expect(
        LiveScoreEntry.tryParse(
          '${_kickoff.microsecondsSinceEpoch}-home',
          base()..remove('t'),
        ),
        isNull,
      );
    });

    test('a score written as text is read as a number, as the worker does', () {
      final entry =
          LiveScoreEntry.tryParse(
            'k',
            submitted(at: _kickoff, team: ScoringTeam.home, score: 1)
              ..['interimScore'] = '22',
          ) ??
          fail('Expected a valid live score entry');
      expect(entry.score, 22);
    });
  });

  group('the snapshot', () {
    test('an empty or missing history shows nothing', () {
      expect(computeLiveScoreAggregate(null).snapshot, isNull);
      expect(computeLiveScoreAggregate(<String, Object?>{}).snapshot, isNull);
      expect(computeLiveScoreAggregate('text').snapshot, isNull);
    });

    test(
      'each team shows its latest score, and the snapshot is that of the latest submission',
      () {
        final t1 = _kickoff.add(const Duration(minutes: 1));
        final t2 = _kickoff.add(const Duration(minutes: 2));
        final t3 = _kickoff.add(const Duration(minutes: 3));
        final snapshot =
            computeLiveScoreAggregate(<String, Object?>{
              keyFor(t1, ScoringTeam.home): submitted(
                at: t1,
                team: ScoringTeam.home,
                score: 6,
                tipper: 'x',
              ),
              keyFor(t2, ScoringTeam.away): submitted(
                at: t2,
                team: ScoringTeam.away,
                score: 4,
                tipper: 'y',
              ),
              keyFor(t3, ScoringTeam.home): submitted(
                at: t3,
                team: ScoringTeam.home,
                score: 12,
                tipper: 'z',
              ),
            }).snapshot ??
            fail('Expected a live score snapshot');
        expect(snapshot['homeInterimScore'], 12);
        expect(snapshot['awayInterimScore'], 4);
        expect(snapshot['tipperID'], 'z');
        expect(snapshot['submittedTimeUTC'], t3.toIso8601String());
        expect(snapshot['gameComplete'], false);
        expect(snapshot['basedOnCount'], 3);
      },
    );

    test('a team nobody has scored for has no score in the snapshot', () {
      final snapshot =
          computeLiveScoreAggregate(<String, Object?>{
            keyFor(_kickoff, ScoringTeam.home): submitted(
              at: _kickoff,
              team: ScoringTeam.home,
              score: 6,
            ),
          }).snapshot ??
          fail('Expected a live score snapshot');
      expect(snapshot.containsKey('awayInterimScore'), false);
    });

    test(
      'each team keeps its three most recent; the count still covers them all',
      () {
        final history = <String, Object?>{};
        for (var i = 0; i < 5; i++) {
          final at = _kickoff.add(Duration(minutes: i));
          history[keyFor(at, ScoringTeam.home)] = submitted(
            at: at,
            team: ScoringTeam.home,
            score: i,
          );
        }
        for (var i = 0; i < 2; i++) {
          final at = _kickoff.add(Duration(minutes: 10 + i));
          history[keyFor(at, ScoringTeam.away)] = submitted(
            at: at,
            team: ScoringTeam.away,
            score: i,
          );
        }
        final aggregate = computeLiveScoreAggregate(history);
        List<int> byTeam(ScoringTeam team) => aggregate.kept
            .where((e) => e.team == team)
            .map((e) => e.score)
            .toList();
        expect(byTeam(ScoringTeam.home), [
          2,
          3,
          4,
        ], reason: 'the oldest two are gone');
        expect(byTeam(ScoringTeam.away), [0, 1]);
        expect(aggregate.basedOnCount, 7);
      },
    );

    test('entries it cannot read are counted, not used', () {
      final aggregate = computeLiveScoreAggregate(<String, Object?>{
        keyFor(_kickoff, ScoringTeam.home): submitted(
          at: _kickoff,
          team: ScoringTeam.home,
          score: 1,
        ),
        'junk': <String, Object?>{'hello': 'world'},
        'also-junk': 5,
      });
      expect(aggregate.kept, hasLength(1));
      expect(aggregate.ignored, 2);
      expect(aggregate.basedOnCount, 1);
    });

    test(
      'the latest is the latest by time, whatever order the keys sort in',
      () {
        // Push keys from an R2 client are random; they say nothing about order.
        final earlier = _kickoff.add(const Duration(minutes: 1));
        final later = _kickoff.add(const Duration(minutes: 9));
        final snapshot =
            computeLiveScoreAggregate(<String, Object?>{
              'zzzz-sorts-last': submitted(
                at: earlier,
                team: ScoringTeam.home,
                score: 3,
                tipper: 'first',
              ),
              'aaaa-sorts-first': submitted(
                at: later,
                team: ScoringTeam.home,
                score: 9,
                tipper: 'second',
              ),
            }).snapshot ??
            fail('Expected a live score snapshot');
        expect(snapshot['homeInterimScore'], 9);
        expect(snapshot['tipperID'], 'second');
        expect(snapshot['submittedTimeUTC'], later.toIso8601String());
      },
    );

    test('and the three kept are the three latest by time, not by key', () {
      final history = <String, Object?>{};
      for (var i = 0; i < 5; i++) {
        final at = _kickoff.add(Duration(minutes: i));
        // Later submissions get keys that sort EARLIER.
        history['key-${9 - i}'] = submitted(
          at: at,
          team: ScoringTeam.home,
          score: i,
        );
      }
      final kept = computeLiveScoreAggregate(history).kept;
      expect(kept.map((e) => e.score).toList(), [2, 3, 4]);
    });

    test(
      'two submissions at the same instant: the same one wins however they arrive',
      () {
        Map<String, Object?> entry(String tipper, int score) => submitted(
          at: _kickoff,
          team: ScoringTeam.home,
          score: score,
          tipper: tipper,
        );
        final forwards =
            computeLiveScoreAggregate(<String, Object?>{
              'a': entry('x', 1),
              'b': entry('y', 2),
            }).snapshot ??
            fail('Expected a live score snapshot');
        final backwards =
            computeLiveScoreAggregate(<String, Object?>{
              'b': entry('y', 2),
              'a': entry('x', 1),
            }).snapshot ??
            fail('Expected a live score snapshot');
        expect(forwards['homeInterimScore'], backwards['homeInterimScore']);
        expect(forwards['tipperID'], backwards['tipperID']);
      },
    );

    test(
      'the same history gives the same snapshot every time, in any order',
      () {
        final history = <String, Object?>{};
        for (var i = 0; i < 6; i++) {
          final at = _kickoff.add(Duration(seconds: 17 * i));
          final team = i.isEven ? ScoringTeam.home : ScoringTeam.away;
          history[keyFor(at, team)] = submitted(
            at: at,
            team: team,
            score: i * 3,
            tipper: 't${i % 3}',
          );
        }
        final once = computeLiveScoreAggregate(history).snapshot;
        expect(computeLiveScoreAggregate(history).snapshot, once);
        final shuffled = Map<String, Object?>.fromEntries(
          history.entries.toList()..shuffle(Random(3)),
        );
        expect(computeLiveScoreAggregate(shuffled).snapshot, once);
      },
    );
  });

  group('comparing two snapshots', () {
    Map<String, Object?> snapshot() =>
        computeLiveScoreAggregate(<String, Object?>{
          keyFor(_kickoff, ScoringTeam.home): submitted(
            at: _kickoff,
            team: ScoringTeam.home,
            score: 6,
          ),
          keyFor(
            _kickoff.add(const Duration(minutes: 1)),
            ScoringTeam.away,
          ): submitted(
            at: _kickoff.add(const Duration(minutes: 1)),
            team: ScoringTeam.away,
            score: 4,
          ),
        }).snapshot ??
        fail('Expected a live score snapshot');

    test(
      'the same snapshot, or one without the count, or with its list in another order, is no different',
      () {
        final expected = snapshot();
        expect(liveScoreDifferences(expected, expected), isEmpty);

        final uncounted = Map<String, Object?>.of(expected)
          ..remove('basedOnCount');
        expect(liveScoreDifferences(uncounted, expected), isEmpty);

        final reordered = Map<String, Object?>.of(expected)
          ..['crowdSourcedScores'] = (expected['crowdSourcedScores'] as List)
              .reversed
              .toList();
        expect(liveScoreDifferences(reordered, expected), isEmpty);
      },
    );

    test('a different score, tipper or list is named', () {
      final expected = snapshot();
      expect(
        liveScoreDifferences(
          Map<String, Object?>.of(expected)..['homeInterimScore'] = 7,
          expected,
        ),
        isNotEmpty,
      );
      expect(
        liveScoreDifferences(
          Map<String, Object?>.of(expected)..['tipperID'] = 'someone',
          expected,
        ),
        isNotEmpty,
      );
      expect(
        liveScoreDifferences(
          Map<String, Object?>.of(expected)
            ..['crowdSourcedScores'] = (expected['crowdSourcedScores'] as List)
                .sublist(1),
          expected,
        ),
        isNotEmpty,
      );
    });

    test(
      'a snapshot that says the game is complete differs from one that does not',
      () {
        final expected = snapshot();
        expect(
          liveScoreDifferences(
            Map<String, Object?>.of(expected)..['gameComplete'] = true,
            expected,
          ),
          ['gameComplete differs'],
        );
        final scores = (expected['crowdSourcedScores'] as List)
            .map((e) => Map<String, Object?>.from(e as Map))
            .toList();
        scores.first['gameComplete'] = true;
        expect(
          liveScoreDifferences(
            Map<String, Object?>.of(expected)..['crowdSourcedScores'] = scores,
            expected,
          ),
          isNotEmpty,
        );
      },
    );

    test('no snapshot at all is a difference', () {
      expect(liveScoreDifferences(null, snapshot()), ['no current snapshot']);
    });
  });

  group('a game day', () {
    test(
      'two tippers whose clocks disagree, arriving out of order, show one game',
      () {
        // Tipper a's clock runs 90 s fast and tipper b's 60 s slow, so the
        // order the entries arrive in is not the order of their times.
        final history = <String, Object?>{};
        var arrival = 0;
        void submit(String tipper, Duration at, ScoringTeam team, int score) {
          final time = _kickoff.add(at);
          history['arrival-${arrival++}'] = submitted(
            at: time,
            team: team,
            score: score,
            tipper: tipper,
          );
        }

        const minute = Duration(minutes: 1);
        submit('a', minute * 6.5, ScoringTeam.home, 6);
        submit('b', minute * 5, ScoringTeam.away, 4);
        // One submission with both teams, a moment apart.
        submit('b', minute * 7, ScoringTeam.home, 12);
        submit(
          'b',
          minute * 7 + const Duration(milliseconds: 1),
          ScoringTeam.away,
          4,
        );
        submit('a', minute * 10.5, ScoringTeam.home, 16);
        submit('b', minute * 11, ScoringTeam.away, 10);
        submit('a', minute * 14, ScoringTeam.home, 22);

        final aggregate = computeLiveScoreAggregate(history);
        final snapshot =
            aggregate.snapshot ?? fail('Expected a live score snapshot');
        expect(snapshot['homeInterimScore'], 22);
        expect(snapshot['awayInterimScore'], 10);
        expect(snapshot['tipperID'], 'a');
        expect(
          snapshot['submittedTimeUTC'],
          _kickoff.add(minute * 14).toIso8601String(),
        );
        List<int> byTeam(ScoringTeam team) => aggregate.kept
            .where((e) => e.team == team)
            .map((e) => e.score)
            .toList();
        expect(byTeam(ScoringTeam.home), [12, 16, 22], reason: 'the 6 is gone');
        expect(byTeam(ScoringTeam.away), [4, 4, 10]);
        expect(aggregate.basedOnCount, 7);
      },
    );
  });
}
