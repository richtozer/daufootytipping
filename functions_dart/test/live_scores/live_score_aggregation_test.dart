import 'dart:async';

import 'package:dart_functions/live_scores/live_score_aggregation.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';
import 'package:test/test.dart';

import '../support/emulator.dart';
import '../support/http_faults.dart';

const String _comp = 'c1';
const String _game = 'nrl-01-001';
final DateTime _kickoff = DateTime.utc(2027, 3, 7, 2, 30);

String _livePath() => '/Stats/$_comp/${paths.liveScoresBackendRoot}/$_game';

String _key(DateTime at, ScoringTeam team) =>
    '${at.microsecondsSinceEpoch}-${team.name}';

CrowdSourcedScore _score(
  int minute,
  ScoringTeam team,
  int score, {
  String tipper = 'tipperA',
}) => CrowdSourcedScore(
  _kickoff.add(Duration(minutes: minute)),
  team,
  tipper,
  score,
  false,
);

void main() {
  final skip = emulatorSkipReason;

  group('the live-score aggregator', () {
    late final recording = openWrappedEmulatorDatabase(
      wrap: RecordRequests.new,
    );
    late final RestDatabase db = recording.$1;
    late final RecordRequests recorder = recording.$2;
    var log = <String>[];

    setUp(() async {
      await clearEmulatorDatabase(db);
      recorder.requests.clear();
      log = <String>[];
    });

    Future<void> putHistory(List<CrowdSourcedScore> scores) async {
      for (final score in scores) {
        await db
            .ref(
              '${_livePath()}/history/${_key(score.submittedTimeUTC, score.scoreTeam)}',
            )
            .set(<String, Object?>{
              'tipperID': score.tipperID,
              'scoreTeam': score.scoreTeam.name,
              'interimScore': score.interimScore,
              't': score.submittedTimeUTC.millisecondsSinceEpoch,
            });
      }
    }

    Future<Map?> currentNow() async =>
        (await db.ref('${_livePath()}/current').once()).value as Map?;

    Future<AggregationOutcome> run([Future<void> Function()? beforeWrite]) =>
        runLiveScoreAggregation(
          database: db,
          compKey: _comp,
          gameKey: _game,
          log: log.add,
          beforeWrite: beforeWrite,
        );

    int writesToCurrent() => recorder.requests
        .where((r) => r.method != 'GET' && r.path.endsWith('/current.json'))
        .length;

    final threeScores = <CrowdSourcedScore>[
      _score(1, ScoringTeam.home, 6),
      _score(2, ScoringTeam.away, 4, tipper: 'tipperB'),
      _score(3, ScoringTeam.home, 12, tipper: 'tipperC'),
    ];

    group('writing current', () {
      test('writes the snapshot, with the count of history it saw', () async {
        await putHistory(threeScores);
        final result = await run();
        expect(result, AggregationOutcome.written);
        final current = await currentNow();
        expect(
          (current ?? fail('No current score aggregate'))['homeInterimScore'],
          12,
        );
        expect(current['awayInterimScore'], 4);
        expect(current['tipperID'], 'tipperC');
        expect(current['basedOnCount'], 3);
        expect((current['crowdSourcedScores'] as List), hasLength(3));
      }, skip: skip);

      test(
        'does not rewrite a snapshot that already shows the game: a rewrite would only rescore',
        () async {
          await putHistory(threeScores);
          await run();
          recorder.requests.clear();

          final again = await run();
          expect(again, AggregationOutcome.unchanged);
          expect(writesToCurrent(), 0);
        },
        skip: skip,
      );

      test('does not let an older computation undo a newer one', () async {
        await putHistory(threeScores);
        // A slow run has read three entries and is about to write...
        final release = Completer<void>();
        final slow = run(() => release.future);
        await Future<void>.delayed(const Duration(milliseconds: 100));

        // ...while history grows and a newer run writes first.
        await putHistory(<CrowdSourcedScore>[_score(4, ScoringTeam.away, 10)]);
        final newer = await run();
        expect(newer, AggregationOutcome.written);
        expect((await currentNow())?['basedOnCount'], 4);

        release.complete();
        final late = await slow;
        expect(late, AggregationOutcome.unchanged);
        final current = await currentNow();
        expect(
          (current ?? fail('No current score aggregate'))['basedOnCount'],
          4,
          reason: 'the newer snapshot stands',
        );
        expect(current['awayInterimScore'], 10);
      }, skip: skip);

      test(
        'duplicated, shuffled and simultaneous runs agree, and one of them writes',
        () async {
          await putHistory(threeScores);
          final results = await Future.wait(<Future<AggregationOutcome>>[
            run(),
            run(),
            run(),
          ]);
          expect(
            results.where((r) => r == AggregationOutcome.written),
            isNotEmpty,
          );
          final current = await currentNow();
          expect(
            (current ?? fail('No current score aggregate'))['homeInterimScore'],
            12,
          );
          expect(current['basedOnCount'], 3);
          expect(await run(), AggregationOutcome.unchanged);
        },
        skip: skip,
      );
    });

    group('an official score', () {
      Future<void> official() => db.ref('/DAUCompsGames/$_comp/$_game').set(
        <String, Object?>{'HomeTeamScore': 20, 'AwayTeamScore': 14},
      );

      test('overrides all of it: nothing is written', () async {
        await putHistory(threeScores);
        await official();
        recorder.requests.clear();
        expect(await run(), AggregationOutcome.skippedOfficial);
        expect(writesToCurrent(), 0);
        expect(await currentNow(), isNull);
      }, skip: skip);

      test('one team\'s score alone is not an official result', () async {
        await putHistory(threeScores);
        await db.ref('/DAUCompsGames/$_comp/$_game').set(<String, Object?>{
          'HomeTeamScore': 20,
        });
        expect(await run(), AggregationOutcome.written);
      }, skip: skip);

      test(
        'arriving while the snapshot is being written: the snapshot is removed again',
        () async {
          await putHistory(threeScores);
          final result = await run(official);
          expect(result, AggregationOutcome.clearedForOfficial);
          expect(
            await currentNow(),
            isNull,
            reason: 'no stale snapshot for a finished game',
          );
        },
        skip: skip,
      );
    });

    test('a game with nothing in its history has nothing to do', () async {
      final result = await run();
      expect(result, AggregationOutcome.nothingToDo);
      expect(await currentNow(), isNull);
    }, skip: skip);

    test('something that is not a key is refused', () async {
      await expectLater(
        runLiveScoreAggregation(
          database: db,
          compKey: 'c1/../x',
          gameKey: _game,
          log: log.add,
        ),
        throwsArgumentError,
      );
    }, skip: skip);
  });
}
