import 'package:daufootytipping/constants/paths.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/comp_edit_check.dart';
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _FakeDauCompsRepository implements DauCompsRepository {
  Map<String, dynamic>? savedUpdates;

  @override
  Future<String> newCompKey(String daucompsPath) async => 'generated-key';

  @override
  Stream<DatabaseEvent> streamDauComps(String daucompsPath) =>
      const Stream.empty();

  @override
  Future<void> update(Map<String, dynamic> updates) async {
    savedUpdates = Map<String, dynamic>.from(updates);
  }
}

void main() {
  group('DauCompSaver', () {
    const aflUrl = 'https://example.com/afl.json';
    const nrlUrl = 'https://example.com/nrl.json';

    DAUComp comp({String? dbkey = 'comp-2026', List<DAURound>? rounds}) =>
        DAUComp(
          dbkey: dbkey,
          name: 'Test Comp',
          aflFixtureJsonURL: Uri.parse(aflUrl),
          nrlFixtureJsonURL: Uri.parse(nrlUrl),
          daurounds: rounds ?? const [],
        );

    test(
      'rejects save when fixture URL health check returns inactive',
      () async {
        var batchSaved = false;
        final saver = DauCompSaver(
          DauCompSaveContext(
            urlHealthChecker: UrlHealthChecker(
              remoteChecker: (_) async => false,
            ),
            storage: DauCompSaveStorage(
              createNewComp: (_) async {},
              saveBatch: () async => batchSaved = true,
              updateCompAttribute: (_, _, _) {},
              updateRoundAttribute: (_, _, _, _) {},
            ),
            downloadFixtures: (_) async => 'Downloaded',
            gamesViewModel: () => null,
            unassignedGames: () => const [],
          ),
        );

        final result = await saver.processAndSave(
          const DAUCompEdits(
            name: 'Test Comp',
            aflFixtureJsonURL: 'https://example.com/new-afl.json',
            nrlFixtureJsonURL: nrlUrl,
          ),
          existingComp: comp(),
          currentRounds: const [],
        );

        expect(result.success, isFalse);
        expect(result.message, "One or both of the URL's are not active");
        expect(batchSaved, isFalse);
      },
    );

    test('creates new comp, saves batch, and downloads fixtures', () async {
      final events = <String>[];
      final saver = DauCompSaver(
        DauCompSaveContext(
          urlHealthChecker: UrlHealthChecker(remoteChecker: (_) async => true),
          storage: DauCompSaveStorage(
            createNewComp: (created) async {
              created.dbkey = 'new-comp-key';
              events.add('create:${created.dbkey}');
            },
            saveBatch: () async => events.add('save'),
            updateCompAttribute: (_, _, _) {},
            updateRoundAttribute: (_, _, _, _) {},
          ),
          downloadFixtures: (created) async {
            events.add('download:${created.dbkey}');
            return 'Fixtures ready';
          },
          gamesViewModel: () => null,
          unassignedGames: () => const [],
        ),
      );

      final result = await saver.processAndSave(
        const DAUCompEdits(
          name: 'New Comp',
          aflFixtureJsonURL: aflUrl,
          nrlFixtureJsonURL: nrlUrl,
        ),
        existingComp: null,
        currentRounds: const [],
      );

      expect(result.success, isTrue);
      expect(result.message, 'Fixtures ready');
      expect(result.newComp?.dbkey, 'new-comp-key');
      expect(events, ['create:new-comp-key', 'save', 'download:new-comp-key']);
    });

    test(
      'queues comp and round overrides and downloads when dates change',
      () async {
        final compUpdates = <(String, String, Object?)>[];
        final roundUpdates = <(String, int, String, Object)>[];
        final mockGamesVm = _MockGamesViewModel();
        final existingComp = comp(
          rounds: [
            DAURound(
              dAUroundNumber: 1,
              firstGameKickOffUTC: DateTime.utc(2026, 3, 1, 10),
              lastGameKickOffUTC: DateTime.utc(2026, 3, 2, 10),
            ),
          ],
        );
        when(() => mockGamesVm.selectedDAUComp).thenReturn(existingComp);
        when(() => mockGamesVm.getGames()).thenAnswer((_) async => const []);

        final overrideDate = DateTime.utc(2026, 2, 27);
        final editedRound = DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 1, 10),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 2, 10),
          adminOverrideRoundStartDate: overrideDate,
        );

        final saver = DauCompSaver(
          DauCompSaveContext(
            urlHealthChecker: UrlHealthChecker(
              remoteChecker: (_) async => true,
            ),
            storage: DauCompSaveStorage(
              createNewComp: (_) async {},
              saveBatch: () async {},
              updateCompAttribute: (k, attr, val) =>
                  compUpdates.add((k, attr, val)),
              updateRoundAttribute: (k, roundNum, attr, val) =>
                  roundUpdates.add((k, roundNum, attr, val)),
            ),
            downloadFixtures: (_) async => 'Fixtures refreshed',
            gamesViewModel: () => mockGamesVm,
            unassignedGames: () => [
              Game(
                dbkey: 'nrl-01-001',
                league: League.nrl,
                homeTeam: Team(dbkey: 'h', name: 'H', league: League.nrl),
                awayTeam: Team(dbkey: 'a', name: 'A', league: League.nrl),
                location: 'X',
                startTimeUTC: DateTime.utc(2026, 3, 1, 12),
                fixtureRoundNumber: 1,
                fixtureMatchNumber: 1,
                scoring: Scoring(homeTeamScore: 10, awayTeamScore: 4),
              ),
            ],
          ),
        );

        final result = await saver.processAndSave(
          const DAUCompEdits(
            name: 'Renamed Comp',
            aflFixtureJsonURL: aflUrl,
            nrlFixtureJsonURL: nrlUrl,
          ),
          existingComp: existingComp,
          currentRounds: [editedRound],
          initialRoundStartOverrides: const {1: null},
        );

        expect(result.success, isTrue);
        expect(result.message, 'DAUComp record saved. Fixtures refreshed');
        expect(
          compUpdates,
          contains(('comp-2026', compNameKey, 'Renamed Comp')),
        );
        expect(roundUpdates, [
          (
            'comp-2026',
            1,
            adminOverrideRoundStartDateKey,
            overrideDate.toIso8601String(),
          ),
        ]);
      },
    );
  });

  group('DauCompAttributeStore', () {
    test('stages round/comp attributes, allocates new comp keys, and saves batch', () async {
      final repo = _FakeDauCompsRepository();
      final store = DauCompAttributeStore(repo);

      await store.saveBatch(Future.value());
      expect(repo.savedUpdates, isNull);

      store.updateRoundAttribute('c1', 2, 'roundStartDate', '2026-03-01');
      store.updateCompAttribute('c1', 'name', 'Comp 1');

      final newComp = DAUComp(
        name: 'New',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
        daurounds: const [],
      );
      await store.newDAUComp(newComp);
      expect(newComp.dbkey, 'generated-key');

      await expectLater(store.newDAUComp(newComp), throwsA(isA<String>()));

      await store.saveBatch(Future.value());
      expect(
        repo.savedUpdates?['$daucompsPath/c1/$combinedRoundsPath/1/roundStartDate'],
        '2026-03-01',
      );
      expect(repo.savedUpdates?['$daucompsPath/c1/name'], 'Comp 1');
      expect(
        repo.savedUpdates?['$daucompsPath/generated-key/$compNameKey'],
        'New',
      );
    });
  });
}
