import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/crowdsourcedscore.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/services/live_scores_controller.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockDatabaseReference extends Mock implements DatabaseReference {}

class _MockDatabaseEvent extends Mock implements DatabaseEvent {}

class _MockDataSnapshot extends Mock implements DataSnapshot {}

class _MockGamesViewModel extends Mock implements GamesViewModel {}

Game _buildGame({required String dbKey, int? homeScore, int? awayScore}) {
  return Game(
    dbkey: dbKey,
    league: League.nrl,
    homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
    awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
    location: 'Stadium',
    startTimeUTC: DateTime.utc(2026, 3, 26, 9),
    fixtureRoundNumber: 4,
    fixtureMatchNumber: 25,
    scoring: Scoring(homeTeamScore: homeScore, awayTeamScore: awayScore),
  );
}

Map<String, Object?> _liveScoreJson(int homeScore, int awayScore) {
  return {
    'current': <String, Object?>{
      'homeInterimScore': homeScore,
      'awayInterimScore': awayScore,
      'submittedTimeUTC': '2026-03-26T09:11:40.848486Z',
      'tipperID': 'tipper-1',
      'gameComplete': false,
      'crowdSourcedScores': <Map<String, Object?>>[
        <String, Object?>{
          'gameComplete': false,
          'interimScore': homeScore,
          'scoreTeam': 'home',
          'submittedTimeUTC': '2026-03-26T09:11:40.848427Z',
          'tipperID': 'tipper-1',
        },
        <String, Object?>{
          'gameComplete': false,
          'interimScore': awayScore,
          'scoreTeam': 'away',
          'submittedTimeUTC': '2026-03-26T09:11:40.848486Z',
          'tipperID': 'tipper-1',
        },
      ],
    },
  };
}

