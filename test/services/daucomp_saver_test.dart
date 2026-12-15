import 'package:daufootytipping/constants/paths.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:test/test.dart';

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
        final existingComp = comp();
        final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);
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
          ),
        );

        final result = await saver.processAndSave(
          baseline: baseline,
          draft: baseline.copyWith(
            aflFixtureJsonURL: 'https://example.com/new-afl.json',
          ),
          existingComp: existingComp,
        );

        expect(result.status, CompSaveStatus.failed);
        expect(result.success, isFalse);
        expect(result.message, "One or both of the URL's are not active");
        expect(batchSaved, isFalse);
      },
    );

    test(
      'creates new comp, saves batch, notifies, and downloads fixtures',
      () async {
        final events = <String>[];
        final saver = DauCompSaver(
          DauCompSaveContext(
            urlHealthChecker: UrlHealthChecker(
              remoteChecker: (_) async => true,
            ),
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
          ),
        );

        final result = await saver.processAndSave(
          baseline: CompDraft(),
          draft: CompDraft(
            name: 'New Comp',
            aflFixtureJsonURL: aflUrl,
            nrlFixtureJsonURL: nrlUrl,
          ),
          existingComp: null,
          onCompSaved: (key) async => events.add('onCompSaved:$key'),
        );

        expect(result.status, CompSaveStatus.saved);
        expect(result.success, isTrue);
        expect(result.message, 'Fixtures ready');
        expect(result.newComp?.dbkey, 'new-comp-key');
        expect(events, [
          'create:new-comp-key',
          'save',
          'onCompSaved:new-comp-key',
          'download:new-comp-key',
        ]);
      },
    );

    test('queues comp and round overrides, notifies before download, and downloads when dates change', () async {
      final compUpdates = <(String, String, Object?)>[];
      final roundUpdates = <(String, int, String, Object)>[];
      final events = <String>[];
      final existingComp = comp(
        rounds: [
          DAURound(
            dAUroundNumber: 1,
            firstGameKickOffUTC: DateTime.utc(2026, 3, 1, 10),
            lastGameKickOffUTC: DateTime.utc(2026, 3, 2, 10),
          ),
        ],
      );
      final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);
      final overrideDate = DateTime.utc(2026, 2, 27);

      final saver = DauCompSaver(
        DauCompSaveContext(
          urlHealthChecker: UrlHealthChecker(remoteChecker: (_) async => true),
          storage: DauCompSaveStorage(
            createNewComp: (_) async {},
            saveBatch: () async => events.add('save'),
            updateCompAttribute: (k, attr, val) =>
                compUpdates.add((k, attr, val)),
            updateRoundAttribute: (k, roundNum, attr, val) =>
                roundUpdates.add((k, roundNum, attr, val)),
          ),
          downloadFixtures: (saved) async {
            events.add('download:${saved.dbkey}');
            return 'Fixtures refreshed';
          },
        ),
      );

      final result = await saver.processAndSave(
        baseline: baseline,
        draft: baseline.copyWith(
          name: 'Renamed Comp',
          roundStartOverrides: {1: overrideDate},
        ),
        existingComp: existingComp,
        baseRounds: existingComp.daurounds,
        onCompSaved: (key) async => events.add('onCompSaved:$key'),
      );

      expect(result.status, CompSaveStatus.saved);
      expect(result.success, isTrue);
      expect(result.message, 'DAUComp record saved. Fixtures refreshed');
      expect(events, ['save', 'onCompSaved:comp-2026', 'download:comp-2026']);
      expect(compUpdates, contains(('comp-2026', compNameKey, 'Renamed Comp')));
      expect(roundUpdates, [
        (
          'comp-2026',
          1,
          adminOverrideRoundStartDateKey,
          overrideDate.toIso8601String(),
        ),
      ]);
    });

    test('saves rename without downloading fixtures while still invoking onCompSaved', () async {
      final events = <String>[];
      var downloadCalled = false;
      final existingComp = comp();
      final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);
      final saver = DauCompSaver(
        DauCompSaveContext(
          urlHealthChecker: UrlHealthChecker(remoteChecker: (_) async => true),
          storage: DauCompSaveStorage(
            createNewComp: (_) async {},
            saveBatch: () async => events.add('save'),
            updateCompAttribute: (_, _, _) {},
            updateRoundAttribute: (_, _, _, _) {},
          ),
          downloadFixtures: (_) async {
            downloadCalled = true;
            return 'unexpected';
          },
        ),
      );

      final result = await saver.processAndSave(
        baseline: baseline,
        draft: baseline.copyWith(name: 'Only Renamed'),
        existingComp: existingComp,
        onCompSaved: (key) async => events.add('onCompSaved:$key'),
      );

      expect(result.status, CompSaveStatus.saved);
      expect(result.recordSaved, isTrue);
      expect(result.message, 'DAUComp record saved');
      expect(downloadCalled, isFalse);
      expect(events, ['save', 'onCompSaved:comp-2026']);
    });

    test('stages only changed attributes and changed round overrides, protecting concurrent edits', () async {
      final compUpdates = <(String, String, Object?)>[];
      final roundUpdates = <(String, int, String, Object)>[];
      final existingComp = comp(
        rounds: [
          DAURound(
            dAUroundNumber: 1,
            firstGameKickOffUTC: DateTime.utc(2026, 3, 1, 10),
            lastGameKickOffUTC: DateTime.utc(2026, 3, 2, 10),
            adminOverrideRoundStartDate: DateTime.utc(2026, 2, 27),
          ),
          DAURound(
            dAUroundNumber: 2,
            firstGameKickOffUTC: DateTime.utc(2026, 3, 8, 10),
            lastGameKickOffUTC: DateTime.utc(2026, 3, 9, 10),
            adminOverrideRoundStartDate: DateTime.utc(2026, 3, 6),
          ),
        ],
      );
      final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);
      final saver = DauCompSaver(
        DauCompSaveContext(
          urlHealthChecker: UrlHealthChecker(remoteChecker: (_) async => true),
          storage: DauCompSaveStorage(
            createNewComp: (_) async {},
            saveBatch: () async {},
            updateCompAttribute: (k, attr, val) =>
                compUpdates.add((k, attr, val)),
            updateRoundAttribute: (k, roundNum, attr, val) =>
                roundUpdates.add((k, roundNum, attr, val)),
          ),
          downloadFixtures: (_) async => 'Fixtures refreshed',
        ),
      );

      final result = await saver.processAndSave(
        baseline: baseline,
        draft: baseline.copyWith(
          name: 'Renamed Only',
          roundStartOverrides: {
            1: DateTime.utc(2026, 2, 26),
            2: baseline.roundStartOverrides[2],
          },
        ),
        existingComp: existingComp,
        baseRounds: existingComp.daurounds,
      );

      expect(result.status, CompSaveStatus.saved);
      expect(compUpdates, [('comp-2026', compNameKey, 'Renamed Only')]);
      expect(roundUpdates, [
        (
          'comp-2026',
          1,
          adminOverrideRoundStartDateKey,
          DateTime.utc(2026, 2, 26).toIso8601String(),
        ),
      ]);
    });

    test(
      'preserves newComp and recordSaved when new-comp fixture download fails',
      () async {
        final saver = DauCompSaver(
          DauCompSaveContext(
            urlHealthChecker: UrlHealthChecker(
              remoteChecker: (_) async => true,
            ),
            storage: DauCompSaveStorage(
              createNewComp: (created) async => created.dbkey = 'new-comp-key',
              saveBatch: () async {},
              updateCompAttribute: (_, _, _) {},
              updateRoundAttribute: (_, _, _, _) {},
            ),
            downloadFixtures: (_) async => throw StateError('download failed'),
          ),
        );

        final result = await saver.processAndSave(
          baseline: CompDraft(),
          draft: CompDraft(
            name: 'New Comp',
            aflFixtureJsonURL: aflUrl,
            nrlFixtureJsonURL: nrlUrl,
          ),
          existingComp: null,
        );

        expect(result.status, CompSaveStatus.failed);
        expect(result.recordSaved, isTrue);
        expect(result.newComp?.dbkey, 'new-comp-key');
        expect(
          result.message,
          startsWith('DAUComp record saved, but fixture download failed:'),
        );
      },
    );
  });

  group('DauCompAttributeStore', () {
    test('stages round/comp attributes, allocates new comp keys, and clears updates on saveBatch', () async {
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
      expect(store.updates, isEmpty);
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
