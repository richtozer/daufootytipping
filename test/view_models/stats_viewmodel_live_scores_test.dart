import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/crowdsourcedscore.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDatabaseReference extends Mock implements DatabaseReference {}

class MockDatabaseEvent extends Mock implements DatabaseEvent {}

class MockDataSnapshot extends Mock implements DataSnapshot {}

class MockGamesViewModel extends Mock implements GamesViewModel {}

class MockTippersViewModel extends Mock implements TippersViewModel {}

void main() {
  late MockDatabaseReference rootDb;
  late MockDatabaseReference statsRef;
  late MockDatabaseReference compRef;
  late MockDatabaseReference roundStatsRef;
  late MockDatabaseReference gameStatsRef;
  late MockDatabaseReference paidGameStatsRef;
  late MockDatabaseReference liveScoresRef;
  late MockDatabaseReference staleGameRef;
  late MockDatabaseReference activeGameRef;
  late MockGamesViewModel gamesViewModel;
  late MockTippersViewModel tippersViewModel;
  late StreamController<DatabaseEvent> liveScoreEvents;
  late StreamController<DatabaseEvent> paidGameStatsEvents;
  late VoidCallback gamesListener;
  late DAUComp comp;
  late Game staleGame;
  late Game activeGame;
  late Game secondActiveGame;
  late Tipper alice;

  Game buildGame({
    required String dbKey,
    required League league,
    required int fixtureRoundNumber,
    required int fixtureMatchNumber,
    required ({int? home, int? away}) score,
    DateTime? kickoff,
  }) {
    return Game(
      dbkey: dbKey,
      league: league,
      homeTeam: Team(
        dbkey: '${league.name}-home-$fixtureMatchNumber',
        name: 'Home $fixtureMatchNumber',
        league: league,
      ),
      awayTeam: Team(
        dbkey: '${league.name}-away-$fixtureMatchNumber',
        name: 'Away $fixtureMatchNumber',
        league: league,
      ),
      location: 'Test Stadium',
      startTimeUTC: kickoff ?? DateTime.utc(2026, 3, 26, 9),
      fixtureRoundNumber: fixtureRoundNumber,
      fixtureMatchNumber: fixtureMatchNumber,
      scoring: Scoring(homeTeamScore: score.home, awayTeamScore: score.away),
    );
  }

  Map<String, Object?> liveScoreJson({
    required int homeScore,
    required int awayScore,
  }) {
    final crowdSourcedScores = <Map<String, Object?>>[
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
    ];

    return {
      'current': <String, Object?>{
        'homeInterimScore': homeScore,
        'awayInterimScore': awayScore,
        'submittedTimeUTC': '2026-03-26T09:11:40.848486Z',
        'tipperID': 'tipper-1',
        'gameComplete': false,
        'crowdSourcedScores': crowdSourcedScores,
      },
    };
  }

  setUp(() {
    rootDb = MockDatabaseReference();
    statsRef = MockDatabaseReference();
    compRef = MockDatabaseReference();
    roundStatsRef = MockDatabaseReference();
    gameStatsRef = MockDatabaseReference();
    paidGameStatsRef = MockDatabaseReference();
    liveScoresRef = MockDatabaseReference();
    staleGameRef = MockDatabaseReference();
    activeGameRef = MockDatabaseReference();
    gamesViewModel = MockGamesViewModel();
    tippersViewModel = MockTippersViewModel();
    liveScoreEvents = StreamController.broadcast();
    paidGameStatsEvents = StreamController.broadcast();

    const compKey = 'comp-1';
    comp = DAUComp(
      dbkey: compKey,
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );
    alice = Tipper(
      dbkey: 'tipper-1',
      authuid: 'auth-1',
      email: 'alice@example.com',
      logon: 'alice@example.com',
      name: 'Alice',
      tipperRole: TipperRole.tipper,
      compsPaidFor: <DAUComp>[comp],
    );

    staleGame = buildGame(
      dbKey: 'afl-03-022',
      league: League.afl,
      fixtureRoundNumber: 3,
      fixtureMatchNumber: 22,
      score: (home: 68, away: 60),
    );
    activeGame = buildGame(
      dbKey: 'nrl-04-025',
      league: League.nrl,
      fixtureRoundNumber: 4,
      fixtureMatchNumber: 25,
      score: (home: null, away: null),
    );
    secondActiveGame = buildGame(
      dbKey: 'nrl-04-026',
      league: League.nrl,
      fixtureRoundNumber: 4,
      fixtureMatchNumber: 26,
      score: (home: null, away: null),
    );
    comp.daurounds = [
      DAURound(
        dAUroundNumber: 4,
        firstGameKickOffUTC: DateTime.utc(2026, 3, 26),
        lastGameKickOffUTC: DateTime.utc(2026, 3, 27),
        games: <Game>[activeGame, secondActiveGame],
      ),
    ];

    when(() => rootDb.child(p.statsPathRoot)).thenReturn(statsRef);
    when(() => statsRef.child(compKey)).thenReturn(compRef);
    when(() => compRef.child(p.roundStatsBackendRoot))
        .thenReturn(roundStatsRef);
    when(() => compRef.child(p.gameStatsBackendRoot)).thenReturn(gameStatsRef);
    when(() => gameStatsRef.child('paid')).thenReturn(paidGameStatsRef);
    when(() => compRef.child(p.liveScoresBackendRoot))
        .thenReturn(liveScoresRef);
    when(() => roundStatsRef.onValue)
        .thenAnswer((_) => const Stream<DatabaseEvent>.empty());
    when(() => paidGameStatsRef.onValue)
        .thenAnswer((_) => paidGameStatsEvents.stream);
    when(() => liveScoresRef.onValue).thenAnswer((_) => liveScoreEvents.stream);
    when(() => liveScoresRef.child('afl-03-022')).thenReturn(staleGameRef);
    when(() => liveScoresRef.child('nrl-04-025')).thenReturn(activeGameRef);
    when(() => staleGameRef.remove()).thenAnswer((_) async {});
    when(() => activeGameRef.remove()).thenAnswer((_) async {});
    when(() => liveScoresRef.update(any())).thenAnswer((_) async {});
    when(() => tippersViewModel.initialLoadComplete).thenAnswer((_) async {});
    when(() => tippersViewModel.selectedTipper).thenReturn(alice);
    when(() => tippersViewModel.tippers).thenReturn(<Tipper>[alice]);
    when(() => tippersViewModel.addListener(any())).thenReturn(null);
    when(() => tippersViewModel.removeListener(any())).thenReturn(null);
    when(() => gamesViewModel.addListener(any())).thenAnswer((invocation) {
      gamesListener = invocation.positionalArguments.single as VoidCallback;
    });
    when(() => gamesViewModel.removeListener(any())).thenReturn(null);

    addTearDown(() async {
      await liveScoreEvents.close();
      await paidGameStatsEvents.close();
    });

    when(() => gamesViewModel.findGame(any())).thenAnswer((invocation) async {
      final gameDbKey = invocation.positionalArguments.single as String;
      switch (gameDbKey) {
        case 'afl-03-022':
          return staleGame;
        case 'nrl-04-025':
          return activeGame;
        case 'nrl-04-026':
          return secondActiveGame;
        default:
          return null;
      }
    });
  });

  test('filters stale live score entries when official fixture scores already exist', () async {
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => Stream.value(true),
      database: rootDb,
    );
    await _settleAsyncWork();

    liveScoreEvents.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'afl-03-022': liveScoreJson(homeScore: 28, awayScore: 14),
            'nrl-04-025': liveScoreJson(homeScore: 6, awayScore: 4),
          },
        ),
      ),
    );
    await _settleAsyncWork();

    expect(viewModel.hasLiveScoresInUse, isTrue);
    expect(
      viewModel.gamesWithLiveScores.map((game) => game.dbkey).toList(),
      <String>['nrl-04-025'],
    );
    expect(
      viewModel.gamesWithLiveScores.single.scoring?.crowdSourcedScores?.length,
      2,
    );
    verify(() => gamesViewModel.liveScoresUpdated()).called(1);
    verifyNever(() => staleGameRef.remove());
    verifyNever(() => activeGameRef.remove());

    viewModel.dispose();
  });

  test(
    'hides the warning source entirely when every live score row is stale',
    () async {
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        signedIn: () => Stream.value(true),
        database: rootDb,
      );
      await _settleAsyncWork();

      when(() => gamesViewModel.findGame('nrl-04-025')).thenAnswer(
        (_) async => buildGame(
          dbKey: 'nrl-04-025',
          league: League.nrl,
          fixtureRoundNumber: 4,
          fixtureMatchNumber: 25,
          score: (home: 16, away: 33),
        ),
      );

      liveScoreEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Object?>{
              'afl-03-022': liveScoreJson(homeScore: 28, awayScore: 14),
              'nrl-04-025': liveScoreJson(homeScore: 6, awayScore: 4),
            },
          ),
        ),
      );
      await _settleAsyncWork();

      expect(viewModel.hasLiveScoresInUse, isFalse);
      expect(viewModel.gamesWithLiveScores, isEmpty);
      verifyNever(() => staleGameRef.remove());
      verifyNever(() => activeGameRef.remove());

      viewModel.dispose();
    },
  );

  test(
    'does not calculate game stats when remote live scores arrive',
    () async {
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        signedIn: () => Stream.value(true),
        database: rootDb,
      );
      await _settleAsyncWork();

      liveScoreEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Object?>{
              'nrl-04-025': liveScoreJson(homeScore: 6, awayScore: 4),
            },
          ),
        ),
      );
      await _settleAsyncWork();

      expect(viewModel.gameStatsEntryFor(activeGame), isNull);

      viewModel.dispose();
    },
  );

  test('reapplies cached live scores to a replacement game instance', () async {
    Game canonicalGame = activeGame;
    when(() => gamesViewModel.findGame('nrl-04-025'))
        .thenAnswer((_) async => canonicalGame);
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => Stream.value(true),
      database: rootDb,
    );
    await _settleAsyncWork();

    liveScoreEvents.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-04-025': liveScoreJson(homeScore: 24, awayScore: 44),
          },
        ),
      ),
    );
    await _settleAsyncWork();
    expect(canonicalGame.scoring?.currentScore(ScoringTeam.home), 24);
    expect(canonicalGame.scoring?.currentScore(ScoringTeam.away), 44);

    canonicalGame = buildGame(
      dbKey: 'nrl-04-025',
      league: League.nrl,
      fixtureRoundNumber: 4,
      fixtureMatchNumber: 25,
      score: (home: null, away: null),
    );
    gamesListener();
    await _settleAsyncWork();

    expect(canonicalGame.scoring?.currentScore(ScoringTeam.home), 24);
    expect(canonicalGame.scoring?.currentScore(ScoringTeam.away), 44);
    expect(viewModel.gamesWithLiveScores.single, same(canonicalGame));
    verify(() => gamesViewModel.liveScoresUpdated()).called(2);

    viewModel.dispose();
  });

  test('skips a live score for a game not held here, and clears the crowd '
      'scores of a game whose live score is gone', () async {
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => Stream.value(true),
      database: rootDb,
    );
    addTearDown(viewModel.dispose);
    await _settleAsyncWork();

    liveScoreEvents.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-99-999': liveScoreJson(homeScore: 1, awayScore: 1),
            'nrl-04-025': liveScoreJson(homeScore: 6, awayScore: 4),
          },
        ),
      ),
    );
    await _settleAsyncWork();
    expect(viewModel.gamesWithLiveScores, [same(activeGame)]);

    liveScoreEvents.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-04-026': liveScoreJson(homeScore: 2, awayScore: 0),
          },
        ),
      ),
    );
    await _settleAsyncWork();

    expect(viewModel.gamesWithLiveScores, [same(secondActiveGame)]);
    expect(activeGame.scoring?.crowdSourcedScores, isNull);
    verify(() => gamesViewModel.liveScoresUpdated()).called(2);
  });

  test('a changed game still updates the games when a later game in the same '
      'pass changes nothing', () async {
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => Stream.value(true),
      database: rootDb,
    );
    addTearDown(viewModel.dispose);
    await _settleAsyncWork();

    liveScoreEvents.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-04-025': liveScoreJson(homeScore: 6, awayScore: 4),
            // Has an official score, so its live score changes nothing.
            'afl-03-022': liveScoreJson(homeScore: 28, awayScore: 14),
          },
        ),
      ),
    );
    await _settleAsyncWork();

    verify(() => gamesViewModel.liveScoresUpdated()).called(1);
  });

  test('gives a game with no scoring one that holds its live score', () async {
    secondActiveGame.scoring = null;
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => Stream.value(true),
      database: rootDb,
    );
    addTearDown(viewModel.dispose);
    await _settleAsyncWork();

    liveScoreEvents.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-04-026': liveScoreJson(homeScore: 2, awayScore: 0),
          },
        ),
      ),
    );
    await _settleAsyncWork();

    expect(secondActiveGame.scoring?.currentScore(ScoringTeam.home), 2);
    expect(secondActiveGame.scoring?.currentScore(ScoringTeam.away), 0);
  });

  test(
    'automatically reapplies cached live scores when the games listener fires',
    () async {
      Game canonicalGame = activeGame;
      when(() => gamesViewModel.findGame('nrl-04-025'))
          .thenAnswer((_) async => canonicalGame);

      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        signedIn: () => Stream.value(true),
        database: rootDb,
      );
      addTearDown(viewModel.dispose);
      await _settleAsyncWork();

      liveScoreEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Object?>{
              'nrl-04-025': liveScoreJson(homeScore: 24, awayScore: 44),
            },
          ),
        ),
      );
      await _settleAsyncWork();

      canonicalGame = buildGame(
        dbKey: 'nrl-04-025',
        league: League.nrl,
        fixtureRoundNumber: 4,
        fixtureMatchNumber: 25,
        score: (home: null, away: null),
      );
      gamesListener();
      await _settleAsyncWork();

      expect(canonicalGame.scoring?.currentScore(ScoringTeam.home), 24);
      expect(canonicalGame.scoring?.currentScore(ScoringTeam.away), 44);
      expect(viewModel.gamesWithLiveScores.single, same(canonicalGame));
    },
  );

  test(
    'submitLiveScores writes history entries only, never the current snapshot',
    () async {
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        signedIn: () => Stream.value(true),
        database: rootDb,
      );
      await _settleAsyncWork();

      liveScoreEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Object?>{
              'nrl-04-025': liveScoreJson(homeScore: 6, awayScore: 4),
              'nrl-04-026': liveScoreJson(homeScore: 12, awayScore: 10),
            },
          ),
        ),
      );
      await _settleAsyncWork();

      await viewModel.submitLiveScores(
        tip: Tip(
          dbkey: 'tip-1',
          game: activeGame,
          tipper: alice,
          tip: GameResult.a,
          submittedTimeUTC: DateTime.utc(2026, 3, 26, 8),
        ),
        homeScore: '8',
        awayScore: '4',
        originalHomeScore: '6',
        originalAwayScore: '4',
      );

      verify(() => liveScoresRef.onValue).called(1);
      final payload =
          verify(() => liveScoresRef.update(captureAny())).captured.single
              as Map;
      expect(
        payload.keys.where((key) => key.toString().endsWith('/current')),
        isEmpty,
        reason: 'the server builds current; a client may not write it',
      );
      expect(
        payload.keys.every((key) => key.toString().contains('/history/')),
        isTrue,
      );
      expect(
        payload.keys.where(
          (key) => key.toString().startsWith('nrl-04-025/history/'),
        ),
        hasLength(1),
      );
      expect(
        payload.keys.where((key) => key.toString().startsWith('nrl-04-026')),
        isEmpty,
      );
      verifyNoMoreInteractions(liveScoresRef);

      viewModel.dispose();
    },
  );

  for (final secondsSinceKickoff in [60, 121]) {
    test(
      'live-score entry at $secondsSinceKickoff seconds respects tipping grace',
      () async {
        final game = buildGame(
          dbKey: activeGame.dbkey,
          league: League.nrl,
          fixtureRoundNumber: 4,
          fixtureMatchNumber: 25,
          score: (home: null, away: null),
          kickoff: DateTime.now().toUtc().subtract(
            Duration(seconds: secondsSinceKickoff),
          ),
        );
        final viewModel = StatsViewModel(
          comp,
          gamesViewModel,
          tippersViewModel,
          signedIn: () => const Stream<bool>.empty(),
          database: rootDb,
        );
        final write = viewModel.submitLiveScores(
          tip: Tip(
            game: game,
            tipper: alice,
            tip: GameResult.a,
            submittedTimeUTC: DateTime.now().toUtc(),
          ),
          homeScore: '8',
          awayScore: '0',
          originalHomeScore: '0',
          originalAwayScore: '0',
        );
        if (secondsSinceKickoff < 120) {
          await expectLater(write, throwsStateError);
          verifyNever(() => liveScoresRef.update(any()));
        } else {
          await write;
          verify(() => liveScoresRef.update(any())).called(1);
        }
        viewModel.dispose();
      },
    );
  }

  test('submitLiveScores writes an entry for an unchanged unknown score too, as zero', () async {
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => const Stream<bool>.empty(),
      database: rootDb,
    );

    await viewModel.submitLiveScores(
      tip: Tip(
        dbkey: 'tip-1',
        game: activeGame,
        tipper: alice,
        tip: GameResult.a,
        submittedTimeUTC: DateTime.utc(2026, 3, 26, 8),
      ),
      homeScore: '8',
      awayScore: '0',
      originalHomeScore: '0',
      originalAwayScore: '0',
    );

    final payload =
        verify(() => liveScoresRef.update(captureAny())).captured.single as Map;
    final entries = payload.values.cast<Map>();
    final scoresByTeam = <String, int>{
      for (final entry in entries)
        entry['scoreTeam'] as String: entry['interimScore'] as int,
    };

    expect(payload, hasLength(2));
    expect(scoresByTeam, {'home': 8, 'away': 0});

    viewModel.dispose();
  });

  test('every entry has exactly the four fields the rules allow, with the server clock', () async {
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => const Stream<bool>.empty(),
      database: rootDb,
    );

    await viewModel.submitLiveScores(
      tip: Tip(
        dbkey: 'tip-1',
        game: activeGame,
        tipper: alice,
        tip: GameResult.a,
        submittedTimeUTC: DateTime.utc(2026, 3, 26, 8),
      ),
      homeScore: '8',
      awayScore: '3',
      originalHomeScore: '0',
      originalAwayScore: '0',
    );

    final payload =
        verify(() => liveScoresRef.update(captureAny())).captured.single as Map;
    for (final entry in payload.values.cast<Map>()) {
      expect(entry.keys.toSet(), {
        'tipperID',
        'scoreTeam',
        'interimScore',
        't',
      }, reason: 'the rules refuse any other field');
      expect(entry['tipperID'], alice.dbkey);
      expect(entry['t'], ServerValue.timestamp);
    }

    viewModel.dispose();
  });

  group('submitLiveScores keeps the game in step', () {
    late StatsViewModel viewModel;

    setUp(() {
      viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        signedIn: () => const Stream<bool>.empty(),
        database: rootDb,
      );
    });

    tearDown(() => viewModel.dispose());

    Tip tipFor(Game game, Tipper tipper) => Tip(
      game: game,
      tipper: tipper,
      tip: GameResult.a,
      submittedTimeUTC: DateTime.utc(2026, 3, 26, 8),
    );

    test('keeps only the three newest scores for the updated team', () async {
      CrowdSourcedScore score(ScoringTeam team, int minute, int points) =>
          CrowdSourcedScore(
            DateTime.utc(2026, 3, 26, 9, minute),
            team,
            'tipper-1',
            points,
            false,
          );
      activeGame.scoring = Scoring(
        crowdSourcedScores: <CrowdSourcedScore>[
          score(ScoringTeam.home, 2, 4),
          score(ScoringTeam.away, 1, 4),
          score(ScoringTeam.home, 1, 2),
          score(ScoringTeam.home, 3, 6),
        ],
      );

      await viewModel.submitLiveScores(
        tip: tipFor(activeGame, alice),
        homeScore: '9',
        awayScore: '4',
        originalHomeScore: '6',
        originalAwayScore: '4',
      );

      final scores = activeGame.scoring?.crowdSourcedScores ?? const [];
      final homeScores = scores
          .where((score) => score.scoreTeam == ScoringTeam.home)
          .map((score) => score.interimScore);
      // The oldest home score was listed second, not first.
      expect(homeScores, <int>[4, 6, 9]);
      expect(
        scores
            .where((score) => score.scoreTeam == ScoringTeam.away)
            .map((score) => score.interimScore),
        <int>[4],
      );
    });

    test('gives a game with no scoring its first scores', () async {
      activeGame.scoring = null;

      await viewModel.submitLiveScores(
        tip: tipFor(activeGame, alice),
        homeScore: '8',
        awayScore: '0',
        originalHomeScore: '0',
        originalAwayScore: '0',
      );

      expect(activeGame.scoring?.currentScore(ScoringTeam.home), 8);
      expect(activeGame.scoring?.currentScore(ScoringTeam.away), 0);
    });

    test('refuses a tipper with no database key', () async {
      final unsavedTipper = Tipper(
        authuid: 'auth-2',
        email: 'bob@example.com',
        name: 'Bob',
        tipperRole: TipperRole.tipper,
        compsPaidFor: <DAUComp>[comp],
      );

      await expectLater(
        viewModel.submitLiveScores(
          tip: tipFor(activeGame, unsavedTipper),
          homeScore: '8',
          awayScore: '0',
          originalHomeScore: '0',
          originalAwayScore: '0',
        ),
        throwsStateError,
      );
      verifyNever(() => liveScoresRef.update(any()));
    });
  });

  test('loads game stats from the game stats tree', () async {
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => Stream.value(true),
      database: rootDb,
    );
    await _settleAsyncWork();

    paidGameStatsEvents.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-04-025': <String, Object?>{
              'pctTipA': 0.0,
              'pctTipB': 1.0,
              'pctTipC': 0.0,
              'pctTipD': 0.0,
              'pctTipE': 0.0,
              'avgScore': 2.0,
              'avgScoreTipCount': 1,
            },
          },
        ),
      ),
    );
    await _settleAsyncWork();

    expect(viewModel.gameStatsEntryFor(activeGame)?.averagePoints, 2.0);
    expect(viewModel.gameStatsEntryFor(activeGame)?.averagePointsTipCount, 1);

    viewModel.dispose();
  });

  test('caches game stats before the matching fixture is loaded', () async {
    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => Stream.value(true),
      database: rootDb,
    );
    await _settleAsyncWork();

    paidGameStatsEvents.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-04-999': <String, Object?>{
              'pctTipA': 0.0,
              'pctTipB': 0.625,
              'pctTipC': 0.0,
              'pctTipD': 0.375,
              'pctTipE': 0.0,
            },
          },
        ),
      ),
    );
    await _settleAsyncWork();

    final unloadedGame = buildGame(
      dbKey: 'nrl-04-999',
      league: League.nrl,
      fixtureRoundNumber: 4,
      fixtureMatchNumber: 999,
      score: (home: null, away: null),
    );
    expect(
      viewModel.gameStatsEntryFor(unloadedGame)?.percentageTippedHome,
      0.625,
    );
    verifyNever(() => gamesViewModel.findGame('nrl-04-999'));

    viewModel.dispose();
  });
}

MockDatabaseEvent _databaseEvent(DataSnapshot snapshot) {
  final event = MockDatabaseEvent();
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

MockDataSnapshot _snapshot({required bool exists, required Object value}) {
  final snapshot = MockDataSnapshot();
  when(() => snapshot.exists).thenReturn(exists);
  when(() => snapshot.value).thenReturn(value);
  return snapshot;
}

Future<void> _settleAsyncWork() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(.zero);
  }
}
