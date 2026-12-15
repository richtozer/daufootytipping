import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/teams_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class MockDatabaseReference extends Mock implements DatabaseReference {}

class MockDatabaseEvent extends Mock implements DatabaseEvent {}

class MockDataSnapshot extends Mock implements DataSnapshot {}

class MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class MockTeamsViewModel extends Mock implements TeamsViewModel {}

class FakeDAUComp extends Fake implements DAUComp {}

class FakeDAURound extends Fake implements DAURound {}

class FakeTipper extends Fake implements Tipper {}

class FakeGame extends Fake implements Game {}

class FakeTeam extends Fake implements Team {}

void main() {
  late MockDatabaseReference rootDb;
  late MockDatabaseReference gamesRef;
  late StreamController<DatabaseEvent> gamesController;
  late MockDAUCompsViewModel dauCompsViewModel;
  late MockTeamsViewModel teamsViewModel;
  late DAUComp comp;
  late DAURound round;
  late Team homeTeam;
  late Team awayTeam;

  Future<void> settleAsyncWork() async {
    await Future<void>.delayed(.zero);
    await Future<void>.delayed(.zero);
    await Future<void>.delayed(.zero);
  }

  Map<String, Object?> gameJson({
    required int? homeScore,
    required int? awayScore,
    String dateUtc = '2026-04-06 18:00:00Z',
    int matchNumber = 1,
  }) {
    return {
      'AwayTeam': 'Away',
      'AwayTeamScore': awayScore,
      'DateUtc': dateUtc,
      'HomeTeam': 'Home',
      'HomeTeamScore': homeScore,
      'Location': 'Stadium',
      'MatchNumber': matchNumber,
      'RoundNumber': 1,
    };
  }

  setUpAll(() {
    registerFallbackValue(FakeDAUComp());
    registerFallbackValue(FakeDAURound());
    registerFallbackValue(FakeTipper());
    registerFallbackValue(FakeGame());
    registerFallbackValue(FakeTeam());
  });

  setUp(() async {
    await di.reset();
    di.allowReassignment = true;

    rootDb = MockDatabaseReference();
    gamesRef = MockDatabaseReference();
    gamesController = StreamController.broadcast();
    dauCompsViewModel = MockDAUCompsViewModel();
    teamsViewModel = MockTeamsViewModel();

    round = DAURound(
      dAUroundNumber: 1,
      firstGameKickOffUTC: DateTime.utc(2026, 4, 6, 17),
      lastGameKickOffUTC: DateTime.utc(2026, 4, 6, 21),
    );
    comp = DAUComp(
      dbkey: 'comp-1',
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: <DAURound>[round],
    );
    homeTeam = Team(dbkey: 'nrl-Home', name: 'Home', league: League.nrl);
    awayTeam = Team(dbkey: 'nrl-Away', name: 'Away', league: League.nrl);

    when(() => rootDb.child('/DAUCompsGames/comp-1')).thenReturn(gamesRef);
    when(() => gamesRef.onValue).thenAnswer((_) => gamesController.stream);
    when(() => rootDb.update(any())).thenAnswer((_) async {});
    when(() => gamesRef.get()).thenAnswer(
      (_) async => _snapshot(
        exists: true,
        value: <String, Object?>{
          'nrl-01-001': gameJson(homeScore: 14, awayScore: 8),
        },
      ),
    );

    when(() => dauCompsViewModel.initialDAUCompLoadComplete)
        .thenAnswer((_) async {});

    when(() => teamsViewModel.initialLoadComplete).thenAnswer((_) async {});
    when(() => teamsViewModel.findTeam('nrl-Home')).thenReturn(homeTeam);
    when(() => teamsViewModel.findTeam('nrl-Away')).thenReturn(awayTeam);
  });

  tearDown(() async {
    await gamesController.close();
    await di.reset();
  });

  test('games listener closes on sign-out and reopens on sign-in', () async {
    final auth = StreamController<bool>.broadcast();
    final viewModel = GamesViewModel(
      comp,
      dauCompsViewModel,
      teamsViewModel: teamsViewModel,
      database: rootDb,
      signedIn: () => auth.stream,
    );
    await settleAsyncWork();
    expect(gamesController.hasListener, isFalse);
    auth.add(true);
    await settleAsyncWork();
    expect(gamesController.hasListener, isTrue);
    auth.add(false);
    await settleAsyncWork();
    expect(gamesController.hasListener, isFalse);
    auth.add(true);
    await settleAsyncWork();
    expect(gamesController.hasListener, isTrue);
    // A refusal is reported, not rethrown to the uncaught-error zone.
    gamesController.addError(StateError('permission-denied'));
    await settleAsyncWork();
    expect(gamesController.hasListener, isFalse);
    viewModel.dispose();
    await auth.close();
  });

  test('loads a January fixture in the active season but excludes a later stray game', () async {
    final active = DAUComp(
      dbkey: 'comp-1',
      name: 'Cross-year season',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl-2026'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl-2026'),
      daurounds: [
        DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 12, 29),
          lastGameKickOffUTC: DateTime.utc(2027, 1, 3),
        ),
      ],
    );
    when(() => dauCompsViewModel.activeDAUComp).thenReturn(active);
    final vm = GamesViewModel(
      active,
      dauCompsViewModel,
      teamsViewModel: teamsViewModel,
      signedIn: () => Stream.value(true),
      database: rootDb,
    );
    addTearDown(vm.dispose);
    await settleAsyncWork();
    gamesController.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: {
            'nrl-01-001': gameJson(
              homeScore: null,
              awayScore: null,
              dateUtc: '2027-01-03 00:00:00Z',
            ),
            'nrl-01-002': gameJson(
              homeScore: null,
              awayScore: null,
              dateUtc: '2027-01-04 00:00:00Z',
              matchNumber: 2,
            ),
          },
        ),
      ),
    );
    await vm.initialLoadComplete;
    expect((await vm.getGames()).map((game) => game.dbkey), ['nrl-01-001']);
    active.daurounds.single.lastGameKickOffUTC = DateTime.utc(2027, 1, 4);
    expect((await vm.getGamesForRound(active.daurounds.single)), hasLength(2));
    expect(await vm.findGame('nrl-01-002'), isNotNull);
    when(() => dauCompsViewModel.activeDAUComp).thenReturn(null);
    expect(await vm.getGames(), isEmpty);
  });

  test(
    'ignores out-of-season games when loading a historical competition',
    () async {
      final historicalComp = DAUComp(
        dbkey: 'comp-1',
        name: 'DAU Footy Tipping 2023',
        aflFixtureJsonURL: Uri.parse('https://example.com/feed/json/afl-2023'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/feed/json/nrl-2023'),
        daurounds: <DAURound>[round],
      );

      final viewModel = GamesViewModel(
        historicalComp,
        dauCompsViewModel,
        teamsViewModel: teamsViewModel,
        signedIn: () => Stream.value(true),
        database: rootDb,
      );

      await settleAsyncWork();
      gamesController.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Object?>{
              'nrl-01-001': gameJson(
                homeScore: 10,
                awayScore: 8,
                dateUtc: '2023-03-02 09:00:00Z',
              ),
              'nrl-01-002': gameJson(
                homeScore: 14,
                awayScore: 12,
                dateUtc: '2026-03-05 02:15:00Z',
                matchNumber: 2,
              ),
            },
          ),
        ),
      );

      await viewModel.initialLoadComplete;
      await settleAsyncWork();

      final loadedGames = await viewModel.getGames();
      expect(loadedGames, hasLength(1));
      expect(loadedGames.single.startTimeUTC.year, 2023);
      expect(loadedGames.single.dbkey, 'nrl-01-001');

      viewModel.dispose();
    },
  );

  test(
    'refreshFromServer applies fixture scores missed by the stream',
    () async {
      final viewModel = GamesViewModel(
        comp,
        dauCompsViewModel,
        teamsViewModel: teamsViewModel,
        signedIn: () => Stream.value(true),
        database: rootDb,
      );

      await settleAsyncWork();
      gamesController.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Object?>{
              'nrl-01-001': gameJson(homeScore: null, awayScore: null),
            },
          ),
        ),
      );
      await viewModel.initialLoadComplete;
      await settleAsyncWork();
      expect(
        (await viewModel.findGame('nrl-01-001'))?.scoring?.homeTeamScore,
        isNull,
      );

      when(() => gamesRef.get()).thenAnswer(
        (_) async => _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-01-001': gameJson(homeScore: 14, awayScore: 8),
          },
        ),
      );

      await viewModel.refreshFromServer();

      final refreshedGame = await viewModel.findGame('nrl-01-001');
      expect(refreshedGame?.scoring?.homeTeamScore, 14);
      expect(refreshedGame?.scoring?.awayTeamScore, 8);
      verify(() => gamesRef.get()).called(1);

      viewModel.dispose();
    },
  );

  test('records lastLoadError and withholds loadedGames when snapshot processing throws and clears it on next valid snapshot', () async {
    when(() => teamsViewModel.findTeam('nrl-Home')).thenReturn(null);
    final viewModel = GamesViewModel(
      comp,
      dauCompsViewModel,
      teamsViewModel: teamsViewModel,
      signedIn: () => Stream.value(true),
      database: rootDb,
    );
    addTearDown(viewModel.dispose);

    await settleAsyncWork();
    expect(viewModel.loadedGames, isNull, reason: 'nothing has loaded yet');
    gamesController.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-01-001': gameJson(homeScore: null, awayScore: null),
          },
        ),
      ),
    );

    await viewModel.initialLoadComplete;
    await settleAsyncWork();

    expect(viewModel.lastLoadError, isNotNull);
    expect(await viewModel.getGames(), isEmpty);
    expect(viewModel.loadedGames, isNull, reason: 'the load failed');

    when(() => teamsViewModel.findTeam('nrl-Home')).thenReturn(homeTeam);
    gamesController.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-01-001': gameJson(homeScore: 14, awayScore: 8),
          },
        ),
      ),
    );
    await settleAsyncWork();

    expect(viewModel.lastLoadError, isNull);
    expect((await viewModel.getGames()).map((game) => game.dbkey), [
      'nrl-01-001',
    ]);
    expect(viewModel.loadedGames?.map((game) => game.dbkey), ['nrl-01-001']);
  });

  test('a deleted games node leaves the comp with no games', () async {
    when(() => teamsViewModel.findTeam('nrl-Home')).thenReturn(homeTeam);
    final viewModel = GamesViewModel(
      comp,
      dauCompsViewModel,
      teamsViewModel: teamsViewModel,
      signedIn: () => Stream.value(true),
      database: rootDb,
    );
    addTearDown(viewModel.dispose);

    await settleAsyncWork();
    gamesController.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Object?>{
            'nrl-01-001': gameJson(homeScore: 14, awayScore: 8),
          },
        ),
      ),
    );
    await viewModel.initialLoadComplete;
    await settleAsyncWork();
    expect(viewModel.loadedGames, hasLength(1));

    gamesController.add(_databaseEvent(_snapshot(exists: false, value: null)));
    await settleAsyncWork();

    expect(viewModel.loadedGames, isEmpty);
    expect(await viewModel.getGames(), isEmpty);
  });
}

MockDatabaseEvent _databaseEvent(DataSnapshot snapshot) {
  final event = MockDatabaseEvent();
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

MockDataSnapshot _snapshot({required bool exists, required Object? value}) {
  final snapshot = MockDataSnapshot();
  when(() => snapshot.exists).thenReturn(exists);
  when(() => snapshot.value).thenReturn(value);
  return snapshot;
}
