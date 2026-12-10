import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import 'package:daufootytipping/services/admin_function_endpoints.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';

class MockGamesViewModel extends Mock implements GamesViewModel {}

void main() {
  group('DAUCompsViewModel (characterization)', () {
    test('groupGamesIntoLeagues splits and sorts games', () {
      final vm = DAUCompsViewModel(null, false, skipInit: true);

      final nrlHome = Team(
        dbkey: 'nrl-home',
        name: 'NRL Home',
        league: League.nrl,
      );
      final nrlAway = Team(
        dbkey: 'nrl-away',
        name: 'NRL Away',
        league: League.nrl,
      );
      final aflHome = Team(
        dbkey: 'afl-home',
        name: 'AFL Home',
        league: League.afl,
      );
      final aflAway = Team(
        dbkey: 'afl-away',
        name: 'AFL Away',
        league: League.afl,
      );

      final games = <Game>[
        Game(
          dbkey: 'nrl-01-002',
          league: League.nrl,
          homeTeam: nrlHome,
          awayTeam: nrlAway,
          location: 'Suncorp',
          startTimeUTC: DateTime.parse('2025-01-01T12:00:00Z'),
          fixtureRoundNumber: 1,
          fixtureMatchNumber: 2,
        ),
        Game(
          dbkey: 'nrl-01-001',
          league: League.nrl,
          homeTeam: nrlHome,
          awayTeam: nrlAway,
          location: 'Suncorp',
          startTimeUTC: DateTime.parse('2025-01-01T10:00:00Z'),
          fixtureRoundNumber: 1,
          fixtureMatchNumber: 1,
        ),
        Game(
          dbkey: 'afl-01-002',
          league: League.afl,
          homeTeam: aflHome,
          awayTeam: aflAway,
          location: 'MCG',
          startTimeUTC: DateTime.parse('2025-01-02T08:00:00Z'),
          fixtureRoundNumber: 1,
          fixtureMatchNumber: 2,
        ),
        Game(
          dbkey: 'afl-01-001',
          league: League.afl,
          homeTeam: aflHome,
          awayTeam: aflAway,
          location: 'MCG',
          startTimeUTC: DateTime.parse('2025-01-02T06:00:00Z'),
          fixtureRoundNumber: 1,
          fixtureMatchNumber: 1,
        ),
      ];

      final round = DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: DateTime.parse('2025-01-01T00:00:00Z'),
        lastGameKickOffUTC: DateTime.parse('2025-01-03T00:00:00Z'),
        games: games,
      );

      final grouped = vm.groupGamesIntoLeagues(round);

      expect(grouped[League.nrl]?.length, 2);
      expect(grouped[League.afl]?.length, 2);

      // Verify intra-league sorting by start time then match number
      expect(grouped[League.nrl]?[0].fixtureMatchNumber, 1);
      expect(grouped[League.nrl]?[1].fixtureMatchNumber, 2);
      expect(grouped[League.afl]?[0].fixtureMatchNumber, 1);
      expect(grouped[League.afl]?[1].fixtureMatchNumber, 2);
    });

    test(
      'groupGamesIntoLeagues returns defensive copies for cached results',
      () {
        final vm = DAUCompsViewModel(null, false, skipInit: true);

        final nrlHome = Team(
          dbkey: 'nrl-home',
          name: 'NRL Home',
          league: League.nrl,
        );
        final nrlAway = Team(
          dbkey: 'nrl-away',
          name: 'NRL Away',
          league: League.nrl,
        );

        final round = DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.parse('2025-01-01T00:00:00Z'),
          lastGameKickOffUTC: DateTime.parse('2025-01-03T00:00:00Z'),
          games: [
            Game(
              dbkey: 'nrl-01-001',
              league: League.nrl,
              homeTeam: nrlHome,
              awayTeam: nrlAway,
              location: 'Suncorp',
              startTimeUTC: DateTime.parse('2025-01-01T10:00:00Z'),
              fixtureRoundNumber: 1,
              fixtureMatchNumber: 1,
            ),
          ],
        );

        final firstGrouped = vm.groupGamesIntoLeagues(round);
        (firstGrouped[League.nrl] ?? fail('No NRL group')).clear();

        final secondGrouped = vm.groupGamesIntoLeagues(round);

        expect(secondGrouped[League.nrl]?.length, 1);
      },
    );

    test('updateRoundAttribute writes correct update path', () {
      final vm = DAUCompsViewModel(null, false, skipInit: true);

      vm.updateRoundAttribute(
        'comp123',
        2,
        'roundStartDate',
        '2025-01-01T00:00:00Z',
      );

      // roundNumber is 1-based; storage uses 0-based index
      final key = '/AllDAUComps/comp123/combinedRounds2/1/roundStartDate';
      expect(vm.updates.containsKey(key), isTrue);
      expect(vm.updates[key], '2025-01-01T00:00:00Z');
    });

    test('updateCompAttribute writes correct update path', () {
      final vm = DAUCompsViewModel(null, false, skipInit: true);

      vm.updateCompAttribute('comp123', 'name', 'My Comp');
      final key = '/AllDAUComps/comp123/name';
      expect(vm.updates.containsKey(key), isTrue);
      expect(vm.updates[key], 'My Comp');
    });

    test('configured cloud functions URL follows the provider value', () {
      String? configuredUrl = 'https://first.example.com';
      final vm = DAUCompsViewModel(
        null,
        false,
        skipInit: true,
        endpoints: AdminFunctionEndpoints(
          baseURLOverride: 'not-a-url',
          baseURLProvider: () => configuredUrl,
        ),
      );

      expect(vm.endpoints.baseURL, 'https://first.example.com');

      configuredUrl = 'https://second.example.com';

      expect(vm.endpoints.baseURL, 'https://second.example.com');
    });

    test('with no override given, the default override wins over the '
        'configured URLs', () {
      final vm = DAUCompsViewModel(
        null,
        false,
        skipInit: true,
        endpoints: AdminFunctionEndpoints(
          baseURLProvider: () => 'https://config.example.com',
          rescoreURLProvider: () => 'https://rescore.example.com',
          checkFixtureUrlURLProvider: () => 'https://check.example.com',
        ),
      );
      final defaultOverride = AdminFunctionEndpoints.defaultOverride();

      expect(defaultOverride, isNotNull);
      expect(vm.endpoints.baseURL, defaultOverride);
      expect(vm.endpoints.rescoreURL, defaultOverride);
      expect(vm.endpoints.checkFixtureUrlURL, defaultOverride);
    });

    test('configured scoring URL follows its dedicated provider', () {
      String? configuredUrl = 'https://rescore-one.example.com';
      final vm = DAUCompsViewModel(
        null,
        false,
        skipInit: true,
        endpoints: AdminFunctionEndpoints(
          baseURLOverride: 'not-a-url',
          rescoreURLProvider: () => configuredUrl,
        ),
      );

      expect(vm.endpoints.rescoreURL, 'https://rescore-one.example.com');

      configuredUrl = 'https://rescore-two.example.com';

      expect(vm.endpoints.rescoreURL, 'https://rescore-two.example.com');
    });

    test('configured check-fixture-url URL follows its dedicated provider', () {
      String? configuredUrl = 'https://check-one.example.com';
      final vm = DAUCompsViewModel(
        null,
        false,
        skipInit: true,
        endpoints: AdminFunctionEndpoints(
          baseURLOverride: 'not-a-url',
          checkFixtureUrlURLProvider: () => configuredUrl,
        ),
      );

      expect(vm.endpoints.checkFixtureUrlURL, 'https://check-one.example.com');

      configuredUrl = 'https://check-two.example.com';

      expect(vm.endpoints.checkFixtureUrlURL, 'https://check-two.example.com');
    });

    test(
      'backend rescore loads a URL when the provider is not ready',
      () async {
        var loadCount = 0;
        final vm = DAUCompsViewModel(
          null,
          false,
          skipInit: true,
          endpoints: AdminFunctionEndpoints(
            baseURLOverride: 'not-a-url',
            rescoreURLProvider: () => null,
            rescoreURLLoader: () async {
              loadCount += 1;
              return 'not-a-url';
            },
          ),
        );
        final comp = DAUComp(
          dbkey: 'comp-2026',
          name: 'Test Comp',
          aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
          nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
          daurounds: const [],
        );

        await expectLater(vm.rescoreWithBackend(comp), throwsStateError);
        expect(loadCount, 1);
      },
    );

    test('deployed callable URL remains a complete service URL', () {
      const configuredUrl =
          'https://admin-scoring-rescore-example.as.a.run.app';

      expect(
        DAUCompsViewModel.deployedAdminCallableURL(configuredUrl),
        configuredUrl,
      );
    });

    test('fixture download throws when no backend URL is configured, instead of importing in the client', () async {
      final comp = DAUComp(
        dbkey: 'comp-2026',
        name: 'Test Comp',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
        daurounds: const [],
      );
      final gamesViewModel = MockGamesViewModel();
      when(() => gamesViewModel.selectedDAUComp).thenReturn(comp);
      final vm = DAUCompsViewModel(
        null,
        false,
        skipInit: true,
        endpoints: AdminFunctionEndpoints(
          baseURLOverride: 'not-a-url',
          baseURLProvider: () => null,
        ),
      );
      vm.gamesViewModel = gamesViewModel;
      vm.completeInitialDAUCompLoadForTest();
      vm.completeOtherViewModelsForTest();

      await expectLater(vm.getNetworkFixtureData(comp), throwsStateError);

      expect(vm.isDownloading, isFalse);
      expect(vm.lastFixtureDownloadRanViaCloudFunction, isFalse);
    });

    test(
      'backend rescore uses the cached address without loading one',
      () async {
        var loadCount = 0;
        final vm = DAUCompsViewModel(
          null,
          false,
          skipInit: true,
          endpoints: AdminFunctionEndpoints(
            baseURLOverride: 'not-a-url',
            rescoreURLProvider: () => 'https://rescore.example.com',
            rescoreURLLoader: () async {
              loadCount += 1;
              return null;
            },
          ),
        );
        final comp = DAUComp(
          dbkey: 'comp-2026',
          name: 'Test Comp',
          aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
          nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
          daurounds: const [],
        );

        // The call itself fails here, with no Firebase app to make it.
        await expectLater(
          vm.rescoreWithBackend(comp),
          throwsA(isNot(isA<StateError>())),
        );
        expect(loadCount, 0);
      },
    );

    test(
      'fixture download with a configured address starts the download',
      () async {
        final comp = DAUComp(
          dbkey: 'comp-2026',
          name: 'Test Comp',
          aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
          nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
          daurounds: const [],
        );
        final vm = DAUCompsViewModel(
          null,
          false,
          skipInit: true,
          endpoints: AdminFunctionEndpoints(
            baseURLOverride: 'not-a-url',
            baseURLProvider: () => 'https://fixture.example.com',
          ),
        );
        vm.completeInitialDAUCompLoadForTest();
        final downloading = <bool>[];
        vm.addListener(() => downloading.add(vm.isDownloading));

        // The call itself fails here, with no Firebase app to make it.
        await expectLater(
          vm.getNetworkFixtureData(comp),
          throwsA(isNot(isA<StateError>())),
        );
        expect(downloading, [true, false]);
      },
    );

    test('cloudFunctionFixtureDownloadMessage handles response shapes', () {
      expect(
        DAUCompsViewModel.cloudFunctionFixtureDownloadMessage({
          'success': true,
          'message': 'Downloaded fixtures',
        }),
        'Downloaded fixtures',
      );
      expect(
        DAUCompsViewModel.cloudFunctionFixtureDownloadMessage({
          'success': true,
        }),
        'Successfully updated fixtures via Cloud Function',
      );
      expect(
        DAUCompsViewModel.cloudFunctionFixtureDownloadMessage(null),
        'Successfully updated fixtures via Cloud Function',
      );
    });
  });
}
