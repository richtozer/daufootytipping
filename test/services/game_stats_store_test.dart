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

Map<String, Object?> _completeStatsJson({double avg = 1.5}) => {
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
  late _MockDatabaseReference statsRef;
  late _MockDatabaseReference compRef;
  late _MockDatabaseReference gameStatsRef;
  late _MockDatabaseReference paidRef;
  late _MockDatabaseReference freeRef;
  late _MockDatabaseReference paidGameRef;
  late _MockDatabaseReference freeGameRef;
  late StreamController<DatabaseEvent> paidEvents;
  late StreamController<DatabaseEvent> freeEvents;
  late Game game;
  late int notifyCount;
  late int refreshCount;
  late GameStatsStore store;

  setUp(() {
    db = _MockDatabaseReference();
    statsRef = _MockDatabaseReference();
    compRef = _MockDatabaseReference();
    gameStatsRef = _MockDatabaseReference();
    paidRef = _MockDatabaseReference();
    freeRef = _MockDatabaseReference();
    paidGameRef = _MockDatabaseReference();
    freeGameRef = _MockDatabaseReference();
    paidEvents = StreamController.broadcast();
    freeEvents = StreamController.broadcast();
    game = _buildGame('nrl-01-001');
    notifyCount = 0;
    refreshCount = 0;

    when(() => db.child(p.statsPathRoot)).thenReturn(statsRef);
    when(() => statsRef.child('comp-1')).thenReturn(compRef);
    when(() => compRef.child(p.gameStatsBackendRoot)).thenReturn(gameStatsRef);
    when(() => gameStatsRef.child('paid')).thenReturn(paidRef);
    when(() => gameStatsRef.child('free')).thenReturn(freeRef);
    when(() => paidRef.child('nrl-01-001')).thenReturn(paidGameRef);
    when(() => freeRef.child('nrl-01-001')).thenReturn(freeGameRef);
    when(() => paidGameRef.key).thenReturn('nrl-01-001');
    when(() => freeGameRef.key).thenReturn('nrl-01-001');
    when(() => paidRef.onValue).thenAnswer((_) => paidEvents.stream);
    when(() => freeRef.onValue).thenAnswer((_) => freeEvents.stream);

    store = GameStatsStore(
      database: db,
      compDbKey: 'comp-1',
      initialCohort: StatsCohort.paid,
      signedIn: () => Stream.value(true),
      retry: GameStatsReadRetry(
        delays: const [Duration.zero],
        refreshProtectedResourceAccess: () async {
          refreshCount++;
        },
      ),
      onChanged: () => notifyCount++,
    );
  });

  tearDown(() async {
    store.dispose();
    await paidEvents.close();
    await freeEvents.close();
  });

  test(
    'stream stores complete entries and ignores partial downgrades',
    () async {
      await store.setCohort(StatsCohort.paid);
      await _pump();

      paidEvents.add(
        _event(
          exists: true,
          value: <String, Object?>{'nrl-01-001': _completeStatsJson()},
        ),
      );
      await _pump();

      expect(store.entryFor(game)?.averagePoints, 1.5);
      expect(notifyCount, 1);

      paidEvents.add(
        _event(
          exists: true,
          value: <String, Object?>{
            'nrl-01-001': <String, Object?>{'avgScore': 0.0},
          },
        ),
      );
      await _pump();

      expect(store.entryFor(game)?.averagePoints, 1.5);
      expect(notifyCount, 1);
    },
  );

  test('setCohort subscribes to the cohort stream, skips redundant calls, and switches cleanly', () async {
    await store.setCohort(StatsCohort.paid);
    await _pump();
    expect(paidEvents.hasListener, isTrue);
    expect(freeEvents.hasListener, isFalse);
    expect(notifyCount, 0);

    paidEvents.add(
      _event(
        exists: true,
        value: <String, Object?>{'nrl-01-001': _completeStatsJson()},
      ),
    );
    await _pump();
    expect(store.entryFor(game)?.averagePoints, 1.5);
    expect(notifyCount, 1);

    // Re-selecting the active cohort does not resubscribe or clear cache.
    await store.setCohort(StatsCohort.paid);
    await _pump();
    expect(paidEvents.hasListener, isTrue);
    expect(store.entryFor(game)?.averagePoints, 1.5);
    expect(notifyCount, 1);

    // Switching cohort cancels the old stream, clears cache, and notifies.
    await store.setCohort(StatsCohort.free);
    await _pump();
    expect(paidEvents.hasListener, isFalse);
    expect(freeEvents.hasListener, isTrue);
    expect(store.entries, isEmpty);
    expect(notifyCount, 2);

    freeEvents.add(
      _event(
        exists: true,
        value: <String, Object?>{'nrl-01-001': _completeStatsJson(avg: 2.0)},
      ),
    );
    await _pump();
    expect(store.entryFor(game)?.averagePoints, 2.0);
    expect(notifyCount, 3);
  });

  test('setCohort pauses stream on sign-out and reopens on sign-in', () async {
    final auth = StreamController<bool>.broadcast();
    final authStore = GameStatsStore(
      database: db,
      compDbKey: 'comp-1',
      initialCohort: StatsCohort.free,
      signedIn: () => auth.stream,
      retry: const GameStatsReadRetry(delays: []),
      onChanged: () => notifyCount++,
    );

    await authStore.setCohort(StatsCohort.free);
    await _pump();
    expect(freeEvents.hasListener, isFalse);

    auth.add(true);
    await _pump();
    expect(freeEvents.hasListener, isTrue);

    auth.add(false);
    await _pump();
    expect(freeEvents.hasListener, isFalse);

    auth.add(true);
    await _pump();
    expect(freeEvents.hasListener, isTrue);

    authStore.dispose();
    await _pump();
    expect(freeEvents.hasListener, isFalse);
    await auth.close();
  });

  test(
    'requestEntry deduplicates in-flight reads and updates loadState',
    () async {
      final readResult = Completer<DatabaseEvent>();
      when(() => paidGameRef.once()).thenAnswer((_) => readResult.future);

      expect(store.loadStateFor(game), GameStatsLoadState.notRequested);

      store.requestEntry(game, false);
      store.requestEntry(game, false);

      expect(store.loadStateFor(game), GameStatsLoadState.loading);
      await Future<void>.delayed(.zero);
      verify(() => paidGameRef.once()).called(1);

      readResult.complete(
        _event(exists: true, value: _completeStatsJson(avg: 2.25)),
      );
      await Future<void>.delayed(.zero);

      expect(store.loadStateFor(game), GameStatsLoadState.resolved);
      expect(store.entryFor(game)?.averagePoints, 2.25);
      expect(notifyCount, 1);
    },
  );

  test('requestEntry ignores an in-flight read if cohort changes before completion', () async {
    final readResult = Completer<DatabaseEvent>();
    when(() => paidGameRef.once()).thenAnswer((_) => readResult.future);

    store.requestEntry(game, false);
    expect(store.loadStateFor(game), GameStatsLoadState.loading);
    await _pump();

    await store.setCohort(StatsCohort.free);
    expect(store.loadStateFor(game), GameStatsLoadState.notRequested);

    readResult.complete(
      _event(exists: true, value: _completeStatsJson(avg: 2.25)),
    );
    await _pump();

    expect(store.entryFor(game), isNull);
    expect(store.loadStateFor(game), GameStatsLoadState.notRequested);
  });

  test(
    'loadEntry refreshes App Check on permission-denied and retries',
    () async {
      var attempts = 0;
      when(() => paidGameRef.once()).thenAnswer((_) async {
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
    when(() => paidGameRef.once()).thenThrow(StateError('unexpected'));

    await expectLater(store.loadEntry(game, false), throwsStateError);
  });

  test('clear removes cached entries and load states', () async {
    await store.setCohort(StatsCohort.paid);
    await _pump();
    paidEvents.add(
      _event(
        exists: true,
        value: <String, Object?>{'nrl-01-001': _completeStatsJson()},
      ),
    );
    await _pump();
    store.clear();

    expect(store.entries, isEmpty);
    expect(store.loadStateFor(game), GameStatsLoadState.notRequested);
  });
}

Future<void> _pump() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(.zero);
  }
}
