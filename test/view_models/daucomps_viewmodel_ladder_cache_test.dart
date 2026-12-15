import 'dart:async';

import 'package:daufootytipping/services/league_ladder_cache.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/teams_viewmodel.dart';

class MockGamesViewModel extends Mock implements GamesViewModel {}

class MockTeamsViewModel extends Mock implements TeamsViewModel {}

void main() {
  group('DAUCompsViewModel ladder caching', () {
    late DAUCompsViewModel vm;
    late MockGamesViewModel mockGamesVM;
    late MockTeamsViewModel mockTeamsVM;

    // Simple team helpers
    Team t(String key) =>
        Team(dbkey: key, name: key.toUpperCase(), league: League.nrl);

    // Create a finished game in a given round
    Game g(
      String key,
      Team h,
      Team a,
      int round,
      DateTime start,
      (int, int) score,
    ) => Game(
      dbkey: key,
      league: League.nrl,
      homeTeam: h,
      awayTeam: a,
      location: 'X',
      startTimeUTC: start.toUtc(),
      fixtureRoundNumber: round,
      fixtureMatchNumber: 1,
      scoring: Scoring(homeTeamScore: score.$1, awayTeamScore: score.$2),
    );

    setUp(() {
      vm = DAUCompsViewModel(null, skipInit: true);
      mockGamesVM = MockGamesViewModel();
      mockTeamsVM = MockTeamsViewModel();

      // Select a comp so the method can run
      final comp = DAUComp(
        dbkey: 'c',
        name: 'Comp',
        aflFixtureJsonURL: Uri.parse('https://afl'),
        nrlFixtureJsonURL: Uri.parse('https://nrl'),
        daurounds: <DAURound>[],
      );
      vm.setSelectedCompForTest(comp);

      // Wire the mocked GamesVM into the VM
      vm.gamesViewModel = mockGamesVM;
      when(() => mockGamesVM.teamsViewModel).thenReturn(mockTeamsVM);
      when(() => mockGamesVM.selectedDAUComp).thenReturn(comp);
      when(() => mockGamesVM.loadedGames).thenReturn(null);
    });

    test('caches calculated ladder and reuses it', () async {
      final now = DateTime.now().toUtc();
      // Teams
      final a = t('nrl-a');
      final b = t('nrl-b');
      final c = t('nrl-c');
      final d = t('nrl-d');
      final teams = [a, b, c, d];

      // 3 completed rounds, all games >3h in the past
      final games = <Game>[
        // Round 1
        g('nrl-01-001', a, b, 1, now.subtract(const Duration(hours: 24)), (
          12,
          8,
        )),
        g('nrl-01-002', c, d, 1, now.subtract(const Duration(hours: 23)), (
          10,
          20,
        )),
        // Round 2
        g('nrl-02-001', a, c, 2, now.subtract(const Duration(hours: 22)), (
          18,
          6,
        )),
        g('nrl-02-002', b, d, 2, now.subtract(const Duration(hours: 21)), (
          7,
          9,
        )),
        // Round 3
        g('nrl-03-001', a, d, 3, now.subtract(const Duration(hours: 20)), (
          14,
          14,
        )), // draw
        g('nrl-03-002', b, c, 3, now.subtract(const Duration(hours: 19)), (
          3,
          2,
        )),
      ];

      when(() => mockGamesVM.getGames()).thenAnswer((_) async => games);
      when(() => mockTeamsVM.groupedTeams).thenReturn({'nrl': teams});

      final l1 = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(l1, isNotNull);

      // Second call should hit cache; getGames still called once
      final l2 = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(l2, same(l1));
      verify(() => mockGamesVM.getGames()).called(1);
    });

    test('clearLeagueLadderCache invalidates cache', () async {
      final now = DateTime.now().toUtc();
      final a = t('nrl-a');
      final b = t('nrl-b');
      final cT = t('nrl-c');
      final dT = t('nrl-d');
      final teams = [a, b, cT, dT];

      final games = <Game>[
        g('nrl-01-001', a, b, 1, now.subtract(const Duration(hours: 24)), (
          1,
          0,
        )),
        g('nrl-01-002', cT, dT, 1, now.subtract(const Duration(hours: 23)), (
          2,
          3,
        )),
        g('nrl-02-001', a, cT, 2, now.subtract(const Duration(hours: 22)), (
          4,
          1,
        )),
        g('nrl-02-002', b, dT, 2, now.subtract(const Duration(hours: 21)), (
          1,
          2,
        )),
        g('nrl-03-001', a, dT, 3, now.subtract(const Duration(hours: 20)), (
          2,
          2,
        )),
        g('nrl-03-002', b, cT, 3, now.subtract(const Duration(hours: 19)), (
          2,
          1,
        )),
      ];

      when(() => mockGamesVM.getGames()).thenAnswer((_) async => games);
      when(() => mockTeamsVM.groupedTeams).thenReturn({'nrl': teams});

      final l1 = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(l1, isNotNull);

      vm.clearLeagueLadderCache(league: League.nrl);

      final l2 = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(l2, isNotNull);
      // After clearing cache, getGames should have been called twice total
      verify(() => mockGamesVM.getGames()).called(2);
    });

    test('game updates invalidate a previously calculated ladder', () async {
      final now = DateTime.now().toUtc();
      final a = t('nrl-a');
      final b = t('nrl-b');
      final teams = [a, b];
      final games = <Game>[
        g('nrl-01-001', a, b, 1, now.subtract(const Duration(hours: 24)), (
          12,
          8,
        )),
      ];

      when(() => mockGamesVM.getGames()).thenAnswer((_) async => games);
      when(() => mockTeamsVM.groupedTeams).thenReturn({'nrl': teams});

      final initialLadder = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(initialLadder, isNotNull);
      expect(
        initialLadder?.teams.firstWhere((team) => team.dbkey == a.dbkey).played,
        1,
      );
      expect(vm.leagueLadderRevision.value, 0);

      games.add(
        g('nrl-02-002', b, a, 2, now.subtract(const Duration(hours: 20)), (
          6,
          10,
        )),
      );
      vm.gamesViewModelUpdatedForTest();
      expect(vm.leagueLadderRevision.value, 1);

      final updatedLadder = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(updatedLadder, isNotNull);
      expect(updatedLadder, isNot(same(initialLadder)));
      expect(
        updatedLadder?.teams.firstWhere((team) => team.dbkey == a.dbkey).played,
        2,
      );
      verify(() => mockGamesVM.getGames()).called(2);
    });

    test('switching selected comp clears cached ladders', () async {
      final now = DateTime.now().toUtc();
      final a = t('nrl-a');
      final b = t('nrl-b');
      final cT = t('nrl-c');
      final dT = t('nrl-d');
      final teams = [a, b, cT, dT];

      final comp1Games = <Game>[
        g('nrl-01-001', a, b, 1, now.subtract(const Duration(hours: 24)), (
          1,
          0,
        )),
        g('nrl-01-002', cT, dT, 1, now.subtract(const Duration(hours: 23)), (
          2,
          3,
        )),
        g('nrl-02-001', a, cT, 2, now.subtract(const Duration(hours: 22)), (
          4,
          1,
        )),
        g('nrl-02-002', b, dT, 2, now.subtract(const Duration(hours: 21)), (
          1,
          2,
        )),
        g('nrl-03-001', a, dT, 3, now.subtract(const Duration(hours: 20)), (
          2,
          2,
        )),
        g('nrl-03-002', b, cT, 3, now.subtract(const Duration(hours: 19)), (
          2,
          1,
        )),
      ];

      final comp2Games = <Game>[
        g('nrl-01-001', b, a, 1, now.subtract(const Duration(hours: 24)), (
          3,
          0,
        )),
        g('nrl-01-002', dT, cT, 1, now.subtract(const Duration(hours: 23)), (
          6,
          1,
        )),
        g('nrl-02-001', b, dT, 2, now.subtract(const Duration(hours: 22)), (
          2,
          0,
        )),
        g('nrl-02-002', a, cT, 2, now.subtract(const Duration(hours: 21)), (
          1,
          3,
        )),
        g('nrl-03-001', b, cT, 3, now.subtract(const Duration(hours: 20)), (
          4,
          2,
        )),
        g('nrl-03-002', a, dT, 3, now.subtract(const Duration(hours: 19)), (
          0,
          5,
        )),
      ];

      when(() => mockTeamsVM.groupedTeams).thenReturn({'nrl': teams});
      var getGamesCallCount = 0;
      when(() => mockGamesVM.getGames()).thenAnswer((_) async {
        getGamesCallCount++;
        return getGamesCallCount == 1 ? comp1Games : comp2Games;
      });

      final l1 = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(l1, isNotNull);

      final comp2 = DAUComp(
        dbkey: 'c2',
        name: 'Comp 2',
        aflFixtureJsonURL: Uri.parse('https://afl-2'),
        nrlFixtureJsonURL: Uri.parse('https://nrl-2'),
        daurounds: <DAURound>[],
      );
      vm.setSelectedCompForTest(comp2);

      final l2 = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(l2, isNotNull);
      expect(l2, isNot(same(l1)));
      verify(() => mockGamesVM.getGames()).called(2);
    });

    test('forceRecalculate bypasses cache', () async {
      final now = DateTime.now().toUtc();
      final a = t('nrl-a');
      final b = t('nrl-b');
      final cT = t('nrl-c');
      final dT = t('nrl-d');
      final teams = [a, b, cT, dT];

      final games = <Game>[
        g('nrl-01-001', a, b, 1, now.subtract(const Duration(hours: 24)), (
          1,
          0,
        )),
        g('nrl-01-002', cT, dT, 1, now.subtract(const Duration(hours: 23)), (
          2,
          3,
        )),
        g('nrl-02-001', a, cT, 2, now.subtract(const Duration(hours: 22)), (
          4,
          1,
        )),
        g('nrl-02-002', b, dT, 2, now.subtract(const Duration(hours: 21)), (
          1,
          2,
        )),
        g('nrl-03-001', a, dT, 3, now.subtract(const Duration(hours: 20)), (
          2,
          2,
        )),
        g('nrl-03-002', b, cT, 3, now.subtract(const Duration(hours: 19)), (
          2,
          1,
        )),
      ];

      when(() => mockGamesVM.getGames()).thenAnswer((_) async => games);
      when(() => mockTeamsVM.groupedTeams).thenReturn({'nrl': teams});

      final l1 = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(l1, isNotNull);

      final l2 = await vm.getOrCalculateLeagueLadder(
        League.nrl,
        forceRecalculate: true,
      );
      expect(l2, isNotNull);
      // First call + forced recompute => 2 total calls
      verify(() => mockGamesVM.getGames()).called(2);
    });

    test(
      'reuses in-flight ladder calculation for concurrent callers',
      () async {
        final now = DateTime.now().toUtc();
        final a = t('nrl-a');
        final b = t('nrl-b');
        final cT = t('nrl-c');
        final dT = t('nrl-d');
        final teams = [a, b, cT, dT];
        final games = <Game>[
          g('nrl-01-001', a, b, 1, now.subtract(const Duration(hours: 24)), (
            1,
            0,
          )),
          g('nrl-01-002', cT, dT, 1, now.subtract(const Duration(hours: 23)), (
            2,
            3,
          )),
          g('nrl-02-001', a, cT, 2, now.subtract(const Duration(hours: 22)), (
            4,
            1,
          )),
          g('nrl-02-002', b, dT, 2, now.subtract(const Duration(hours: 21)), (
            1,
            2,
          )),
          g('nrl-03-001', a, dT, 3, now.subtract(const Duration(hours: 20)), (
            2,
            2,
          )),
          g('nrl-03-002', b, cT, 3, now.subtract(const Duration(hours: 19)), (
            2,
            1,
          )),
        ];
        final completer = Completer<List<Game>>();

        when(() => mockTeamsVM.groupedTeams).thenReturn({'nrl': teams});
        when(() => mockGamesVM.getGames()).thenAnswer((_) => completer.future);

        final future1 = vm.getOrCalculateLeagueLadder(League.nrl);
        final future2 = vm.getOrCalculateLeagueLadder(League.nrl);

        completer.complete(games);

        final results = await Future.wait([future1, future2]);
        expect(results[0], isNotNull);
        expect(results[1], same(results[0]));
        verify(() => mockGamesVM.getGames()).called(1);
      },
    );

    test('returns null if there are no completed rounds yet', () async {
      final now = DateTime.now().toUtc();
      final a = t('nrl-a');
      final b = t('nrl-b');
      final teams = [a, b];

      // No rounds completed yet because the only round is still within the grace window.
      final games = <Game>[
        g('nrl-01-001', a, b, 1, now.subtract(const Duration(hours: 2)), (
          10,
          8,
        )),
      ];

      when(() => mockGamesVM.getGames()).thenAnswer((_) async => games);
      when(() => mockTeamsVM.groupedTeams).thenReturn({'nrl': teams});

      final ladder = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(ladder, isNull);
      expect(
        vm.getLeagueLadderAvailability(League.nrl),
        LeagueLadderAvailability.insufficientData,
      );

      final ladder2 = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(ladder2, isNull);
      verify(() => mockGamesVM.getGames()).called(1);
    });

    test('returns null when selectedDAUComp is null', () async {
      // New instance without selected comp
      final vm2 = DAUCompsViewModel(null, skipInit: true);
      vm2.gamesViewModel =
          mockGamesVM; // even if set, method should early-return

      final ladder = await vm2.getOrCalculateLeagueLadder(League.nrl);
      expect(ladder, isNull);
      verifyNever(() => mockGamesVM.getGames());
    });

    test('returns null when gamesViewModel is null', () async {
      // selected comp is set but gamesViewModel is not
      final comp = DAUComp(
        dbkey: 'c',
        name: 'Comp',
        aflFixtureJsonURL: Uri.parse('https://afl'),
        nrlFixtureJsonURL: Uri.parse('https://nrl'),
        daurounds: <DAURound>[],
      );
      vm.setSelectedCompForTest(comp);
      vm.gamesViewModel = null;

      final ladder = await vm.getOrCalculateLeagueLadder(League.nrl);
      expect(ladder, isNull);
    });
    test('a ladder finished after the selected comp changed is not cached '
        'for the new comp', () async {
      final now = DateTime.now().toUtc();
      final a = t('nrl-a');
      final b = t('nrl-b');
      final games = <Game>[
        g('nrl-01-001', a, b, 1, now.subtract(const Duration(hours: 24)), (
          1,
          0,
        )),
      ];
      final firstLoad = Completer<List<Game>>();
      var getGamesCalls = 0;
      when(() => mockTeamsVM.groupedTeams).thenReturn({
        'nrl': [a, b],
      });
      when(() => mockGamesVM.getGames()).thenAnswer((_) async {
        getGamesCalls++;
        return getGamesCalls == 1 ? firstLoad.future : games;
      });

      final staleLadder = vm.getOrCalculateLeagueLadder(League.nrl);
      vm.setSelectedCompForTest(
        DAUComp(
          dbkey: 'c2',
          name: 'Comp 2',
          aflFixtureJsonURL: Uri.parse('https://afl2'),
          nrlFixtureJsonURL: Uri.parse('https://nrl2'),
          daurounds: <DAURound>[],
        ),
      );
      firstLoad.complete(games);

      expect(await staleLadder, isNotNull);
      expect(
        vm.getLeagueLadderAvailability(League.nrl),
        isNot(LeagueLadderAvailability.ready),
      );
      expect(await vm.getOrCalculateLeagueLadder(League.nrl), isNotNull);
      expect(getGamesCalls, 2);
    });
    test(
      'an AFL ladder leaves out games after the AFL regular season ends',
      () async {
        final now = DateTime.now().toUtc();
        Team aflTeam(String key) =>
            Team(dbkey: key, name: key.toUpperCase(), league: League.afl);
        final a = aflTeam('afl-a');
        final b = aflTeam('afl-b');
        Game aflGame(String key, DateTime start, int home, int away) => Game(
          dbkey: key,
          league: League.afl,
          homeTeam: a,
          awayTeam: b,
          location: 'X',
          startTimeUTC: start,
          fixtureRoundNumber: 1,
          fixtureMatchNumber: 1,
          scoring: Scoring(homeTeamScore: home, awayTeamScore: away),
        );
        final cutoff = now.subtract(const Duration(days: 2));
        vm.setSelectedCompForTest(
          DAUComp(
            dbkey: 'c',
            name: 'Comp',
            aflFixtureJsonURL: Uri.parse('https://afl'),
            nrlFixtureJsonURL: Uri.parse('https://nrl'),
            daurounds: <DAURound>[],
            aflRegularCompEndDateUTC: cutoff,
          ),
        );
        vm.gamesViewModel = mockGamesVM;
        when(() => mockTeamsVM.groupedTeams).thenReturn({
          'afl': [a, b],
        });
        when(() => mockGamesVM.getGames()).thenAnswer(
          (_) async => [
            aflGame(
              'afl-01-001',
              cutoff.subtract(const Duration(days: 1)),
              80,
              60,
            ),
            aflGame(
              'afl-02-001',
              now.subtract(const Duration(days: 1)),
              60,
              80,
            ),
          ],
        );

        final ladder = await vm.getOrCalculateLeagueLadder(League.afl);

        expect(
          ladder?.teams.map((team) => (team.dbkey, team.played, team.won)),
          [('afl-a', 1, 1), ('afl-b', 1, 0)],
        );
      },
    );
  });
}
