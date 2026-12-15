import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/admin_comp_functions.dart';
import 'package:daufootytipping/services/admin_function_endpoints.dart';
import 'package:daufootytipping/services/comp_admin_actions.dart';
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockAdminCompFunctions extends Mock implements AdminCompFunctions {}

class _FakeDauCompsRepository implements DauCompsRepository {
  _FakeDauCompsRepository({this.newKey});

  final String? newKey;
  Map<String, Object?>? capturedUpdates;

  /// Runs while the write is in flight, as the comps listener may.
  void Function()? duringUpdate;

  @override
  Stream<DatabaseEvent> streamDauComps(String daucompsPath) =>
      const Stream.empty();

  @override
  Future<void> update(Map<String, dynamic> updates) async {
    capturedUpdates = updates;
    duringUpdate?.call();
  }

  @override
  Future<String> newCompKey(String daucompsPath) async =>
      newKey ?? (throw StateError('no key was given for a new comp'));
}

const String _aflUrl = 'https://example.com/afl.json';
const String _nrlUrl = 'https://example.com/nrl.json';

DAURound _round(int roundNumber, DateTime firstKickOff) => DAURound(
  dAUroundNumber: roundNumber,
  firstGameKickOffUTC: firstKickOff,
  lastGameKickOffUTC: firstKickOff.add(const Duration(days: 1)),
);

DAUComp _comp({String? dbkey = 'comp-2026', List<DAURound>? rounds}) => DAUComp(
  dbkey: dbkey,
  name: 'Test Comp',
  aflFixtureJsonURL: Uri.parse(_aflUrl),
  nrlFixtureJsonURL: Uri.parse(_nrlUrl),
  daurounds: rounds ?? const [],
);

