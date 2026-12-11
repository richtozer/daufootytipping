import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/services/game_stats_read_retry.dart';
import 'package:daufootytipping/services/game_stats_store.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockDatabaseReference extends Mock implements DatabaseReference {}

class _MockDatabaseEvent extends Mock implements DatabaseEvent {}

class _MockDataSnapshot extends Mock implements DataSnapshot {}

Game _buildGame(String dbKey) => Game(
  dbkey: dbKey,
  league: League.nrl,
  homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
  awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
  location: 'Stadium',
  startTimeUTC: DateTime.utc(2026, 3, 26, 9),
  fixtureRoundNumber: 1,
  fixtureMatchNumber: 1,
);

Map<String, Object?> _completeStatsJson({double avg = 1.5}) =>
    <String, Object?>{
      'pctTipA': 0.1,
      'pctTipB': 0.6,
      'pctTipC': 0.0,
      'pctTipD': 0.3,
      'pctTipE': 0.0,
      'avgScore': avg,
      'avgScoreTipCount': 10,
    };

DatabaseEvent _event({required bool exists, required Object value}) {
  final snapshot = _MockDataSnapshot();
  final event = _MockDatabaseEvent();
  when(() => snapshot.exists).thenReturn(exists);
  when(() => snapshot.value).thenReturn(value);
  when(() => snapshot.key).thenReturn('nrl-01-001');
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

void main() {
  late _MockDatabaseReference db;
  late Game game;
  late int notifyCount;
  late int refreshCount;
  late GameStatsStore store;

  setUp(() {
    db = _MockDatabaseReference();
    game = _buildGame('nrl-01-001');
    notifyCount = 0;
    refreshCount = 0;

    when(() => db.child(any())).thenReturn(db);
    when(() => db.key).thenReturn('nrl-01-001');

    store = GameStatsStore(
      database: db,
      compDbKey: () => 'comp-1',
      retry: GameStatsReadRetry(
        delays: const [Duration.zero],
        refreshProtectedResourceAccess: () async {
          refreshCount++;
        },
      ),
      resolveSubKey: () async => 'paid',
      onNotify: () => notifyCount++,
    );
  });

  test(
    'handleEvent stores complete entries and ignores partial downgrades',
    () async {
      await store.handleEvent(
        _event(
          exists: true,
          value: <String, Object?>{'nrl-01-001': _completeStatsJson()},
        ),
      );

      expect(store.entryFor(game)?.averagePoints, 1.5);
      expect(notifyCount, 1);

      await store.handleEvent(
        _event(
          exists: true,
          value: <String, Object?>{
            'nrl-01-001': <String, Object?>{'avgScore': 0.0},
          },
        ),
      );

      expect(store.entryFor(game)?.averagePoints, 1.5);
      expect(notifyCount, 1);
    },
  );

  test(
    'requestEntry deduplicates in-flight reads and updates loadState',
    () async {
      final readResult = Completer<DatabaseEvent>();
      when(() => db.once()).thenAnswer((_) => readResult.future);

      expect(store.loadStateFor(game), GameStatsLoadState.notRequested);

      store.requestEntry(game, false);
      store.requestEntry(game, false);

      expect(store.loadStateFor(game), GameStatsLoadState.loading);
      await Future<void>.delayed(Duration.zero);
      verify(() => db.once()).called(1);

      readResult.complete(
        _event(exists: true, value: _completeStatsJson(avg: 2.25)),
      );
      await Future<void>.delayed(Duration.zero);

      expect(store.loadStateFor(game), GameStatsLoadState.resolved);
      expect(store.entryFor(game)?.averagePoints, 2.25);
      expect(notifyCount, 1);
    },
  );

  test(
    'loadEntry refreshes App Check on permission-denied and retries',
    () async {
      var attempts = 0;
      when(() => db.once()).thenAnswer((_) async {
        attempts++;
        if (attempts == 1) {
          throw FirebaseException(
            plugin: 'firebase_database',
            code: 'permission-denied',
          );
        }
        return _event(exists: true, value: _completeStatsJson(avg: 3.0));
      });

      final loaded = await store.loadEntry(game, false);

      expect(refreshCount, 1);
      expect(loaded?.averagePoints, 3.0);
      verify(() => db.child(p.statsPathRoot)).called(2);
    },
  );

  test('loadEntry rethrows non-retryable errors', () async {
    when(() => db.once()).thenThrow(StateError('unexpected'));

    await expectLater(store.loadEntry(game, false), throwsStateError);
  });

  test('clear removes cached entries and load states', () async {
    await store.handleEvent(
      _event(
        exists: true,
        value: <String, Object?>{'nrl-01-001': _completeStatsJson()},
      ),
    );
    store.clear();

    expect(store.entries, isEmpty);
    expect(store.loadStateFor(game), GameStatsLoadState.notRequested);
  });
}
