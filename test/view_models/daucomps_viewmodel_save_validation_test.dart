import 'package:daufootytipping/view_models/daucomps_collaborators.dart';
import 'package:daufootytipping/services/admin_function_endpoints.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/comp_edit_check.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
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

DAURound _round(int roundNumber, DateTime firstKickOff, {DateTime? start}) =>
    DAURound(
      dAUroundNumber: roundNumber,
      firstGameKickOffUTC: firstKickOff,
      lastGameKickOffUTC: firstKickOff.add(const Duration(days: 1)),
      adminOverrideRoundStartDate: start,
    );

DAUComp _comp({String? dbkey = 'comp-2026', List<DAURound>? rounds}) => DAUComp(
  dbkey: dbkey,
  name: 'Test Comp',
  aflFixtureJsonURL: Uri.parse(_aflUrl),
  nrlFixtureJsonURL: Uri.parse(_nrlUrl),
  daurounds: rounds ?? const [],
);

Game _scoredAflGame() => Game(
  dbkey: 'afl-01-001',
  league: League.afl,
  homeTeam: Team(dbkey: 'afl-h', name: 'H', league: League.afl),
  awayTeam: Team(dbkey: 'afl-a', name: 'A', league: League.afl),
  location: 'Ground',
  startTimeUTC: DateTime.utc(2026, 3, 5, 9),
  fixtureRoundNumber: 1,
  fixtureMatchNumber: 1,
  scoring: Scoring(homeTeamScore: 80, awayTeamScore: 70),
);

/// The save's checks before it writes: inactive fixture URLs, a comp with no
/// key, and the cutoff and round start checks against every game it knows of.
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

  Future<DAUCompSaveResult> save({
    DAUComp? existingComp,
    List<DAURound> currentRounds = const [],
    String? aflCutoff,
    String aflUrl = _aflUrl,
  }) => vm.processAndSaveDauComp(
    DAUCompEdits(
      name: 'Test Comp',
      aflFixtureJsonURL: aflUrl,
      nrlFixtureJsonURL: _nrlUrl,
      aflRegularCompEndDate: aflCutoff,
    ),
    existingComp: existingComp,
    currentRounds: currentRounds,
  );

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

  test('a cutoff before a scored game held by an edited round is '
      'rejected', () async {
    final round = _round(1, DateTime.utc(2026, 3, 5))
      ..games = [_scoredAflGame()];

    final result = await save(
      existingComp: _comp(rounds: [round]),
      currentRounds: [round],
      aflCutoff: '2026-03-01',
    );

    expect(
      (result.success, result.message, result.newComp),
      (
        false,
        'AFL cutoff cannot be earlier than scored game afl-01-001.',
        null,
      ),
    );
    expect(repo.capturedUpdates, isNull);
  });

  test('a cutoff before a scored game in no round is rejected', () async {
    vm.unassignedGames = [_scoredAflGame()];

    final result = await save(existingComp: _comp(), aflCutoff: '2026-03-01');

    expect(
      result.message,
      'AFL cutoff cannot be earlier than scored game afl-01-001.',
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

  test('a game known both to a round and as unassigned is checked as the '
      'round holds it', () async {
    final unscored = _scoredAflGame()..scoring = null;
    vm.unassignedGames = [unscored];
    final round = _round(1, DateTime.utc(2026, 3, 5))
      ..games = [_scoredAflGame()];

    final result = await save(
      existingComp: _comp(rounds: [round]),
      currentRounds: [round],
      aflCutoff: '2026-03-01',
    );

    expect(
      result.message,
      'AFL cutoff cannot be earlier than scored game afl-01-001.',
    );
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

  group('two round starts edited at once', () {
    final savedRounds = [
      _round(1, DateTime.utc(2026, 3, 1)),
      _round(2, DateTime.utc(2026, 3, 8)),
      _round(3, DateTime.utc(2026, 3, 15)),
    ];

    test('the later round is checked against the earlier one as '
        'edited, whatever order the rounds come in', () async {
      final result = await save(
        existingComp: _comp(rounds: savedRounds),
        currentRounds: [
          _round(
            3,
            DateTime.utc(2026, 3, 15),
            start: DateTime.utc(2026, 3, 10),
          ),
          _round(2, DateTime.utc(2026, 3, 8), start: DateTime.utc(2026, 3, 12)),
          savedRounds[0],
        ],
      );

      expect(
        (result.success, result.message, result.newComp),
        (false, 'Round 3 start must be after Round 2 start.', null),
      );
      expect(repo.capturedUpdates, isNull);
    });

    test('starts that are in order once both are edited are saved and '
        'the fixture is downloaded', () async {
      final result = await save(
        existingComp: _comp(rounds: savedRounds),
        currentRounds: [
          savedRounds[0],
          _round(2, DateTime.utc(2026, 3, 8), start: DateTime.utc(2026, 3, 3)),
          _round(3, DateTime.utc(2026, 3, 15), start: DateTime.utc(2026, 3, 5)),
        ],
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
  });
}