void main() {
  late _FakeDauCompsRepository repo;
  late _MockAdminCompFunctions functions;
  late List<String?> downloadedKeys;
  late Future<String> Function() download;

  setUp(() {
    repo = _FakeDauCompsRepository(newKey: 'comp-2027');
    functions = _MockAdminCompFunctions();
    downloadedKeys = [];
    download = () async => 'Download complete';
    when(
      () =>
          functions.downloadFixtures(any(), onStarted: any(named: 'onStarted')),
    ).thenAnswer((invocation) {
      downloadedKeys.add(invocation.positionalArguments.first as String?);
      (invocation.namedArguments[#onStarted] as void Function())();
      return download();
    });
  });

  CompAdminActions actions({Future<bool> Function(Uri url)? urlChecker}) {
    final result = CompAdminActions(
      functions: functions,
      repo: repo,
      urlHealthChecker: UrlHealthChecker(
        remoteChecker: urlChecker ?? (_) async => true,
      ),
    );
    addTearDown(result.dispose);
    return result;
  }

  group('save', () {
    Future<CompSaveOutcome> save(
      CompAdminActions target, {
      DAUComp? existingComp,
      Map<int, DateTime?> roundStartOverrides = const {},
      String aflCutoff = '',
      String aflUrl = _aflUrl,
    }) {
      final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);
      final draft = baseline.copyWith(
        name: 'Test Comp',
        aflFixtureJsonURL: aflUrl,
        nrlFixtureJsonURL: _nrlUrl,
        regularCompEndDates: (nrl: '', afl: aflCutoff),
        roundStartOverrides: roundStartOverrides.isEmpty
            ? baseline.roundStartOverrides
            : roundStartOverrides,
      );
      return target.save(
        baseline: baseline,
        draft: draft,
        existingComp: existingComp,
        baseRounds: existingComp?.daurounds ?? const [],
      );
    }

    test('editing only the end dates skips the URL check, saves the dates '
        'and downloads the fixture', () async {
      final target = actions(
        urlChecker: (_) async =>
            fail('unchanged fixture URLs should not be checked'),
      );
      final existingComp = _comp();
      final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);

      final result = await target.save(
        baseline: baseline,
        draft: baseline.copyWith(
          regularCompEndDates: (nrl: '2026-08-31', afl: '2026-09-01'),
        ),
        existingComp: existingComp,
      );

      expect(
        (result.success, result.message),
        (true, 'DAUComp record saved. Download complete'),
      );
      expect(downloadedKeys, ['comp-2026']);
      expect(repo.capturedUpdates, {
        '/AllDAUComps/comp-2026/nrlRegularCompEndDateUTC':
            '2026-08-31T00:00:00.000Z',
        '/AllDAUComps/comp-2026/aflRegularCompEndDateUTC':
            '2026-09-01T00:00:00.000Z',
      });
    });

    test('editing only the name skips the fixture download', () async {
      final existingComp = _comp();
      final baseline = CompDraft.fromComp(existingComp, isSavedActive: false);

      final result = await actions().save(
        baseline: baseline,
        draft: baseline.copyWith(name: 'New Name'),
        existingComp: existingComp,
      );

      expect((result.success, result.message), (true, 'DAUComp record saved'));
      expect(downloadedKeys, isEmpty);
      expect(repo.capturedUpdates, {'/AllDAUComps/comp-2026/name': 'New Name'});
    });

    test('a failed download after the write is reported, and the write '
        'stands', () async {
      download = () async => throw StateError('network timeout');

      final result = await save(
        actions(),
        existingComp: _comp(),
        aflCutoff: '2026-09-01',
      );

      expect(repo.capturedUpdates, isNotNull);
      expect(result.success, isFalse);
      expect(
        result.message,
        startsWith('DAUComp record saved, but fixture download failed:'),
      );
      expect(result.message, contains('network timeout'));
    });

    test('a new comp is created and its fixture downloaded', () async {
      final result = await actions().save(
        baseline: CompDraft(),
        draft: CompDraft(
          name: 'DAU 2027',
          aflFixtureJsonURL: 'https://example.com/afl-2027',
          nrlFixtureJsonURL: 'https://example.com/nrl-2027',
        ),
        existingComp: null,
      );

      expect(result.success, isTrue);
      expect(result.newComp?.dbkey, 'comp-2027');
      expect(downloadedKeys, ['comp-2027']);
    });

    test('a fixture URL that is not active fails the save', () async {
      final result = await save(
        actions(urlChecker: (_) async => false),
        existingComp: _comp(),
        aflUrl: 'https://example.com/moved.json',
      );

      expect(
        (result.success, result.message, result.newComp),
        (false, "One or both of the URL's are not active", null),
      );
      expect(repo.capturedUpdates, isNull);
    });

    test('an existing comp with no database key fails the save', () async {
      final result = await save(actions(), existingComp: _comp(dbkey: null));

      expect(result.success, isFalse);
      expect(
        result.message,
        'Failed to save DAUComp: Bad state: An existing comp has no database key',
      );
      expect(repo.capturedUpdates, isNull);
    });

    test('an end date that is not a date fails before the fixture URLs are '
        'checked', () async {
      var urlChecks = 0;
      final target = actions(
        urlChecker: (_) async {
          urlChecks++;
          return true;
        },
      );

      final result = await save(target, aflCutoff: 'next week');

      expect(result.success, isFalse);
      expect(
        result.message,
        startsWith('Failed to save DAUComp: FormatException'),
      );
      expect(urlChecks, 0);
      expect(repo.capturedUpdates, isNull);
    });

    test('a cutoff edit downloads the fixture even when the saved comp shows '
        'the new cutoff before the write completes', () async {
      final existingComp = _comp();
      repo.duringUpdate = () =>
          existingComp.aflRegularCompEndDateUTC = DateTime.utc(2026, 9, 1);

      final result = await save(
        actions(),
        existingComp: existingComp,
        aflCutoff: '2026-09-01',
      );

      expect(
        (result.success, result.message),
        (true, 'DAUComp record saved. Download complete'),
      );
      expect(downloadedKeys, hasLength(1));
    });

    test('with no fixture download backend configured, a cutoff edit is '
        'saved and says the download failed', () async {
      final target = CompAdminActions(
        functions: AdminCompFunctions(
          AdminFunctionEndpoints(baseURLOverride: ''),
        ),
        repo: repo,
        urlHealthChecker: UrlHealthChecker(remoteChecker: (_) async => true),
      );
      addTearDown(target.dispose);

      final result = await save(
        target,
        existingComp: _comp(),
        aflCutoff: '2026-09-01',
      );

      expect(result.success, isFalse);
      expect(
        result.message,
        'DAUComp record saved, but fixture download failed: Bad state: '
        'Fixture download backend is not configured. '
        'Set /AppConfig/cloudFunctionsBaseURL.',
      );
      expect(repo.capturedUpdates, isNotNull);
    });

    test('two round starts edited at once are saved and downloaded', () async {
      final result = await save(
        actions(),
        existingComp: _comp(
          rounds: [
            _round(1, DateTime.utc(2026, 3, 1)),
            _round(2, DateTime.utc(2026, 3, 8)),
            _round(3, DateTime.utc(2026, 3, 15)),
          ],
        ),
        roundStartOverrides: {
          1: null,
          2: DateTime.utc(2026, 3, 3),
          3: DateTime.utc(2026, 3, 5),
        },
      );

      expect(
        (result.success, result.message, result.newComp),
        (true, 'DAUComp record saved. Download complete', null),
      );
      expect(downloadedKeys, hasLength(1));
      expect(
        repo.capturedUpdates?.values,
        containsAll(['2026-03-03T00:00:00.000Z', '2026-03-05T00:00:00.000Z']),
      );
    });

    test('an override moved to 0:00 UTC on the same date is not a round '
        'start change, so no fixture download runs', () async {
      final existingComp = _comp(
        rounds: [
          DAURound(
            dAUroundNumber: 1,
            firstGameKickOffUTC: DateTime.utc(2026, 3, 1, 17),
            lastGameKickOffUTC: DateTime.utc(2026, 3, 1, 23),
            adminOverrideRoundStartDate: DateTime.utc(2026, 3, 1),
          ),
        ],
      );
      final draft = CompDraft.fromComp(existingComp, isSavedActive: false);
      final baseline = draft.copyWith(
        roundStartOverrides: {1: DateTime.utc(2026, 3, 1, 5)},
      );

      final result = await actions().save(
        baseline: baseline,
        draft: draft,
        existingComp: existingComp,
        baseRounds: existingComp.daurounds,
      );

      expect((result.success, result.message), (true, 'DAUComp record saved'));
      expect(downloadedKeys, isEmpty);
    });
  });

  group('downloadFixtures', () {
    test(
      'is busy while the backend runs, and refuses a second download',
      () async {
        final finish = Completer<String>();
        download = () => finish.future;
        final target = actions();
        final busy = <bool>[];
        target.addListener(() => busy.add(target.isDownloading));

        final first = target.downloadFixtures(_comp());
        await Future<void>.delayed(.zero);
        expect(target.isDownloading, isTrue);
        expect(
          await target.downloadFixtures(_comp()),
          'Fixture data is already downloading',
        );

        finish.complete('Fixtures downloaded');
        expect(await first, 'Fixtures downloaded');
        expect(busy, [true, false]);
        expect(downloadedKeys, ['comp-2026']);
      },
    );

    test('clears busy when the download fails', () async {
      download = () async => throw StateError('network timeout');
      final target = actions();

      await expectLater(target.downloadFixtures(_comp()), throwsStateError);
      expect(target.isDownloading, isFalse);
    });

    test('a download that ends after dispose does not notify', () async {
      final finish = Completer<String>();
      download = () => finish.future;
      final target = CompAdminActions(functions: functions, repo: repo);

      final pending = target.downloadFixtures(_comp());
      await Future<void>.delayed(.zero);
      target.dispose();
      finish.complete('Fixtures downloaded');

      expect(await pending, 'Fixtures downloaded');
    });

    test(
      'with no backend address configured, throws without going busy',
      () async {
        final target = CompAdminActions(
          functions: AdminCompFunctions(
            AdminFunctionEndpoints(
              baseURLOverride: 'not-a-url',
              baseURLProvider: () => null,
            ),
          ),
          repo: repo,
        );
        addTearDown(target.dispose);
        final busy = <bool>[];
        target.addListener(() => busy.add(target.isDownloading));

        await expectLater(target.downloadFixtures(_comp()), throwsStateError);
        expect(busy, isEmpty);
      },
    );
  });

  test('rescore asks the backend to rescore the comp', () async {
    when(() => functions.rescore('comp-2026'))
        .thenAnswer((_) async => 'Rescored');

    expect(await actions().rescore(_comp()), 'Rescored');
  });
}
