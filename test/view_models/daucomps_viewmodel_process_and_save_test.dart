import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
import 'package:daufootytipping/view_models/daucomps_collaborators.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:test/test.dart';

class _FakeDauCompsRepository implements DauCompsRepository {
  _FakeDauCompsRepository({this.newKey});

  final String? newKey;
  Map<String, dynamic>? capturedUpdates;

  @override
  Stream<DatabaseEvent> streamDauComps(String daucompsPath) =>
      const Stream.empty();

  @override
  Future<void> update(Map<String, dynamic> updates) async {
    capturedUpdates = updates;
  }

  @override
  Future<String> newCompKey(String daucompsPath) async =>
      newKey ?? (throw UnimplementedError('no key was given for a new comp'));
}

void main() {
  group('DAUCompsViewModel.processAndSaveDauComp', () {
    test('editing only the end date on an existing comp skips the URL health '
        'check, saves successfully, persists the new dates, and runs fixture download', () async {
      final repo = _FakeDauCompsRepository();
      DAUComp? downloadedComp;
      final vm = DAUCompsViewModel(
        null,
        true,
        skipInit: true,
        repo: repo,
        collaborators: DauCompsCollaborators(
          networkFixtureDownloader: (comp) async {
            downloadedComp = comp;
            return 'Fixture download succeeded';
          },
          urlHealthChecker: UrlHealthChecker(
            remoteChecker: (_) async {
              fail(
                'URL health check should be skipped when the fixture URLs '
                'are unchanged from the saved comp',
              );
            },
          ),
        ),
      );
      vm.completeInitialDAUCompLoadForTest();

      final existingComp = DAUComp(
        dbkey: 'comp-2026',
        name: 'Test Comp',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl.json'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl.json'),
        daurounds: const [],
      );
      final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);

      final result = await vm.processAndSaveDauComp(
        baseline: baseline,
        draft: baseline.copyWith(
          regularCompEndDates: (nrl: '2026-08-31', afl: '2026-09-01'),
        ),
        existingComp: existingComp,
      );

      expect(result.success, isTrue);
      expect(
        result.message,
        'DAUComp record saved. Fixture download succeeded',
      );
      expect(downloadedComp, same(existingComp));

      final updates = repo.capturedUpdates;
      expect(updates, isNotNull);
      expect(
        (updates ??
            fail(
              'No competition updates were captured',
            ))['/AllDAUComps/comp-2026/nrlRegularCompEndDateUTC'],
        '2026-08-31T00:00:00.000Z',
      );
      expect(
        updates['/AllDAUComps/comp-2026/aflRegularCompEndDateUTC'],
        '2026-09-01T00:00:00.000Z',
      );
    });

    test(
      'editing only the name skips fixture download and returns save message',
      () async {
        final repo = _FakeDauCompsRepository();
        var downloadCalled = false;
        final vm = DAUCompsViewModel(
          null,
          true,
          skipInit: true,
          repo: repo,
          collaborators: DauCompsCollaborators(
            networkFixtureDownloader: (_) async {
              downloadCalled = true;
              return 'should not run';
            },
          ),
        );
        vm.completeInitialDAUCompLoadForTest();

        final existingComp = DAUComp(
          dbkey: 'comp-2026',
          name: 'Old Name',
          aflFixtureJsonURL: Uri.parse('https://example.com/afl.json'),
          nrlFixtureJsonURL: Uri.parse('https://example.com/nrl.json'),
          daurounds: const [],
        );
        final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);

        final result = await vm.processAndSaveDauComp(
          baseline: baseline,
          draft: baseline.copyWith(name: 'New Name'),
          existingComp: existingComp,
        );

        expect(result.success, isTrue);
        expect(result.message, 'DAUComp record saved');
        expect(downloadCalled, isFalse);
        expect(
          repo.capturedUpdates?['/AllDAUComps/comp-2026/name'],
          'New Name',
        );
      },
    );

    test('reports failed post-save fixture download separately while preserving saved updates', () async {
      final repo = _FakeDauCompsRepository();
      final vm = DAUCompsViewModel(
        null,
        true,
        skipInit: true,
        repo: repo,
        collaborators: DauCompsCollaborators(
          networkFixtureDownloader: (_) async {
            throw StateError('network timeout');
          },
        ),
      );
      vm.completeInitialDAUCompLoadForTest();

      final existingComp = DAUComp(
        dbkey: 'comp-2026',
        name: 'Test Comp',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl.json'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl.json'),
        daurounds: const [],
      );
      final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);

      final result = await vm.processAndSaveDauComp(
        baseline: baseline,
        draft: baseline.copyWith(
          regularCompEndDates: (nrl: '2026-08-31', afl: ''),
        ),
        existingComp: existingComp,
      );

      expect(repo.capturedUpdates, isNotNull);
      expect(result.success, isFalse);
      expect(
        result.message,
        startsWith('DAUComp record saved, but fixture download failed:'),
      );
      expect(result.message, contains('network timeout'));
    });

    test('a new comp created from the admin page, which opens with no comp '
        'shown, saves and downloads its fixture', () async {
      final repo = _FakeDauCompsRepository(newKey: 'comp-2027');
      DAUComp? downloadedComp;
      final vm = DAUCompsViewModel(
        null,
        true,
        skipInit: true,
        repo: repo,
        collaborators: DauCompsCollaborators(
          urlHealthChecker: UrlHealthChecker(remoteChecker: (_) async => true),
          networkFixtureDownloader: (comp) async {
            downloadedComp = comp;
            return 'Fixture download succeeded';
          },
        ),
      );
      vm.completeInitialDAUCompLoadForTest();

      final result = await vm
          .processAndSaveDauComp(
            baseline: CompDraft(),
            draft: CompDraft(
              name: 'DAU 2027',
              aflFixtureJsonURL: 'https://example.com/afl-2027',
              nrlFixtureJsonURL: 'https://example.com/nrl-2027',
            ),
            existingComp: null,
          )
          .timeout(
            const Duration(seconds: 2),
            onTimeout: () => const CompSaveOutcome.failed('timed out'),
          );

      expect(result.success, isTrue);
      expect(downloadedComp?.dbkey, 'comp-2027');
    });

    test('a cutoff the form cannot read fails the save rather than '
        'throwing', () async {
      final vm = DAUCompsViewModel(
        null,
        true,
        skipInit: true,
        repo: _FakeDauCompsRepository(newKey: 'comp-2027'),
        collaborators: DauCompsCollaborators(
          urlHealthChecker: UrlHealthChecker(remoteChecker: (_) async => true),
          networkFixtureDownloader: (_) async => 'Fixture download succeeded',
        ),
      );
      vm.completeInitialDAUCompLoadForTest();

      final existingComp = DAUComp(
        dbkey: 'comp-2027',
        name: 'DAU 2027',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl-2027'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl-2027'),
        daurounds: const [],
      );
      final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);

      final result = await vm.processAndSaveDauComp(
        baseline: baseline,
        draft: baseline.copyWith(
          regularCompEndDates: (nrl: '2027-9-6', afl: ''),
        ),
        existingComp: existingComp,
      );

      expect(result.success, isFalse);
    });

    test('an override moved to 0:00 UTC on the same date is not a round start '
        'change, so no fixture download runs', () async {
      final repo = _FakeDauCompsRepository();
      var downloadCalls = 0;
      final vm = DAUCompsViewModel(
        null,
        true,
        skipInit: true,
        repo: repo,
        collaborators: DauCompsCollaborators(
          networkFixtureDownloader: (_) async {
            downloadCalls++;
            return 'Download complete';
          },
        ),
      );
      vm.completeInitialDAUCompLoadForTest();

      final legacyTimedOverride = DateTime.utc(2026, 3, 1, 5, 0);
      final round1 = DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: DateTime.utc(2026, 3, 1, 17, 0),
        lastGameKickOffUTC: DateTime.utc(2026, 3, 1, 23, 0),
        adminOverrideRoundStartDate: DateTime.utc(2026, 3, 1),
      );
      final existingComp = DAUComp(
        dbkey: 'comp-2026',
        name: 'Test Comp 2026',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl.json'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl.json'),
        daurounds: [round1],
      );
      final baseline = CompDraft.fromComp(
        existingComp,
        isSavedActive: false,
      ).copyWith(roundStartOverrides: {1: legacyTimedOverride});
      final draft = CompDraft.fromComp(existingComp, isSavedActive: false);

      final result = await vm.processAndSaveDauComp(
        baseline: baseline,
        draft: draft,
        existingComp: existingComp,
        baseRounds: existingComp.daurounds,
      );

      expect(result.success, isTrue);
      expect(result.message, 'DAUComp record saved');
      expect(downloadCalls, 0);
    });
  });
}
