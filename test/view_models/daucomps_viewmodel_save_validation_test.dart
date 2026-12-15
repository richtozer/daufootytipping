import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/admin_function_endpoints.dart';
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
import 'package:daufootytipping/view_models/daucomps_collaborators.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:test/test.dart';

class _FakeDauCompsRepository implements DauCompsRepository {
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
      throw StateError('these saves edit an existing comp');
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

/// Saver-level checks before/during persistence: inactive fixture URLs,
/// unparseable dates before URL checks, a comp with no key, missing download
/// config, mid-write snapshot resilience, and persisting ordered round starts.
void main() {
  late _FakeDauCompsRepository repo;
  late int downloadCalls;
  late DAUCompsViewModel vm;

  setUp(() {
    repo = _FakeDauCompsRepository();
    downloadCalls = 0;
    vm = DAUCompsViewModel(
      null,
      true,
      skipInit: true,
      repo: repo,
      collaborators: DauCompsCollaborators(
        urlHealthChecker: UrlHealthChecker(remoteChecker: (_) async => false),
        networkFixtureDownloader: (_) async {
          downloadCalls++;
          return 'Download complete';
        },
      ),
    );
    vm.completeInitialDAUCompLoadForTest();
  });

  Future<CompSaveOutcome> save({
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
    return vm.processAndSaveDauComp(
      baseline: baseline,
      draft: draft,
      existingComp: existingComp,
      baseRounds: existingComp?.daurounds ?? const [],
    );
  }

  test('a fixture URL that is not active fails the save', () async {
    final result = await save(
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
    final result = await save(existingComp: _comp(dbkey: null));

    expect(result.success, isFalse);
    expect(
      result.message,
      'Failed to save DAUComp: Bad state: An existing comp has no database key',
    );
    expect(repo.capturedUpdates, isNull);
  });

  test('a cutoff edit downloads the fixture even when the saved comp shows '
      'the new cutoff before the write completes', () async {
    final existingComp = _comp();
    repo.duringUpdate = () =>
        existingComp.aflRegularCompEndDateUTC = DateTime.utc(2026, 9, 1);

    final result = await save(
      existingComp: existingComp,
      aflCutoff: '2026-09-01',
    );

    expect(
      (result.success, result.message),
      (true, 'DAUComp record saved. Download complete'),
    );
    expect(downloadCalls, 1);
  });

  test('a new comp with an end date that is not a date fails before its '
      'fixture URLs are checked', () async {
    var urlChecks = 0;
    vm = DAUCompsViewModel(
      null,
      true,
      skipInit: true,
      repo: repo,
      collaborators: DauCompsCollaborators(
        urlHealthChecker: UrlHealthChecker(
          remoteChecker: (_) async {
            urlChecks++;
            return true;
          },
        ),
        networkFixtureDownloader: (_) async => 'Download complete',
      ),
    );
    vm.completeInitialDAUCompLoadForTest();

    final result = await save(aflCutoff: 'next week');

    expect(result.success, isFalse);
    expect(
      result.message,
      startsWith('Failed to save DAUComp: FormatException'),
    );
    expect(urlChecks, 0);
    expect(repo.capturedUpdates, isNull);
  });

  test('a cutoff edit with no fixture download backend configured is saved, '
      'and says the download failed', () async {
    vm = DAUCompsViewModel(
      null,
      true,
      skipInit: true,
      repo: repo,
      endpoints: AdminFunctionEndpoints(baseURLOverride: ''),
    );
    vm.completeInitialDAUCompLoadForTest();

    final result = await save(existingComp: _comp(), aflCutoff: '2026-09-01');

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
    final savedRounds = [
      _round(1, DateTime.utc(2026, 3, 1)),
      _round(2, DateTime.utc(2026, 3, 8)),
      _round(3, DateTime.utc(2026, 3, 15)),
    ];

    final result = await save(
      existingComp: _comp(rounds: savedRounds),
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
    expect(downloadCalls, 1);
    expect(
      repo.capturedUpdates?.values,
      containsAll(['2026-03-03T00:00:00.000Z', '2026-03-05T00:00:00.000Z']),
    );
  });
}
