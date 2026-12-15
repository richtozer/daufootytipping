import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/services/game_stats_read_retry.dart';
import 'package:daufootytipping/services/game_stats_store.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDatabaseReference extends Mock implements DatabaseReference {}

class MockDataSnapshot extends Mock implements DataSnapshot {}

class MockDatabaseEvent extends Mock implements DatabaseEvent {}

class MockGamesViewModel extends Mock implements GamesViewModel {}

class MockTippersViewModel extends Mock implements TippersViewModel {}

void main() {
  late MockDatabaseReference database;
  late MockGamesViewModel gamesViewModel;
  late MockTippersViewModel tippersViewModel;
  late DAUComp comp;
  late Game game;
  late Tipper tipper;

  setUp(() {
    database = MockDatabaseReference();
    gamesViewModel = MockGamesViewModel();
    tippersViewModel = MockTippersViewModel();

    comp = DAUComp(
      dbkey: 'comp-1',
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );
    game = Game(
      dbkey: 'nrl-01-001',
      league: League.nrl,
      homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
      awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
      location: 'Stadium',
      startTimeUTC: DateTime.utc(2030, 1, 1, 12),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
    );
    tipper = Tipper(
      dbkey: 'tipper-1',
      authuid: 'auth-1',
      email: 'alice@example.com',
      logon: 'alice@example.com',
      name: 'Alice',
      tipperRole: TipperRole.tipper,
      compsPaidFor: <DAUComp>[comp],
    );

    when(() => database.child(any())).thenReturn(database);
    when(() => gamesViewModel.addListener(any())).thenReturn(null);
    when(() => gamesViewModel.removeListener(any())).thenReturn(null);
    when(() => tippersViewModel.initialLoadComplete).thenAnswer((_) async {});
    when(() => tippersViewModel.selectedTipper).thenReturn(tipper);
    when(() => tippersViewModel.tippers).thenReturn(<Tipper>[tipper]);
    when(() => tippersViewModel.addListener(any())).thenReturn(null);
    when(() => tippersViewModel.removeListener(any())).thenReturn(null);
  });

  test('tracks and deduplicates an in-flight game stats read', () async {
    final readStarted = Completer<void>();
    final readResult = Completer<DatabaseEvent>();
    final listenersNotified = Completer<void>();
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      database: database,
      signedIn: () => const Stream<bool>.empty(),
    );
    viewModel.addListener(() {
      if (!listenersNotified.isCompleted) {
        listenersNotified.complete();
      }
    });
    when(() => database.once()).thenAnswer((_) {
      if (!readStarted.isCompleted) {
        readStarted.complete();
      }
      return readResult.future;
    });

    expect(
      viewModel.gameStatsLoadStateFor(game),
      GameStatsLoadState.notRequested,
    );

    viewModel.getGamesStatsEntry(game, false);
    viewModel.getGamesStatsEntry(game, false);

    expect(viewModel.gameStatsLoadStateFor(game), GameStatsLoadState.loading);
    await readStarted.future;
    verify(() => database.once()).called(1);

    readResult.complete(_event(exists: false, value: null));
    await listenersNotified.future;

    expect(viewModel.gameStatsLoadStateFor(game), GameStatsLoadState.resolved);
    expect(viewModel.gameStatsEntryFor(game), isNull);

    viewModel.dispose();
  });

  test('getGamesStatsEntry swallows transient database disconnects', () async {
    final readAttempted = Completer<void>();
    final uncaughtErrors = <Object>[];
    final viewModel = StatsViewModel(
      comp,
      null,
      tippersViewModel,
      database: database,
      signedIn: () => const Stream<bool>.empty(),
      gameStatsRetry: const GameStatsReadRetry(delays: []),
    );

    when(() => database.once()).thenAnswer((_) async {
      readAttempted.complete();
      throw FirebaseException(
        plugin: 'firebase_database',
        code: 'disconnected',
        message: 'The operation had to be aborted due to a network disconnect.',
      );
    });

    await runZonedGuarded(() async {
      viewModel.getGamesStatsEntry(game, false);
      await readAttempted.future;
      await Future<void>.delayed(.zero);
    }, (error, _) => uncaughtErrors.add(error));

    expect(uncaughtErrors, isEmpty);
    expect(viewModel.gameStatsEntryFor(game), isNull);
    verify(() => database.once()).called(1);

    viewModel.dispose();
  });

  test('getGamesStatsEntry retries a transient startup disconnect', () async {
    final listenersNotified = Completer<void>();
    var protectedResourceRefreshes = 0;
    final viewModel = StatsViewModel(
      comp,
      null,
      tippersViewModel,
      database: database,
      signedIn: () => const Stream<bool>.empty(),
      gameStatsRetry: GameStatsReadRetry(
        delays: const [Duration.zero],
        refreshProtectedResourceAccess: () async {
          protectedResourceRefreshes += 1;
        },
      ),
    );
    viewModel.addListener(() {
      if (!listenersNotified.isCompleted) {
        listenersNotified.complete();
      }
    });
    var readCount = 0;

    when(() => database.once()).thenAnswer((_) async {
      readCount++;
      if (readCount == 1) {
        throw FirebaseException(
          plugin: 'firebase_database',
          code: 'disconnected',
          message:
              'The operation had to be aborted due to a network disconnect.',
        );
      }
      return _event(
        exists: true,
        value: <String, Object?>{
          'pctTipA': 0.035,
          'pctTipB': 0.772,
          'pctTipC': 0.0,
          'pctTipD': 0.193,
          'pctTipE': 0.0,
          'avgScore': 0.0,
          'avgScoreTipCount': 1,
        },
      );
    });

    viewModel.getGamesStatsEntry(game, false);
    await listenersNotified.future;

    expect(viewModel.gameStatsEntryFor(game)?.percentageTippedHome, 0.772);
    expect(protectedResourceRefreshes, 0);
    verify(() => database.once()).called(2);

    viewModel.dispose();
  });

  test(
    'getGamesStatsEntry refreshes App Check and retries permission denial',
    () async {
      final listenersNotified = Completer<void>();
      var protectedResourceRefreshes = 0;
      final viewModel = StatsViewModel(
        comp,
        null,
        tippersViewModel,
        database: database,
        signedIn: () => const Stream<bool>.empty(),
        gameStatsRetry: GameStatsReadRetry(
          delays: const [Duration.zero],
          refreshProtectedResourceAccess: () async {
            protectedResourceRefreshes += 1;
          },
        ),
      );
      viewModel.addListener(() {
        if (!listenersNotified.isCompleted) {
          listenersNotified.complete();
        }
      });
      var readCount = 0;

      when(() => database.once()).thenAnswer((_) async {
        readCount += 1;
        if (readCount == 1) {
          throw FirebaseException(
            plugin: 'firebase_database',
            code: 'permission-denied',
            message: 'App Check token rejected.',
          );
        }
        return _event(
          exists: true,
          value: <String, Object?>{
            'pctTipA': 0.035,
            'pctTipB': 0.772,
            'pctTipC': 0.0,
            'pctTipD': 0.193,
            'pctTipE': 0.0,
            'avgScore': 0.0,
            'avgScoreTipCount': 1,
          },
        );
      });

      viewModel.getGamesStatsEntry(game, false);
      await listenersNotified.future;

      expect(protectedResourceRefreshes, 1);
      expect(viewModel.gameStatsEntryFor(game)?.percentageTippedHome, 0.772);
      verify(() => database.once()).called(2);

      viewModel.dispose();
    },
  );

  test('getGamesStatsEntry retries permission denial when the App Check refresh fails', () async {
    final listenersNotified = Completer<void>();
    var protectedResourceRefreshes = 0;
    final viewModel = StatsViewModel(
      comp,
      null,
      tippersViewModel,
      database: database,
      signedIn: () => const Stream<bool>.empty(),
      gameStatsRetry: GameStatsReadRetry(
        delays: const [Duration.zero],
        refreshProtectedResourceAccess: () async {
          protectedResourceRefreshes += 1;
          throw StateError('App Check unavailable');
        },
      ),
    );
    viewModel.addListener(() {
      if (!listenersNotified.isCompleted) {
        listenersNotified.complete();
      }
    });
    var readCount = 0;

    when(() => database.once()).thenAnswer((_) async {
      readCount += 1;
      if (readCount == 1) {
        throw FirebaseException(
          plugin: 'firebase_database',
          code: 'permission-denied',
          message: 'App Check token rejected.',
        );
      }
      return _event(
        exists: true,
        value: <String, Object?>{
          'pctTipA': 0.035,
          'pctTipB': 0.772,
          'pctTipC': 0.0,
          'pctTipD': 0.193,
          'pctTipE': 0.0,
          'avgScore': 0.0,
          'avgScoreTipCount': 1,
        },
      );
    });

    viewModel.getGamesStatsEntry(game, false);
    await listenersNotified.future;

    expect(protectedResourceRefreshes, 1);
    expect(viewModel.gameStatsEntryFor(game)?.percentageTippedHome, 0.772);
    verify(() => database.once()).called(2);

    viewModel.dispose();
  });

  test(
    'getGamesStatsEntry waits each retry delay in turn, then gives up',
    () async {
      const expectedGaps = <Duration>[
        Duration(milliseconds: 50),
        Duration(milliseconds: 150),
      ];
      // Timers count whole milliseconds, so one can fire a little before the
      // stopwatch reaches the delay.
      const timerSlack = Duration(milliseconds: 5);
      final listenersNotified = Completer<void>();
      final viewModel = StatsViewModel(
        comp,
        null,
        tippersViewModel,
        database: database,
        signedIn: () => const Stream<bool>.empty(),
        gameStatsRetry: const GameStatsReadRetry(delays: expectedGaps),
      );
      viewModel.addListener(() {
        if (!listenersNotified.isCompleted) {
          listenersNotified.complete();
        }
      });
      final clock = Stopwatch()..start();
      final readTimes = <Duration>[];

      when(() => database.once()).thenAnswer((_) async {
        readTimes.add(clock.elapsed);
        throw FirebaseException(
          plugin: 'firebase_database',
          code: 'disconnected',
          message:
              'The operation had to be aborted due to a network disconnect.',
        );
      });

      viewModel.getGamesStatsEntry(game, false);
      await listenersNotified.future;

      expect(readTimes, hasLength(expectedGaps.length + 1));
      for (var retry = 0; retry < expectedGaps.length; retry++) {
        final gap = readTimes[retry + 1] - readTimes[retry];
        expect(gap, greaterThanOrEqualTo(expectedGaps[retry] - timerSlack));
      }
      expect(viewModel.gameStatsEntryFor(game), isNull);

      viewModel.dispose();
    },
  );

  test(
    'getGamesStatsEntry accepts backend finalized stats when not forced',
    () async {
      final staleZeroRead = Completer<void>();
      final completedGame = Game(
        dbkey: game.dbkey,
        league: game.league,
        homeTeam: game.homeTeam,
        awayTeam: game.awayTeam,
        location: game.location,
        startTimeUTC: DateTime.utc(2024, 4, 1, 12),
        fixtureRoundNumber: game.fixtureRoundNumber,
        fixtureMatchNumber: game.fixtureMatchNumber,
        scoring: Scoring(homeTeamScore: 20, awayTeamScore: 10),
      );
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        database: database,
        signedIn: () => const Stream<bool>.empty(),
      );

      when(() => database.once()).thenAnswer((_) async {
        staleZeroRead.complete();
        return _event(
          exists: true,
          value: <String, Object?>{
            'pctTipA': 0.0,
            'pctTipB': 0.0,
            'pctTipC': 0.0,
            'pctTipD': 0.0,
            'pctTipE': 0.0,
            'avgScore': 0.0,
            'avgScoreTipCount': 1,
          },
        );
      });

      viewModel.getGamesStatsEntry(completedGame, false);

      await staleZeroRead.future;
      await Future<void>.delayed(.zero);

      expect(viewModel.gameStatsEntryFor(completedGame)?.averagePoints, 0.0);
      verifyNever(() => database.runTransaction(any()));

      viewModel.dispose();
    },
  );

  test('getGamesStatsEntry trusts finalized stats while tipper count is unavailable', () async {
    final readAttempted = Completer<void>();
    final listenersNotified = Completer<void>();
    final completedGame = Game(
      dbkey: 'afl-10-082',
      league: League.afl,
      homeTeam: Team(
        dbkey: 'afl-Brisbane Lions',
        name: 'Lions',
        league: League.afl,
      ),
      awayTeam: Team(
        dbkey: 'afl-Geelong Cats',
        name: 'Cats',
        league: League.afl,
      ),
      location: 'Gabba',
      startTimeUTC: DateTime.utc(2026, 5, 14, 9, 30),
      fixtureRoundNumber: 10,
      fixtureMatchNumber: 82,
      scoring: Scoring(homeTeamScore: 76, awayTeamScore: 117),
    );
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      database: database,
      signedIn: () => const Stream<bool>.empty(),
    );
    viewModel.addListener(() {
      if (!listenersNotified.isCompleted) {
        listenersNotified.complete();
      }
    });

    when(() => tippersViewModel.tippers).thenReturn(<Tipper>[]);
    when(() => database.once()).thenAnswer((_) async {
      readAttempted.complete();
      return _event(
        exists: true,
        value: <String, Object?>{
          'pctTipA': 0.018,
          'pctTipB': 0.895,
          'pctTipC': 0.0,
          'pctTipD': 0.088,
          'pctTipE': 0.0,
          'avgScore': 0.0,
          'avgScoreTipCount': 57,
        },
      );
    });

    viewModel.getGamesStatsEntry(completedGame, false);

    await readAttempted.future;
    await listenersNotified.future;

    expect(viewModel.gameStatsEntryFor(completedGame)?.averagePoints, 0.0);
    expect(
      viewModel.gameStatsEntryFor(completedGame)?.averagePointsTipCount,
      57,
    );
    verifyNever(() => database.runTransaction(any()));

    viewModel.dispose();
  });

  test('getGamesStatsEntry does not remove listener-loaded stats after a missing passive read', () async {
    final readStarted = Completer<void>();
    final completeRead = Completer<DatabaseEvent>();
    final completedGame = Game(
      dbkey: game.dbkey,
      league: game.league,
      homeTeam: game.homeTeam,
      awayTeam: game.awayTeam,
      location: game.location,
      startTimeUTC: DateTime.utc(2024, 4, 1, 12),
      fixtureRoundNumber: game.fixtureRoundNumber,
      fixtureMatchNumber: game.fixtureMatchNumber,
      scoring: Scoring(homeTeamScore: 20, awayTeamScore: 10),
    );
    final stream = _stubPaidGameStatsStream(database);
    addTearDown(stream.controller.close);
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      database: database,
      signedIn: () => Stream.value(true),
    );
    await stream.listening.future;

    when(() => database.once()).thenAnswer((_) async {
      readStarted.complete();
      return completeRead.future;
    });

    viewModel.getGamesStatsEntry(completedGame, false);

    await readStarted.future;
    final seeded = Completer<void>();
    void onSeeded() {
      if (viewModel.gameStatsEntryFor(completedGame) != null &&
          !seeded.isCompleted) {
        seeded.complete();
      }
    }

    viewModel.addListener(onSeeded);
    stream.controller.add(
      _event(
        exists: true,
        value: <String, Object?>{
          completedGame.dbkey: <String, Object?>{
            'pctTipA': 0.0,
            'pctTipB': 1.0,
            'pctTipC': 0.0,
            'pctTipD': 0.0,
            'pctTipE': 0.0,
            'avgScore': 1.25,
            'avgScoreTipCount': 1,
          },
        },
      ),
    );
    await seeded.future;
    viewModel.removeListener(onSeeded);
    completeRead.complete(_event(exists: false, value: null));
    await Future<void>.delayed(.zero);

    expect(viewModel.gameStatsEntryFor(completedGame)?.averagePoints, 1.25);
    verifyNever(() => database.runTransaction(any()));

    viewModel.dispose();
  });

  test(
    'getGamesStatsEntry forceUpdate re-reads backend stats and replaces cache',
    () async {
      final readAttempted = Completer<void>();
      final listenersNotified = Completer<void>();
      final stream = _stubPaidGameStatsStream(database);
      addTearDown(stream.controller.close);
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await stream.listening.future;

      final seeded = Completer<void>();
      void onSeeded() {
        if (viewModel.gameStatsEntryFor(game) != null && !seeded.isCompleted) {
          seeded.complete();
        }
      }

      viewModel.addListener(onSeeded);
      stream.controller.add(
        _event(
          exists: true,
          value: <String, Object?>{
            game.dbkey: <String, Object?>{
              'pctTipA': 0.0,
              'pctTipB': 1.0,
              'pctTipC': 0.0,
              'pctTipD': 0.0,
              'pctTipE': 0.0,
              'avgScore': 1.0,
              'avgScoreTipCount': 1,
            },
          },
        ),
      );
      await seeded.future;
      viewModel.removeListener(onSeeded);

      viewModel.addListener(() {
        if (!listenersNotified.isCompleted) {
          listenersNotified.complete();
        }
      });

      when(() => database.once()).thenAnswer((_) async {
        readAttempted.complete();
        return _event(
          exists: true,
          value: <String, Object?>{
            'pctTipA': 0.0,
            'pctTipB': 1.0,
            'pctTipC': 0.0,
            'pctTipD': 0.0,
            'pctTipE': 0.0,
            'avgScore': 2.0,
            'avgScoreTipCount': 2,
          },
        );
      });

      viewModel.getGamesStatsEntry(game, true);

      await readAttempted.future;
      await listenersNotified.future;

      expect(viewModel.gameStatsEntryFor(game)?.averagePoints, 2.0);
      expect(viewModel.gameStatsEntryFor(game)?.averagePointsTipCount, 2);
      verify(() => database.once()).called(1);
      verifyNever(() => database.runTransaction(any()));

      viewModel.dispose();
    },
  );

  test(
    'getGamesStatsEntry trusts finalized stats with a matching tip count',
    () async {
      final readAttempted = Completer<void>();
      final listenersNotified = Completer<void>();
      final completedGame = Game(
        dbkey: game.dbkey,
        league: game.league,
        homeTeam: game.homeTeam,
        awayTeam: game.awayTeam,
        location: game.location,
        startTimeUTC: DateTime.utc(2024, 4, 1, 12),
        fixtureRoundNumber: game.fixtureRoundNumber,
        fixtureMatchNumber: game.fixtureMatchNumber,
        scoring: Scoring(homeTeamScore: 20, awayTeamScore: 10),
      );
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        database: database,
        signedIn: () => const Stream<bool>.empty(),
      );
      viewModel.addListener(() {
        if (!listenersNotified.isCompleted) {
          listenersNotified.complete();
        }
      });

      when(() => database.once()).thenAnswer((_) async {
        readAttempted.complete();
        return _event(
          exists: true,
          value: <String, Object?>{
            'pctTipA': 0.0,
            'pctTipB': 0.0,
            'pctTipC': 0.0,
            'pctTipD': 1.0,
            'pctTipE': 0.0,
            'avgScore': 0.0,
            'avgScoreTipCount': 1,
          },
        );
      });

      viewModel.getGamesStatsEntry(completedGame, false);

      await readAttempted.future;
      await listenersNotified.future;

      expect(viewModel.gameStatsEntryFor(completedGame)?.averagePoints, 0.0);
      verifyNever(() => database.runTransaction(any()));

      viewModel.dispose();
    },
  );

  test('getGamesStatsEntry repairs an incomplete cached entry', () async {
    final stream = _stubPaidGameStatsStream(database);
    addTearDown(stream.controller.close);
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      database: database,
      signedIn: () => Stream.value(true),
    );
    await stream.listening.future;

    final seeded = Completer<void>();
    void onSeeded() {
      if (viewModel.gameStatsEntryFor(game) != null && !seeded.isCompleted) {
        seeded.complete();
      }
    }

    viewModel.addListener(onSeeded);
    stream.controller.add(
      _event(
        exists: true,
        value: <String, Object?>{
          game.dbkey: <String, Object?>{'avgScore': 0.0},
        },
      ),
    );
    await seeded.future;
    viewModel.removeListener(onSeeded);

    when(() => database.once()).thenAnswer(
      (_) async => _event(
        exists: true,
        value: <String, Object?>{
          'pctTipA': 0.035,
          'pctTipB': 0.772,
          'pctTipC': 0.0,
          'pctTipD': 0.193,
          'pctTipE': 0.0,
          'avgScore': 1.25,
          'avgScoreTipCount': 57,
        },
      ),
    );
    final listenersNotified = Completer<void>();
    viewModel.addListener(() {
      if (!listenersNotified.isCompleted) {
        listenersNotified.complete();
      }
    });

    viewModel.getGamesStatsEntry(game, false);
    await listenersNotified.future;
    final repaired = viewModel.gameStatsEntryFor(game);

    expect(repaired?.hasCompleteStats, isTrue);
    expect(repaired?.percentageTippedHome, 0.772);
    expect(repaired?.averagePoints, 1.25);
    expect(viewModel.gameStatsEntryFor(game), same(repaired));
    verify(() => database.once()).called(1);

    viewModel.dispose();
  });

  test('reads the game\'s own stats while the cohort is listened to', () async {
    // On iOS, get() on a child of a listened path answered with the whole
    // parent; a listener on the child itself saw the right record.
    const gameStats = <String, Object?>{
      'pctTipA': 0.035,
      'pctTipB': 0.772,
      'pctTipC': 0.0,
      'pctTipD': 0.193,
      'pctTipE': 0.0,
      'avgScore': 0.0,
      'avgScoreTipCount': 1,
    };
    final listenersNotified = Completer<void>();
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      database: database,
      signedIn: () => const Stream<bool>.empty(),
    );
    viewModel.addListener(() {
      if (!listenersNotified.isCompleted) {
        listenersNotified.complete();
      }
    });
    when(() => database.key).thenReturn(game.dbkey);
    final wholeCohort = _snapshot(
      exists: true,
      value: <String, Object?>{game.dbkey: gameStats, 'nrl-01-002': gameStats},
    );
    when(() => wholeCohort.key).thenReturn('paid');
    when(() => database.get()).thenAnswer((_) async => wholeCohort);
    final ownStats = _snapshot(exists: true, value: gameStats);
    when(() => ownStats.key).thenReturn(game.dbkey);
    final event = MockDatabaseEvent();
    when(() => event.snapshot).thenReturn(ownStats);
    when(() => database.once()).thenAnswer((_) async => event);

    viewModel.getGamesStatsEntry(game, false);
    await listenersNotified.future;

    expect(viewModel.gameStatsEntryFor(game)?.percentageTippedHome, 0.772);

    viewModel.dispose();
  });
}