DatabaseEvent _event({required bool exists, required Object? value}) {
  final snapshot = _MockDataSnapshot();
  final event = _MockDatabaseEvent();
  when(() => snapshot.exists).thenReturn(exists);
  when(() => snapshot.value).thenReturn(value);
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

void main() {
  late _MockDatabaseReference rootDb;
  late _MockDatabaseReference statsRef;
  late _MockDatabaseReference compRef;
  late _MockDatabaseReference liveScoresRef;
  late _MockGamesViewModel gamesViewModel;
  late StreamController<DatabaseEvent> liveScoresEvents;
  late VoidCallback gamesListener;
  late LiveScoresController controller;
  late int notifyCount;
  late Game activeGame;
  late Game officialGame;
  late Tipper alice;

  setUp(() {
    rootDb = _MockDatabaseReference();
    statsRef = _MockDatabaseReference();
    compRef = _MockDatabaseReference();
    liveScoresRef = _MockDatabaseReference();
    gamesViewModel = _MockGamesViewModel();
    liveScoresEvents = StreamController.broadcast();
    notifyCount = 0;

    activeGame = _buildGame(dbKey: 'nrl-04-025');
    officialGame = _buildGame(
      dbKey: 'nrl-04-026',
      homeScore: 22,
      awayScore: 10,
    );
    alice = Tipper(
      dbkey: 'tipper-1',
      authuid: 'auth-1',
      email: 'alice@example.com',
      logon: 'alice@example.com',
      name: 'Alice',
      tipperRole: TipperRole.tipper,
      compsPaidFor: const [],
    );

    when(() => rootDb.child(p.statsPathRoot)).thenReturn(statsRef);
    when(() => statsRef.child('comp-1')).thenReturn(compRef);
    when(() => compRef.child(p.liveScoresBackendRoot))
        .thenReturn(liveScoresRef);
    when(() => liveScoresRef.onValue)
        .thenAnswer((_) => liveScoresEvents.stream);
    when(() => liveScoresRef.update(any())).thenAnswer((_) async {});
    when(() => gamesViewModel.addListener(any())).thenAnswer((invocation) {
      gamesListener = invocation.positionalArguments.single as VoidCallback;
    });
    when(() => gamesViewModel.removeListener(any())).thenReturn(null);
    when(() => gamesViewModel.findGame(any())).thenAnswer((invocation) async {
      switch (invocation.positionalArguments.single as String) {
        case 'nrl-04-025':
          return activeGame;
        case 'nrl-04-026':
          return officialGame;
        default:
          return null;
      }
    });

    controller = LiveScoresController(
      database: rootDb,
      compDbKey: 'comp-1',
      signedIn: () => Stream.value(true),
      gamesViewModel: gamesViewModel,
      onChanged: () => notifyCount++,
    );
  });

  tearDown(() async {
    controller.dispose();
    await liveScoresEvents.close();
  });

  test('ignores live scores for games with official fixture scores', () async {
    controller.start();
    await _pump();
    liveScoresEvents.add(
      _event(
        exists: true,
        value: <String, Object?>{
          'nrl-04-025': _liveScoreJson(14, 8),
          'nrl-04-026': _liveScoreJson(99, 99),
        },
      ),
    );
    await _pump();

    expect(controller.hasLiveScoresInUse, isTrue);
    expect(controller.gamesWithLiveScores, <Game>[activeGame]);
    expect(officialGame.scoring?.crowdSourcedScores, isNull);
    expect(activeGame.scoring?.currentScore(ScoringTeam.home), 14);
    expect(notifyCount, 1);
    verify(() => gamesViewModel.liveScoresUpdated()).called(1);
  });

  test('clears live scores when a subsequent snapshot removes them', () async {
    controller.start();
    await _pump();
    liveScoresEvents.add(
      _event(
        exists: true,
        value: <String, Object?>{'nrl-04-025': _liveScoreJson(14, 8)},
      ),
    );
    await _pump();
    expect(controller.hasPendingOrActiveLiveScores, isTrue);

    liveScoresEvents.add(_event(exists: false, value: null));
    await _pump();

    expect(controller.hasLiveScoresInUse, isFalse);
    expect(controller.hasPendingOrActiveLiveScores, isFalse);
    expect(activeGame.scoring?.crowdSourcedScores, isNull);
    verify(() => gamesViewModel.liveScoresUpdated()).called(2);
  });

  test('start attaches games listener to reconcile replacement games and skips when empty', () async {
    Game replacementGame = activeGame;
    when(() => gamesViewModel.findGame('nrl-04-025'))
        .thenAnswer((_) async => replacementGame);

    controller.start();
    await _pump();

    // No cached or active live scores yet: games update does not reconcile.
    gamesListener();
    await _pump();
    verifyNever(() => gamesViewModel.findGame(any()));

    liveScoresEvents.add(
      _event(
        exists: true,
        value: <String, Object?>{'nrl-04-025': _liveScoreJson(18, 12)},
      ),
    );
    await _pump();
    expect(activeGame.scoring?.currentScore(ScoringTeam.home), 18);

    replacementGame = _buildGame(dbKey: 'nrl-04-025');
    gamesListener();
    await _pump();

    expect(replacementGame.scoring?.currentScore(ScoringTeam.home), 18);
    expect(controller.gamesWithLiveScores, [same(replacementGame)]);

    // Also callable directly via reconcileWithCurrentGames.
    replacementGame = _buildGame(dbKey: 'nrl-04-025');
    await controller.reconcileWithCurrentGames();
    expect(replacementGame.scoring?.currentScore(ScoringTeam.home), 18);
  });

  test(
    'dispose removes games listener and cancels live scores stream',
    () async {
      final auth = StreamController<bool>.broadcast();
      final authController = LiveScoresController(
        database: rootDb,
        compDbKey: 'comp-1',
        signedIn: () => auth.stream,
        gamesViewModel: gamesViewModel,
        onChanged: () => notifyCount++,
      );

      authController.start();
      await _pump();
      expect(liveScoresEvents.hasListener, isFalse);

      auth.add(true);
      await _pump();
      expect(liveScoresEvents.hasListener, isTrue);

      authController.dispose();
      await _pump();
      expect(liveScoresEvents.hasListener, isFalse);
      verify(() => gamesViewModel.removeListener(any())).called(1);
      await auth.close();
    },
  );

  test('submitLiveScores writes history entries directly without di<StatsViewModel>', () async {
    await controller.submitLiveScores(
      tip: Tip(
        game: activeGame,
        tipper: alice,
        tip: GameResult.a,
        submittedTimeUTC: DateTime.utc(2026, 3, 26, 8),
      ),
      homeScore: '10',
      awayScore: '0',
      originalHomeScore: '0',
      originalAwayScore: '0',
    );

    final payload =
        verify(() => liveScoresRef.update(captureAny())).captured.single as Map;
    expect(payload, hasLength(2));
    expect(
      payload.keys.every((k) => k.toString().startsWith('nrl-04-025/history/')),
      isTrue,
    );
    expect(controller.gamesWithLiveScores, <Game>[activeGame]);
  });

  test('submitLiveScores skips DB write when neither score changed', () async {
    await controller.submitLiveScores(
      tip: Tip(
        game: activeGame,
        tipper: alice,
        tip: GameResult.a,
        submittedTimeUTC: DateTime.utc(2026, 3, 26, 8),
      ),
      homeScore: '6',
      awayScore: '4',
      originalHomeScore: '6',
      originalAwayScore: '4',
    );

    verifyNever(() => liveScoresRef.update(any()));
  });

  test('clear empties cached live score state', () async {
    controller.start();
    await _pump();
    liveScoresEvents.add(
      _event(
        exists: true,
        value: <String, Object?>{'nrl-04-025': _liveScoreJson(14, 8)},
      ),
    );
    await _pump();
    controller.clear();

    expect(controller.hasLiveScoresInUse, isFalse);
    expect(controller.hasPendingOrActiveLiveScores, isFalse);
  });
}

Future<void> _pump() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(.zero);
  }
}