MockDataSnapshot _snapshot({required bool exists, required Object? value}) {
  final snapshot = MockDataSnapshot();
  when(() => snapshot.exists).thenReturn(exists);
  when(() => snapshot.value).thenReturn(value);
  return snapshot;
}

MockDatabaseEvent _event({required bool exists, required Object? value}) {
  final event = MockDatabaseEvent();
  final snapshot = _snapshot(exists: exists, value: value);
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

({StreamController<DatabaseEvent> controller, Completer<void> listening})
_stubPaidGameStatsStream(MockDatabaseReference database) {
  final statsRef = MockDatabaseReference();
  final compRef = MockDatabaseReference();
  final roundStatsRef = MockDatabaseReference();
  final liveScoresRef = MockDatabaseReference();
  final gameStatsRef = MockDatabaseReference();
  final paidRef = MockDatabaseReference();
  final listening = Completer<void>();
  final controller = StreamController<DatabaseEvent>.broadcast(
    onListen: () {
      if (!listening.isCompleted) {
        listening.complete();
      }
    },
  );

  when(() => database.child(p.statsPathRoot)).thenReturn(statsRef);
  when(() => statsRef.child('comp-1')).thenReturn(compRef);
  when(() => compRef.child(p.roundStatsBackendRoot)).thenReturn(roundStatsRef);
  when(() => compRef.child(p.liveScoresBackendRoot)).thenReturn(liveScoresRef);
  when(() => compRef.child(p.gameStatsBackendRoot)).thenReturn(gameStatsRef);
  when(() => gameStatsRef.child('paid')).thenReturn(paidRef);
  when(() => paidRef.child(any())).thenReturn(database);
  when(() => roundStatsRef.onValue).thenAnswer((_) => const Stream.empty());
  when(() => liveScoresRef.onValue).thenAnswer((_) => const Stream.empty());
  when(() => paidRef.onValue).thenAnswer((_) => controller.stream);

  return (controller: controller, listening: listening);
}
