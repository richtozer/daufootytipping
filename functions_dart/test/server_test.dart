import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:firebase_dart/database.dart';
import 'package:dau_shared/dau_shared.dart';
import 'package:dart_functions/admin_actions.dart';
import 'package:dart_functions/app_badge_counts.dart';
import 'package:dart_functions/comp_records.dart';
import 'package:dart_functions/errors.dart';
import 'package:dart_functions/fixture_download/fixture_downloader.dart';
import 'package:dart_functions/fixture_url_guard.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dart_functions/runtime_config.dart';
import 'package:dart_functions/scoring/round_rebuild.dart';
import 'package:dart_functions/scoring/scoring_command_claim.dart';
import 'package:dart_functions/scoring/scoring_commands.dart';
import 'package:firebase_functions/firebase_functions.dart' show Request;

class MockDatabase extends Mock implements RestDatabase {}

class MockDatabaseReference extends Mock implements RestDatabaseReference {}

class MockDataSnapshot extends Mock implements DataSnapshot {}

class MockTransactionResult extends Mock implements TransactionResult {}

/// The scoring loaders also read `/TipperPrivate`. These tests run before any
/// private records exist, so both nodes are empty.
void _stubNoPrivateTippers(MockDatabase mockDb, {String? tipperId}) {
  void stubEmpty(String path) {
    final reference = MockDatabaseReference();
    final snapshot = MockDataSnapshot();
    when(() => mockDb.ref(path)).thenReturn(reference);
    when(() => reference.once()).thenAnswer((_) async => snapshot);
    when(() => snapshot.value).thenReturn(null);
  }

  stubEmpty('/TipperPrivate');
  if (tipperId != null) {
    stubEmpty('/TipperPrivate/$tipperId');
  }
}

/// A database holding [values] by exact path, for code that only reads.
class FakeReadDatabase extends Fake implements RestDatabase {
  FakeReadDatabase(this.values);

  final Map<String, Object?> values;

  @override
  RestDatabaseReference ref(String path) => FakeReadReference(values[path]);
}

class FakeReadReference extends Fake implements RestDatabaseReference {
  FakeReadReference(this.value);

  final Object? value;

  @override
  Future<DataSnapshot> once() async => FakeSnapshot(value);
}

class FakeSnapshot extends Fake implements DataSnapshot {
  FakeSnapshot(this.value);

  @override
  final Object? value;
}

class _RecordingDatabase extends Fake implements RestDatabase {
  _RecordingDatabase(this.paths);

  final List<String> paths;

  @override
  RestDatabaseReference ref(String path) {
    paths.add(path);
    return FakeReadReference(null);
  }
}

class _ThrowingDatabase extends Fake implements RestDatabase {
  _ThrowingDatabase(this.onRead);

  final void Function() onRead;

  @override
  Never ref(String _) {
    onRead();
    throw StateError('The database could not be read');
  }
}

/// A database in which [uid] is linked to a tipper whose private record has [role].
FakeReadDatabase administratorsDb({
  String uid = 'admin-uid',
  String role = 'admin',
  String recordedUid = 'admin-uid',
}) => FakeReadDatabase({
  '/AuthIndex/$uid': 'tipper-admin',
  '/TipperPrivate/tipper-admin': {'authuid': recordedUid, 'tipperRole': role},
});

/// An administrator check for tests of what happens after authorization.
Future<void> _allowAnyone(String authUid) async {}

DAUComp _badgeTestComp(
  DateTime now, {
  DateTime? firstKickoff,
  DateTime? lastKickoff,
}) {
  return DAUComp(
    dbkey: 'comp-2026',
    name: '2026',
    aflFixtureJsonURL: Uri.parse('https://example.invalid/afl.json'),
    nrlFixtureJsonURL: Uri.parse('https://example.invalid/nrl.json'),
    daurounds: [
      DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC:
            firstKickoff ?? now.subtract(const Duration(days: 1)),
        lastGameKickOffUTC: lastKickoff ?? now.add(const Duration(days: 2)),
      ),
    ],
  );
}

Game _badgeTestGame(String key, DateTime startTime) {
  final homeTeam = Team(dbkey: 'home', name: 'Home', league: League.nrl);
  final awayTeam = Team(dbkey: 'away', name: 'Away', league: League.nrl);
  return Game(
    dbkey: key,
    league: League.nrl,
    homeTeam: homeTeam,
    awayTeam: awayTeam,
    location: 'Ground',
    startTimeUTC: startTime,
    fixtureRoundNumber: 1,
    fixtureMatchNumber: 1,
  );
}

Tipper _badgeTestTipper(String key, {DAUComp? comp, bool isAnonymous = false}) {
  return Tipper(
    dbkey: key,
    compsPaidFor: comp == null ? [] : [comp],
    authuid: 'auth-$key',
    email: '$key@example.com',
    name: key,
    tipperRole: TipperRole.tipper,
    isAnonymous: isAnonymous,
  );
}

void main() {
  var mockDb = MockDatabase();
  setUp(() => mockDb = MockDatabase());

  group('configuration resolution', () {
    test(
      'resolveDatabaseUrl uses RTDB emulator host with default namespace',
      () {
        expect(
          resolveDatabaseUrl(
            environment: {
              'FIREBASE_DATABASE_EMULATOR_HOST': '127.0.0.1:8000',
              'GCLOUD_PROJECT': 'dau-footy-tipping-f8a42',
            },
          ),
          'http://127.0.0.1:8000/?ns=dau-footy-tipping-f8a42-default-rtdb',
        );
      },
    );

    test('resolveDatabaseUrl uses namespace override for RTDB emulator', () {
      expect(
        resolveDatabaseUrl(
          environment: {
            'FIREBASE_DATABASE_EMULATOR_HOST': '127.0.0.1:8000',
            'FIREBASE_DATABASE_EMULATOR_NAMESPACE': 'custom-ns',
          },
        ),
        'http://127.0.0.1:8000/?ns=custom-ns',
      );
    });

    test('resolveDatabaseUrl uses FIREBASE_CONFIG databaseURL', () {
      expect(
        resolveDatabaseUrl(
          environment: {
            'FIREBASE_CONFIG':
                '{"databaseURL":"https://example.firebaseio.com"}',
          },
        ),
        'https://example.firebaseio.com',
      );
    });

    test('resolveDatabaseUrl ignores a FIREBASE_CONFIG that is not JSON', () {
      expect(
        resolveDatabaseUrl(environment: {'FIREBASE_CONFIG': 'not json'}),
        'https://dau-footy-tipping-f8a42-default-rtdb.asia-southeast1.firebasedatabase.app',
      );
    });

    test('resolveDatabaseUrl falls back to regional production database', () {
      expect(
        resolveDatabaseUrl(environment: {}),
        'https://dau-footy-tipping-f8a42-default-rtdb.asia-southeast1.firebasedatabase.app',
      );
    });

    test('buildRtdbRestUri builds the production root endpoint', () {
      expect(
        buildRtdbRestUri(
          databaseUrl:
              'https://example-default-rtdb.asia-southeast1.firebasedatabase.app',
          path: '',
        ),
        Uri.parse(
          'https://example-default-rtdb.asia-southeast1.firebasedatabase.app/.json',
        ),
      );
    });

    test('buildRtdbRestUri builds and encodes a nested endpoint', () {
      expect(
        buildRtdbRestUri(
          databaseUrl: 'https://example.firebaseio.com/',
          path: '/Stats/comp 2026',
        ),
        Uri.parse('https://example.firebaseio.com/Stats/comp%202026.json'),
      );
    });

    test('buildRtdbRestUri preserves emulator namespace parameters', () {
      expect(
        buildRtdbRestUri(
          databaseUrl: 'http://127.0.0.1:8000/?ns=example-default-rtdb',
          path: '/AppConfig',
        ),
        Uri.parse(
          'http://127.0.0.1:8000/AppConfig.json?ns=example-default-rtdb',
        ),
      );
    });

    test('resolveBackendScoringCommandSecret uses configured env keys', () {
      expect(
        resolveBackendScoringCommandSecret(
          environment: {'BACKEND_SCORING_COMMAND_SECRET': 'secret-123'},
        ),
        'secret-123',
      );
      expect(
        resolveBackendScoringCommandSecret(
          environment: {'BACKEND_SCORING_COMMAND_SECRET': ''},
        ),
        isNull,
      );
    });

    test('resolveBackendScoringCommandUrl uses configured env keys', () {
      expect(
        resolveBackendScoringCommandUrl(
          environment: {
            'BACKEND_SCORING_COMMAND_URL': 'https://backend.example.com',
          },
        ),
        'https://backend.example.com',
      );
    });

    test('resolveBackendScoringCommandUrl prefers local emulator endpoint', () {
      expect(
        resolveBackendScoringCommandUrl(
          environment: {
            'FUNCTIONS_EMULATOR': 'true',
            'GCLOUD_PROJECT': 'demo-project',
            'BACKEND_SCORING_COMMAND_URL': 'https://backend.example.com',
          },
        ),
        'http://127.0.0.1:9229/demo-project/asia-southeast1/backend-scoring-command',
      );
    });

    test('resolveBackendScoringCommandUrl supports local emulator overrides', () {
      expect(
        resolveBackendScoringCommandUrl(
          environment: {
            'FUNCTIONS_EMULATOR': 'true',
            'LOCAL_FUNCTIONS_EMULATOR_ORIGIN': 'localhost:5001/',
            'FIREBASE_PROJECT': 'project-one',
            'FUNCTION_REGION': 'us-central1',
          },
        ),
        'http://localhost:5001/project-one/us-central1/backend-scoring-command',
      );
    });

    test('resolveProjectId checks standard env keys before falling back', () {
      expect(
        resolveProjectId(environment: {'GCLOUD_PROJECT': 'gcloud-proj'}),
        'gcloud-proj',
      );
      expect(
        resolveProjectId(environment: {'GOOGLE_CLOUD_PROJECT': 'google-proj'}),
        'google-proj',
      );
      expect(
        resolveProjectId(environment: {'GCP_PROJECT': 'gcp-proj'}),
        'gcp-proj',
      );
      expect(
        resolveProjectId(environment: {'FIREBASE_PROJECT': 'fb-proj'}),
        'fb-proj',
      );
      expect(resolveProjectId(environment: {}), 'dau-footy-tipping-f8a42');
    });

    test('isRunningInFirebaseFunctionsEmulator recognizes truthy flags', () {
      expect(isRunningInFirebaseFunctionsEmulator(environment: {}), isFalse);
      expect(
        isRunningInFirebaseFunctionsEmulator(
          environment: {'FUNCTIONS_EMULATOR': ''},
        ),
        isFalse,
      );
      expect(
        isRunningInFirebaseFunctionsEmulator(
          environment: {'FUNCTIONS_EMULATOR': 'false'},
        ),
        isFalse,
      );
      expect(
        isRunningInFirebaseFunctionsEmulator(
          environment: {'FUNCTIONS_EMULATOR': '0'},
        ),
        isFalse,
      );
      expect(
        isRunningInFirebaseFunctionsEmulator(
          environment: {'FUNCTIONS_EMULATOR': 'true'},
        ),
        isTrue,
      );
    });

    test('resolveLocalDartFunctionUrl returns null outside emulator', () {
      expect(
        resolveLocalDartFunctionUrl(
          'backend-scoring-command',
          environment: {'FUNCTIONS_EMULATOR': 'false'},
        ),
        isNull,
      );
      expect(
        resolveLocalDartFunctionUrl(
          'app-badge-count',
          environment: {
            'FUNCTIONS_EMULATOR': 'true',
            'FUNCTIONS_EMULATOR_ORIGIN': 'https://127.0.0.1:9999///',
            'FUNCTIONS_REGION': 'australia-southeast1',
          },
        ),
        'https://127.0.0.1:9999/dau-footy-tipping-f8a42/australia-southeast1/app-badge-count',
      );
    });

    test(
      'backendScoringCommandRequests.isAuthorized matches the shared secret',
      () {
        expect(
          backendScoringCommandRequests.isAuthorized({
            'X-Backend-Scoring-Secret': 'secret-123',
          }, expectedSecret: 'secret-123'),
          isTrue,
        );
        expect(
          backendScoringCommandRequests.isAuthorized({
            'x-backend-scoring-secret': 'wrong',
          }, expectedSecret: 'secret-123'),
          isFalse,
        );
        expect(
          backendScoringCommandRequests.isAuthorized({
            'x-backend-scoring-secret': 'secret-124',
          }, expectedSecret: 'secret-123'),
          isFalse,
        );
        expect(
          backendScoringCommandRequests.isAuthorized({
            'x-backend-scoring-secret': 'secret-123-extra',
          }, expectedSecret: 'secret-123'),
          isFalse,
        );
      },
    );

    test(
      'app badge command secret is read and matched in any header casing',
      () {
        expect(
          resolveAppBadgeCommandSecret(
            environment: {'APP_BADGE_COMMAND_SECRET': 'badge-secret'},
          ),
          'badge-secret',
        );
        expect(resolveAppBadgeCommandSecret(environment: {}), isNull);
        expect(
          appBadgeCountRequests.isAuthorized({
            'X-App-Badge-Secret': 'badge-secret',
          }, expectedSecret: 'badge-secret'),
          isTrue,
        );
        expect(
          appBadgeCountRequests.isAuthorized({
            'x-app-badge-secret': 'wrong',
          }, expectedSecret: 'badge-secret'),
          isFalse,
        );
        expect(
          appBadgeCountRequests.isAuthorized(
            {},
            expectedSecret: 'badge-secret',
          ),
          isFalse,
        );
      },
    );

    test('the handlers check the secret on the request headers as given', () {
      // The handlers pass shelf's headers straight to the check.
      Request requestWith(Map<String, Object> headers) =>
          Request('POST', Uri.parse('http://localhost/'), headers: headers);

      expect(
        backendScoringCommandRequests.isAuthorized(
          requestWith({'X-Backend-Scoring-Secret': 'scoring-secret'}).headers,
          expectedSecret: 'scoring-secret',
        ),
        isTrue,
      );
      expect(
        appBadgeCountRequests.isAuthorized(
          requestWith({'X-App-Badge-Secret': 'badge-secret'}).headers,
          expectedSecret: 'badge-secret',
        ),
        isTrue,
      );
      expect(
        appBadgeCountRequests.isAuthorized(
          requestWith({'x-app-badge-secret': 'wrong'}).headers,
          expectedSecret: 'badge-secret',
        ),
        isFalse,
      );
      // A header sent twice arrives joined with a comma, so a right value
      // beside a wrong one does not pass.
      expect(
        backendScoringCommandRequests.isAuthorized(
          requestWith({
            'x-backend-scoring-secret': ['scoring-secret', 'wrong'],
          }).headers,
          expectedSecret: 'scoring-secret',
        ),
        isFalse,
      );
      expect(
        appBadgeCountRequests.isAuthorized(
          requestWith({
            'x-app-badge-secret': ['badge-secret', 'wrong'],
          }).headers,
          expectedSecret: 'badge-secret',
        ),
        isFalse,
      );
    });

    test('readDatabaseValue returns the value at the path', () async {
      final db = FakeReadDatabase(<String, Object?>{
        '/AppConfig/currentDAUComp': 'comp2026',
      });

      expect(
        await readDatabaseValue(db, '/AppConfig/currentDAUComp'),
        'comp2026',
      );
    });

    test(
      'extractAdminFixtureDownloadCompKey accepts platform-channel maps',
      () {
        expect(
          extractAdminFixtureDownloadCompKey(<Object?, Object?>{
            'compKey': 'comp2026',
          }),
          'comp2026',
        );
        expect(
          extractAdminFixtureDownloadCompKey(<String, dynamic>{
            'compKey': 'comp2026',
          }),
          'comp2026',
        );
        expect(extractAdminFixtureDownloadCompKey(null), isNull);
        expect(
          extractAdminFixtureDownloadCompKey(<Object?, Object?>{
            'compKey': 2026,
          }),
          isNull,
        );
      },
    );

    test('extractAdminCheckFixtureUrlUrl accepts platform-channel maps', () {
      expect(
        extractAdminCheckFixtureUrlUrl(<Object?, Object?>{
          'url': 'https://example.com/fixture.json',
        }),
        'https://example.com/fixture.json',
      );
      expect(
        extractAdminCheckFixtureUrlUrl(<String, dynamic>{
          'url': 'https://example.com/fixture.json',
        }),
        'https://example.com/fixture.json',
      );
      expect(extractAdminCheckFixtureUrlUrl(null), isNull);
      expect(
        extractAdminCheckFixtureUrlUrl(<Object?, Object?>{'url': 2026}),
        isNull,
      );
    });
  });

  group('outstanding app badge counts', () {
    final now = DateTime.parse('2026-08-04T12:00:00Z');
    (DAUComp, List<Game>, List<Tipper>) badgeFixture() {
      final comp = _badgeTestComp(now);
      final games = [
        _badgeTestGame('started', now.subtract(const Duration(minutes: 1))),
        _badgeTestGame('soon', now.add(const Duration(hours: 1))),
        _badgeTestGame('future', now.add(const Duration(days: 1))),
      ];
      final tippers = [
        _badgeTestTipper('paid', comp: comp),
        _badgeTestTipper('unpaid'),
        _badgeTestTipper('anonymous', comp: comp, isAnonymous: true),
      ];
      return (comp, games, tippers);
    }

    test('counts every upcoming game for a paid tipper with no tips', () {
      final (comp, games, tippers) = badgeFixture();
      expect(
        calculateOutstandingTipCounts(
          comp: comp,
          games: games,
          allTippers: tippers,
          tipsByTipperRaw: const {},
          now: now,
          requestedTipperIds: {'paid'},
        ),
        {'paid': 2},
      );
    });

    test('excludes submitted and started games', () {
      final (comp, games, tippers) = badgeFixture();
      expect(
        calculateOutstandingTipCounts(
          comp: comp,
          games: games,
          allTippers: tippers,
          tipsByTipperRaw: {
            'paid': {'soon': <String, dynamic>{}},
          },
          now: now,
          requestedTipperIds: {'paid'},
        ),
        {'paid': 1},
      );
    });

    test('bulk omits unpaid and anonymous tippers', () {
      final (comp, games, tippers) = badgeFixture();
      expect(
        calculateOutstandingTipCounts(
          comp: comp,
          games: games,
          allTippers: tippers,
          tipsByTipperRaw: const {},
          now: now,
        ),
        {'paid': 2},
      );
    });

    test(
      'targeted requests return zero for ineligible and missing tippers',
      () {
        final (comp, games, tippers) = badgeFixture();
        expect(
          calculateOutstandingTipCounts(
            comp: comp,
            games: games,
            allTippers: tippers,
            tipsByTipperRaw: const {},
            now: now,
            requestedTipperIds: {'unpaid', 'anonymous', 'missing'},
          ),
          {'unpaid': 0, 'anonymous': 0, 'missing': 0},
        );
      },
    );

    test('returns zero before the round reaches its 48-hour badge window', () {
      final futureComp = _badgeTestComp(
        now,
        firstKickoff: DateTime.utc(2026, 8, 7, 13),
        lastKickoff: DateTime.utc(2026, 8, 9, 16),
      );
      final futureGames = <Game>[
        _badgeTestGame('future', DateTime.utc(2026, 8, 7, 14)),
      ];

      expect(
        calculateOutstandingTipCounts(
          comp: futureComp,
          games: futureGames,
          allTippers: <Tipper>[_badgeTestTipper('paid', comp: futureComp)],
          tipsByTipperRaw: const {},
          now: now,
          requestedTipperIds: {'paid'},
        ),
        {'paid': 0},
      );
    });

    test(
      'sums outstanding tips across overlapping badge rounds before and after postponed kickoff',
      () {
        final nowBeforePostponed = DateTime.parse('2030-01-01T12:00:00Z');
        final nowAfterPostponed = DateTime.parse('2030-01-01T23:00:00Z');

        final round1 = DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: nowBeforePostponed.subtract(
            const Duration(days: 3),
          ),
          lastGameKickOffUTC: nowBeforePostponed.add(const Duration(hours: 13)),
        );
        final round2 = DAURound(
          dAUroundNumber: 2,
          firstGameKickOffUTC: nowBeforePostponed.add(
            const Duration(hours: 40),
          ),
          lastGameKickOffUTC: nowBeforePostponed.add(const Duration(days: 5)),
        );
        final overlapComp = DAUComp(
          dbkey: 'comp-2030',
          name: '2030',
          aflFixtureJsonURL: Uri.parse('https://example.invalid/afl.json'),
          nrlFixtureJsonURL: Uri.parse('https://example.invalid/nrl.json'),
          daurounds: <DAURound>[round1, round2],
        );
        final overlapGames = <Game>[
          _badgeTestGame(
            'nrl-01-001',
            nowBeforePostponed.add(const Duration(hours: 10)),
          ),
          _badgeTestGame(
            'afl-02-001',
            nowBeforePostponed.add(const Duration(hours: 40)),
          ),
          _badgeTestGame(
            'afl-02-002',
            nowBeforePostponed.add(const Duration(hours: 45)),
          ),
        ];
        final paidTipper = _badgeTestTipper('paid', comp: overlapComp);

        expect(
          calculateOutstandingTipCounts(
            comp: overlapComp,
            games: overlapGames,
            allTippers: <Tipper>[paidTipper],
            tipsByTipperRaw: const {},
            now: nowBeforePostponed,
            requestedTipperIds: {'paid'},
          ),
          {'paid': 3},
        );
        expect(
          calculateOutstandingTipCounts(
            comp: overlapComp,
            games: overlapGames,
            allTippers: <Tipper>[paidTipper],
            tipsByTipperRaw: const {},
            now: nowAfterPostponed,
            requestedTipperIds: {'paid'},
          ),
          {'paid': 2},
        );
      },
    );

    test('ignores an empty round whose end is at or before its start', () {
      final start = DateTime.utc(2026, 8, 5);
      final emptyRound = DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: start,
        lastGameKickOffUTC: start,
      );
      final activeRound = DAURound(
        dAUroundNumber: 2,
        firstGameKickOffUTC: now.add(const Duration(hours: 30)),
        lastGameKickOffUTC: now.add(const Duration(days: 3)),
      );
      final testComp = DAUComp(
        dbkey: 'comp-2026',
        name: '2026',
        aflFixtureJsonURL: Uri.parse('https://example.invalid/afl.json'),
        nrlFixtureJsonURL: Uri.parse('https://example.invalid/nrl.json'),
        daurounds: <DAURound>[emptyRound, activeRound],
      );
      final testGames = <Game>[
        _badgeTestGame('nrl-02-001', now.add(const Duration(hours: 30))),
      ];

      expect(
        calculateOutstandingTipCounts(
          comp: testComp,
          games: testGames,
          allTippers: <Tipper>[_badgeTestTipper('paid', comp: testComp)],
          tipsByTipperRaw: const {},
          now: now,
          requestedTipperIds: {'paid'},
        ),
        {'paid': 1},
      );
    });
  });

  group('FixtureDownloader', () {
    // The administrator check is the validated private role, by the same test as
    // the identity callables and the R2 rules (admin_gate_test.dart covers the
    // gate itself); these prove each older endpoint goes through it.
    test(
      'a database record saying admin does not make a caller admin',
      () async {
        // The old authorization trusted authuid + tipperRole in publicly
        // writable data. A forged public record must grant nothing.
        final db = FakeReadDatabase({
          '/AllTippers': {
            'forged': {'authuid': 'attacker-uid', 'tipperRole': 'admin'},
          },
        });

        await expectLater(
          FixtureDownloader(
            db: db,
            fetchFixtureJson: (_) async => [],
          ).downloadForAdministrator(
            authUid: 'attacker-uid',
            compKey: 'comp2026',
            now: DateTime.now().toUtc(),
          ),
          throwsA(isA<PermissionDeniedError>()),
        );
        await expectLater(
          executeAdminScoringRescore(
            authUid: 'attacker-uid',
            compKey: 'comp2026',
            db: db,
            now: DateTime.parse('2026-07-19T12:00:00Z'),
          ),
          throwsA(isA<PermissionDeniedError>()),
        );
        await expectLater(
          checkFixtureUrlActive(
            authUid: 'attacker-uid',
            url: 'https://example.com/fixture.json',
            db: db,
            checkUrl: (_) async => true,
          ),
          throwsA(isA<PermissionDeniedError>()),
        );
      },
    );

    test(
      'an ordinary tipper, or a record naming someone else, is refused',
      () async {
        for (final db in [
          administratorsDb(role: 'tipper'),
          administratorsDb(recordedUid: 'someone-else'),
          FakeReadDatabase({'/AuthIndex/admin-uid': 'tipper-admin'}),
        ]) {
          await expectLater(
            executeAdminScoringRescore(
              authUid: 'admin-uid',
              compKey: 'comp2026',
              db: db,
              now: DateTime.parse('2026-07-19T12:00:00Z'),
            ),
            throwsA(isA<PermissionDeniedError>()),
          );
        }
      },
    );

    test('each endpoint lets a validated administrator through', () async {
      final db = administratorsDb();
      var commands = 0;

      await executeAdminScoringRescore(
        authUid: 'admin-uid',
        compKey: 'comp2026',
        db: db,
        now: DateTime.parse('2026-07-19T12:00:00Z'),
        executeCommand: ({required db, required command, required now}) async {
          commands++;
          return BackendScoringCommandResult(
            status: 'completed',
            skipped: false,
            commandId: command.commandId,
            commandType: command.commandType.apiValue,
            scopeKey: command.scopeKey,
            compKey: command.compKey,
            message: 'done',
          );
        },
      );
      final active = await checkFixtureUrlActive(
        authUid: 'admin-uid',
        url: 'https://example.com/fixture.json',
        db: db,
        checkUrl: (_) async => true,
        resolveHost: (_) async => [InternetAddress('93.184.216.34')],
      );

      expect(commands, 1);
      expect(active, isTrue);
    });

    test('authorization reads only the two identity records', () async {
      final read = <String>[];
      final db = _RecordingDatabase(read);

      await expectLater(
        executeAdminScoringRescore(
          authUid: 'not-an-admin',
          compKey: 'comp2026',
          db: db,
          now: DateTime.parse('2026-07-19T12:00:00Z'),
        ),
        throwsA(isA<PermissionDeniedError>()),
      );
      expect(read, ['/AuthIndex/not-an-admin']);
    });

    test(
      'a failed read refuses the call: nobody is admin by accident',
      () async {
        await expectLater(
          executeAdminScoringRescore(
            authUid: 'admin-uid',
            compKey: 'comp2026',
            db: _ThrowingDatabase(() {}),
            now: DateTime.parse('2026-07-19T12:00:00Z'),
          ),
          throwsA(isA<StateError>()),
        );
      },
    );

    test('REST timeouts identify the operation and path', () async {
      await expectLater(
        runRtdbRestRequest<void>(
          Completer<void>().future,
          operation: 'read',
          path: '/AppConfig',
          timeout: const Duration(milliseconds: 1),
        ),
        throwsA(
          isA<UnavailableError>().having(
            (error) => error.toString(),
            'message',
            allOf(contains('read'), contains('/AppConfig')),
          ),
        ),
      );
    });

    test('prunes expired backend scoring idempotency records', () async {
      final mockIdempotencyRef = MockDatabaseReference();
      final mockSnapshot = MockDataSnapshot();
      when(
        () => mockDb.ref('/Stats/comp2026/scoring_idempotency_backend_v1'),
      ).thenReturn(mockIdempotencyRef);
      when(
        () => mockIdempotencyRef.once(),
      ).thenAnswer((_) async => mockSnapshot);
      when(() => mockSnapshot.value).thenReturn({
        'expired-command': {
          'status': 'completed',
          'expiresAt': '2026-07-11T12:00:00Z',
        },
        'active-command': {
          'status': 'completed',
          'expiresAt': '2026-07-13T12:00:00Z',
        },
      });
      when(() => mockIdempotencyRef.update(any())).thenAnswer((_) async {});

      final prunedCount = await pruneExpiredBackendScoringIdempotencyRecords(
        compKey: 'comp2026',
        db: mockDb,
        now: DateTime.parse('2026-07-12T12:00:00Z'),
      );

      expect(prunedCount, 1);
      final capturedUpdates =
          verify(() => mockIdempotencyRef.update(captureAny())).captured.single
              as Map<Object?, Object?>;
      expect(capturedUpdates, {'expired-command': null});
    });

    test('non-admin role throws PermissionDeniedError', () async {
      expect(
        FixtureDownloader(
          db: administratorsDb(
            uid: 'user123',
            role: 'tipper',
            recordedUid: 'user123',
          ),
          fetchFixtureJson: (_) async => [],
        ).downloadForAdministrator(
          authUid: 'user123',
          compKey: 'comp2026',
          now: DateTime.now().toUtc(),
        ),
        throwsA(isA<PermissionDeniedError>()),
      );
    });

    test('missing DAUComp config throws NotFoundError', () async {
      final mockCompRef = MockDatabaseReference();
      final mockCompSnapshot = MockDataSnapshot();
      when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
      when(() => mockCompRef.once()).thenAnswer((_) async => mockCompSnapshot);
      when(() => mockCompSnapshot.value).thenReturn(null); // Missing comp

      expect(
        FixtureDownloader(
          db: mockDb,
          fetchFixtureJson: (_) async => [],
        ).downloadForAdministrator(
          authUid: 'user123',
          compKey: 'comp2026',
          now: DateTime.now().toUtc(),
          requireAdministrator: _allowAnyone,
        ),
        throwsA(isA<NotFoundError>()),
      );
    });

    test('a lock transaction that fails throws AbortedError', () async {
      final mockCompRef = MockDatabaseReference();
      final mockCompSnapshot = MockDataSnapshot();
      when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
      when(() => mockCompRef.once()).thenAnswer((_) async => mockCompSnapshot);
      when(() => mockCompSnapshot.value).thenReturn({
        'name': 'Comp 2026',
        'aflFixtureJsonURL': 'https://afl.example.com',
        'nrlFixtureJsonURL': 'https://nrl.example.com',
      });
      final mockLockRef = MockDatabaseReference();
      when(
        () => mockDb.ref('/AllDAUComps/comp2026/downloadLock'),
      ).thenReturn(mockLockRef);
      when(
        () => mockLockRef.runTransaction(any()),
      ).thenThrow(StateError('connection lost'));

      await expectLater(
        FixtureDownloader(
          db: mockDb,
          fetchFixtureJson: (_) async => [],
        ).downloadForAdministrator(
          authUid: 'user123',
          compKey: 'comp2026',
          now: DateTime.now().toUtc(),
          requireAdministrator: _allowAnyone,
        ),
        throwsA(
          isA<AbortedError>().having(
            (error) => error.toString(),
            'message',
            contains('failed to acquire lock'),
          ),
        ),
      );
      verifyNever(() => mockLockRef.set(any()));
    });

    test('active lock throws AbortedError', () async {
      final mockCompRef = MockDatabaseReference();
      final mockCompSnapshot = MockDataSnapshot();
      when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
      when(() => mockCompRef.once()).thenAnswer((_) async => mockCompSnapshot);
      when(() => mockCompSnapshot.value).thenReturn({
        'name': 'Comp 2026',
        'aflFixtureJsonURL': 'https://afl.example.com',
        'nrlFixtureJsonURL': 'https://nrl.example.com',
      });

      final mockLockRef = MockDatabaseReference();
      when(
        () => mockDb.ref('/AllDAUComps/comp2026/downloadLock'),
      ).thenReturn(mockLockRef);

      final lockTime = DateTime.now().toUtc();
      final mockTransactionResult = MockTransactionResult();
      when(() => mockTransactionResult.committed).thenReturn(false);

      when(() => mockLockRef.runTransaction(any())).thenAnswer((
        invocation,
      ) async {
        final handler = invocation.positionalArguments[0] as TransactionHandler;
        final mutableData = MutableData(
          'downloadLock',
          lockTime.toIso8601String(),
        );
        final result = await handler(mutableData);
        if (result == null) {
          return mockTransactionResult;
        }
        final successResult = MockTransactionResult();
        when(() => successResult.committed).thenReturn(true);
        return successResult;
      });

      expect(
        FixtureDownloader(
          db: mockDb,
          fetchFixtureJson: (_) async => [],
        ).downloadForAdministrator(
          authUid: 'user123',
          compKey: 'comp2026',
          now: lockTime.add(const Duration(minutes: 5)),
          requireAdministrator: _allowAnyone,
        ),
        throwsA(isA<AbortedError>()),
      );
    });

    test('expired fixture download lock can be reacquired', () async {
      final mockCompRef = MockDatabaseReference();
      final mockCompSnapshot = MockDataSnapshot();
      when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
      when(() => mockCompRef.once()).thenAnswer((_) async => mockCompSnapshot);
      when(() => mockCompSnapshot.value).thenReturn({
        'name': 'Comp 2026',
        'aflFixtureJsonURL': 'https://afl.example.com',
        'nrlFixtureJsonURL': 'https://nrl.example.com',
      });

      final mockLockRef = MockDatabaseReference();
      when(
        () => mockDb.ref('/AllDAUComps/comp2026/downloadLock'),
      ).thenReturn(mockLockRef);
      final mockTransactionResult = MockTransactionResult();
      when(() => mockTransactionResult.committed).thenReturn(true);

      final lockTime = DateTime.parse('2026-05-25T12:00:00Z');
      when(() => mockLockRef.runTransaction(any())).thenAnswer((
        invocation,
      ) async {
        final handler = invocation.positionalArguments[0] as TransactionHandler;
        final mutableData = MutableData(
          'downloadLock',
          lockTime.toIso8601String(),
        );
        final result = await handler(mutableData);
        if (result == null) {
          final abortResult = MockTransactionResult();
          when(() => abortResult.committed).thenReturn(false);
          return abortResult;
        }
        return mockTransactionResult;
      });
      when(() => mockLockRef.set(any())).thenAnswer((_) async {});

      final mockStatusRef = MockDatabaseReference();
      when(
        () => mockDb.ref('/Stats/comp2026/scoring_status'),
      ).thenReturn(mockStatusRef);
      when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

      final mockRootRef = MockDatabaseReference();
      when(() => mockDb.ref('/')).thenReturn(mockRootRef);
      when(() => mockRootRef.update(any())).thenAnswer((_) async {});

      final mockTeamsRef = MockDatabaseReference();
      final mockTeamsSnapshot = MockDataSnapshot();
      when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
      when(
        () => mockTeamsRef.once(),
      ).thenAnswer((_) async => mockTeamsSnapshot);
      when(() => mockTeamsSnapshot.value).thenReturn({});

      final mockGamesRef = MockDatabaseReference();
      final mockGamesSnapshot = MockDataSnapshot();
      when(
        () => mockDb.ref('/DAUCompsGames/comp2026'),
      ).thenReturn(mockGamesRef);
      when(
        () => mockGamesRef.once(),
      ).thenAnswer((_) async => mockGamesSnapshot);
      when(() => mockGamesSnapshot.value).thenReturn(null);

      final result =
          await FixtureDownloader(
            db: mockDb,
            fetchFixtureJson: (_) async => [],
          ).downloadForAdministrator(
            authUid: 'user123',
            compKey: 'comp2026',
            now: lockTime.add(const Duration(minutes: 11)),
            requireAdministrator: _allowAnyone,
          );

      expect(result, contains('Found 0 NRL games and 0 AFL games'));
      verify(() => mockRootRef.update(any())).called(1);
    });

    test('successful fixture update workflow', () async {
      final mockCompRef = MockDatabaseReference();
      final mockCompSnapshot = MockDataSnapshot();
      when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
      when(() => mockCompRef.once()).thenAnswer((_) async => mockCompSnapshot);
      when(() => mockCompSnapshot.value).thenReturn({
        'name': 'Comp 2026',
        'aflFixtureJsonURL': 'https://afl.example.com',
        'nrlFixtureJsonURL': 'https://nrl.example.com',
      });

      final mockLockRef = MockDatabaseReference();
      when(
        () => mockDb.ref('/AllDAUComps/comp2026/downloadLock'),
      ).thenReturn(mockLockRef);
      final mockTransactionResult = MockTransactionResult();
      when(() => mockTransactionResult.committed).thenReturn(true);
      when(() => mockLockRef.runTransaction(any())).thenAnswer((
        invocation,
      ) async {
        final handler = invocation.positionalArguments[0] as TransactionHandler;
        final mutableData = MutableData('downloadLock', null);
        final result = await handler(mutableData);
        if (result == null) {
          final abortResult = MockTransactionResult();
          when(() => abortResult.committed).thenReturn(false);
          return abortResult;
        }
        return mockTransactionResult;
      });
      when(() => mockLockRef.set(any())).thenAnswer((_) async {});

      final mockStatusRef = MockDatabaseReference();
      when(
        () => mockDb.ref('/Stats/comp2026/scoring_status'),
      ).thenReturn(mockStatusRef);
      when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

      final mockRootRef = MockDatabaseReference();
      when(() => mockDb.ref('/')).thenReturn(mockRootRef);
      when(() => mockRootRef.update(any())).thenAnswer((_) async {});

      var afterSuccessfulDownloadCalls = 0;

      // Stub teams lookup
      final mockTeamsRef = MockDatabaseReference();
      final mockTeamsSnapshot = MockDataSnapshot();
      when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
      when(
        () => mockTeamsRef.once(),
      ).thenAnswer((_) async => mockTeamsSnapshot);
      when(() => mockTeamsSnapshot.value).thenReturn({
        'nrl-broncos': {'name': 'Broncos', 'league': 'nrl'},
        'afl-collingwood': {'name': 'Collingwood', 'league': 'afl'},
      });

      final mockGamesRef = MockDatabaseReference();
      final mockGamesSnapshot = MockDataSnapshot();
      when(
        () => mockDb.ref('/DAUCompsGames/comp2026'),
      ).thenReturn(mockGamesRef);
      when(
        () => mockGamesRef.once(),
      ).thenAnswer((_) async => mockGamesSnapshot);
      when(() => mockGamesSnapshot.value).thenReturn(null);

      final mockAflGames = [
        {
          'RoundNumber': 1,
          'MatchNumber': 1,
          'HomeTeam': 'Collingwood',
          'AwayTeam': 'Richmond',
          'HomeTeamScore': 80,
          'AwayTeamScore': 70,
          'KickOffTime': '2026-06-01T19:00:00Z',
          'DateUtc': '2026-06-01T19:00:00Z',
        },
        {
          'RoundNumber': 2,
          'MatchNumber': 1,
          'HomeTeam': 'Richmond',
          'AwayTeam': 'Collingwood',
          'DateUtc': '2026-06-08T19:00:00Z',
        },
        {
          'RoundNumber': 3,
          'MatchNumber': 1,
          'HomeTeam': '1st',
          'AwayTeam': '4th',
          'DateUtc': '2026-06-15T19:00:00Z',
        },
      ];
      final mockNrlGames = [
        {
          'RoundNumber': 1,
          'MatchNumber': 1,
          'HomeTeam': 'Broncos',
          'AwayTeam': 'Roosters',
          'HomeTeamScore': 24,
          'AwayTeamScore': 18,
          'KickOffTime': '2026-06-02T19:00:00Z',
          'DateUtc': '2026-06-02T19:00:00Z',
        },
      ];

      final resultMsg =
          await FixtureDownloader(
            db: mockDb,
            fetchFixtureJson: (url) async {
              if (url.toString().contains('afl')) return mockAflGames;
              return mockNrlGames;
            },
            afterSuccessfulDownload: (_, _) async {
              afterSuccessfulDownloadCalls += 1;
            },
          ).downloadForAdministrator(
            authUid: 'user123',
            compKey: 'comp2026',
            now: DateTime.parse('2026-05-25T12:00:00Z'),
            requireAdministrator: _allowAnyone,
          );

      expect(resultMsg, contains('Found 1 NRL games and 3 AFL games'));
      expect(afterSuccessfulDownloadCalls, 1);

      // Verify that lock was acquired and then released
      verify(() => mockLockRef.runTransaction(any())).called(1);
      verify(() => mockLockRef.set(null)).called(1);

      // The status moves through both downloading steps to applied.
      final statuses = verify(
        () => mockStatusRef.set(captureAny()),
      ).captured.cast<Map<String, Object?>>();
      expect(statuses.map((status) => status['state']), [
        'downloading',
        'downloading',
        'applied',
      ]);
      expect(statuses.map((status) => status['message']), [
        'Downloading fixtures...',
        'Applying fixture updates...',
        resultMsg,
      ]);
      expect(statuses.map((status) => status['inProgress']), [
        true,
        true,
        false,
      ]);
      expect(statuses.map((status) => status['triggeredBy']).toSet(), {
        'admin',
      });
      expect(statuses.map((status) => status.containsKey('lastAppliedAt')), [
        false,
        false,
        true,
      ]);
      expect(statuses.any((status) => status.containsKey('error')), isFalse);

      // Verify updates were written to root database reference
      final capturedUpdates =
          verify(() => mockRootRef.update(captureAny())).captured.single
              as Map<String, dynamic>;
      expect(capturedUpdates, contains('/AllDAUComps/comp2026/lastFixtureUTC'));
      // Rounds are built from games inside the cutoffs: AFL round 1, NRL
      // round 1 and AFL round 2 make three, and the placeholder final none.
      expect(
        capturedUpdates,
        contains('/AllDAUComps/comp2026/combinedRounds2/2/roundStartDate'),
      );
      expect(
        capturedUpdates,
        isNot(
          contains('/AllDAUComps/comp2026/combinedRounds2/3/roundStartDate'),
        ),
      );
      // The comp's first download fills its empty cutoffs: AFL ends where its
      // placeholder finals start; NRL, where no team plays twice, gets none.
      expect(
        capturedUpdates,
        containsPair(
          '/AllDAUComps/comp2026/aflRegularCompEndDateUTC',
          '2026-06-15T00:00:00.000Z',
        ),
      );
      expect(
        capturedUpdates,
        isNot(contains('/AllDAUComps/comp2026/nrlRegularCompEndDateUTC')),
      );
      expect(
        capturedUpdates,
        contains('/DAUCompsGames/comp2026/nrl-01-001/HomeTeamScore'),
      );
      expect(
        capturedUpdates,
        contains('/DAUCompsGames/comp2026/afl-01-001/HomeTeamScore'),
      );
      // The numeric kickoff goes in the same atomic update as DateUtc, for
      // every game, and agrees with it.
      expect(
        capturedUpdates,
        containsPair(
          '/DAUCompsGames/comp2026/nrl-01-001/DateUtc',
          '2026-06-02T19:00:00Z',
        ),
      );
      expect(
        capturedUpdates,
        containsPair(
          '/DAUCompsGames/comp2026/nrl-01-001/DateUtcEpochMs',
          1780426800000,
        ),
      );
      expect(
        capturedUpdates,
        containsPair(
          '/DAUCompsGames/comp2026/afl-01-001/DateUtcEpochMs',
          1780340400000,
        ),
      );
      expect(
        capturedUpdates,
        containsPair('/Stats/comp2026/live_scores_backend_v1/nrl-01-001', null),
      );
      expect(
        capturedUpdates,
        containsPair('/Stats/comp2026/live_scores_backend_v1/afl-01-001', null),
      );
    });

    test(
      'scheduled fixture download records nothing_to_do when started games already have results',
      () async {
        final mockConfigRef = MockDatabaseReference();
        final mockConfigSnapshot = MockDataSnapshot();
        when(
          () => mockDb.ref('/AppConfig/currentDAUComp'),
        ).thenReturn(mockConfigRef);
        when(
          () => mockConfigRef.once(),
        ).thenAnswer((_) async => mockConfigSnapshot);
        when(() => mockConfigSnapshot.value).thenReturn('comp2026');

        final mockCompRef = MockDatabaseReference();
        final mockCompSnapshot = MockDataSnapshot();
        when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
        when(
          () => mockCompRef.once(),
        ).thenAnswer((_) async => mockCompSnapshot);
        when(() => mockCompSnapshot.value).thenReturn({
          'name': 'Comp 2026',
          'aflFixtureJsonURL': 'https://afl.example.com',
          'nrlFixtureJsonURL': 'https://nrl.example.com',
          'daurounds': [],
        });

        final mockGamesRef = MockDatabaseReference();
        final mockGamesSnapshot = MockDataSnapshot();
        when(
          () => mockDb.ref('/DAUCompsGames/comp2026'),
        ).thenReturn(mockGamesRef);
        when(
          () => mockGamesRef.once(),
        ).thenAnswer((_) async => mockGamesSnapshot);
        when(() => mockGamesSnapshot.value).thenReturn({
          'nrl-01-001': {
            'DateUtc': '2026-06-01T19:00:00Z',
            'HomeTeamScore': 24,
            'AwayTeamScore': 18,
          },
        });

        final mockStatusRef = MockDatabaseReference();
        when(
          () => mockDb.ref('/Stats/comp2026/scoring_status'),
        ).thenReturn(mockStatusRef);
        when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

        final result = await FixtureDownloader(
          db: mockDb,
          fetchFixtureJson: (_) async =>
              throw StateError('fetch should not run'),
        ).downloadScheduled(now: DateTime.parse('2026-07-01T12:00:00Z'));

        expect(result.outcome, FixtureDownloadOutcome.nothingToDo);
        expect(result.message, contains('Nothing to do'));
        final capturedStatus =
            verify(() => mockStatusRef.set(captureAny())).captured.single
                as Map<String, dynamic>;
        expect(capturedStatus['state'], 'nothing_to_do');
        expect(capturedStatus['triggeredBy'], 'scheduler');
        expect(capturedStatus.containsKey('lastAppliedAt'), isFalse);
      },
    );

    test(
      'scheduled fixture download applies fixture changes when a started game has no result',
      () async {
        final mockConfigRef = MockDatabaseReference();
        final mockConfigSnapshot = MockDataSnapshot();
        when(
          () => mockDb.ref('/AppConfig/currentDAUComp'),
        ).thenReturn(mockConfigRef);
        when(
          () => mockConfigRef.once(),
        ).thenAnswer((_) async => mockConfigSnapshot);
        when(() => mockConfigSnapshot.value).thenReturn('comp2026');

        final mockCompRef = MockDatabaseReference();
        final mockCompSnapshot = MockDataSnapshot();
        when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
        when(
          () => mockCompRef.once(),
        ).thenAnswer((_) async => mockCompSnapshot);
        when(() => mockCompSnapshot.value).thenReturn({
          'name': 'Comp 2026',
          'aflFixtureJsonURL': 'https://afl.example.com',
          'nrlFixtureJsonURL': 'https://nrl.example.com',
          'daurounds': [],
        });

        final mockGamesRef = MockDatabaseReference();
        final mockGamesSnapshot = MockDataSnapshot();
        when(
          () => mockDb.ref('/DAUCompsGames/comp2026'),
        ).thenReturn(mockGamesRef);
        when(
          () => mockGamesRef.once(),
        ).thenAnswer((_) async => mockGamesSnapshot);
        when(() => mockGamesSnapshot.value).thenReturn({
          'nrl-01-001': {
            'DateUtc': '2026-06-01T19:00:00Z',
            'HomeTeamScore': null,
            'AwayTeamScore': null,
          },
        });

        final mockLockRef = MockDatabaseReference();
        when(
          () => mockDb.ref('/AllDAUComps/comp2026/downloadLock'),
        ).thenReturn(mockLockRef);
        final mockTransactionResult = MockTransactionResult();
        when(() => mockTransactionResult.committed).thenReturn(true);
        when(() => mockLockRef.runTransaction(any())).thenAnswer((
          invocation,
        ) async {
          final handler =
              invocation.positionalArguments[0] as TransactionHandler;
          final mutableData = MutableData('downloadLock', null);
          final result = await handler(mutableData);
          if (result == null) {
            final abortResult = MockTransactionResult();
            when(() => abortResult.committed).thenReturn(false);
            return abortResult;
          }
          return mockTransactionResult;
        });
        when(() => mockLockRef.set(any())).thenAnswer((_) async {});

        final mockStatusRef = MockDatabaseReference();
        when(
          () => mockDb.ref('/Stats/comp2026/scoring_status'),
        ).thenReturn(mockStatusRef);
        when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

        final mockRootRef = MockDatabaseReference();
        when(() => mockDb.ref('/')).thenReturn(mockRootRef);
        when(() => mockRootRef.update(any())).thenAnswer((_) async {});

        final mockTeamsRef = MockDatabaseReference();
        final mockTeamsSnapshot = MockDataSnapshot();
        when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
        when(
          () => mockTeamsRef.once(),
        ).thenAnswer((_) async => mockTeamsSnapshot);
        when(() => mockTeamsSnapshot.value).thenReturn({});

        var afterSuccessfulDownloadCalls = 0;

        final mockNrlGames = [
          {
            'RoundNumber': 1,
            'MatchNumber': 1,
            'HomeTeam': ' Broncos ',
            'AwayTeam': ' Roosters ',
            'HomeTeamScore': 24,
            'AwayTeamScore': 18,
            'KickOffTime': '2026-06-02T19:00:00Z',
            'DateUtc': '2026-06-02T19:00:00Z',
          },
        ];

        final result = await FixtureDownloader(
          db: mockDb,
          fetchFixtureJson: (url) async {
            if (url.toString().contains('afl')) return [];
            return mockNrlGames;
          },
          afterSuccessfulDownload: (_, _) async {
            afterSuccessfulDownloadCalls += 1;
          },
        ).downloadScheduled(now: DateTime.parse('2026-07-01T12:00:00Z'));

        expect(result.outcome, FixtureDownloadOutcome.applied);
        expect(result.outcome.apiValue, 'applied');
        expect(result.message, contains('Found 1 NRL games and 0 AFL games'));
        expect(afterSuccessfulDownloadCalls, 1);
        verify(() => mockLockRef.runTransaction(any())).called(1);
        verify(() => mockLockRef.set(null)).called(1);
        final statuses = verify(
          () => mockStatusRef.set(captureAny()),
        ).captured.cast<Map<String, Object?>>();
        expect(statuses.map((status) => status['state']), [
          'downloading',
          'downloading',
          'applied',
        ]);
        expect(statuses.map((status) => status['triggeredBy']).toSet(), {
          'scheduler',
        });
        final capturedUpdates =
            verify(() => mockRootRef.update(captureAny())).captured.single
                as Map<String, dynamic>;
        expect(
          capturedUpdates,
          contains('/AllDAUComps/comp2026/lastFixtureUTC'),
        );
        expect(
          capturedUpdates,
          contains('/DAUCompsGames/comp2026/nrl-01-001/HomeTeamScore'),
        );
      },
    );

    test('reuses existing team keys case-insensitively', () async {
      final mockCompRef = MockDatabaseReference();
      final mockCompSnapshot = MockDataSnapshot();
      when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
      when(() => mockCompRef.once()).thenAnswer((_) async => mockCompSnapshot);
      when(() => mockCompSnapshot.value).thenReturn({
        'name': 'Comp 2026',
        'aflFixtureJsonURL': 'https://afl.example.com',
        'nrlFixtureJsonURL': 'https://nrl.example.com',
      });

      final mockLockRef = MockDatabaseReference();
      when(
        () => mockDb.ref('/AllDAUComps/comp2026/downloadLock'),
      ).thenReturn(mockLockRef);
      final mockTransactionResult = MockTransactionResult();
      when(() => mockTransactionResult.committed).thenReturn(true);
      when(() => mockLockRef.runTransaction(any())).thenAnswer((
        invocation,
      ) async {
        final handler = invocation.positionalArguments[0] as TransactionHandler;
        final mutableData = MutableData('downloadLock', null);
        final result = await handler(mutableData);
        if (result == null) {
          final abortResult = MockTransactionResult();
          when(() => abortResult.committed).thenReturn(false);
          return abortResult;
        }
        return mockTransactionResult;
      });
      when(() => mockLockRef.set(any())).thenAnswer((_) async {});

      final mockStatusRef = MockDatabaseReference();
      when(
        () => mockDb.ref('/Stats/comp2026/scoring_status'),
      ).thenReturn(mockStatusRef);
      when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

      final mockRootRef = MockDatabaseReference();
      when(() => mockDb.ref('/')).thenReturn(mockRootRef);
      when(() => mockRootRef.update(any())).thenAnswer((_) async {});

      final mockTeamsRef = MockDatabaseReference();
      final mockTeamsSnapshot = MockDataSnapshot();
      when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
      when(
        () => mockTeamsRef.once(),
      ).thenAnswer((_) async => mockTeamsSnapshot);
      when(() => mockTeamsSnapshot.value).thenReturn({
        'nrl-Broncos': {
          'league': 'nrl',
          'logoURI': 'assets/teams/nrl/Brisbane_colours.svg',
          'name': 'Broncos',
        },
      });

      final mockGamesRef = MockDatabaseReference();
      final mockGamesSnapshot = MockDataSnapshot();
      when(
        () => mockDb.ref('/DAUCompsGames/comp2026'),
      ).thenReturn(mockGamesRef);
      when(
        () => mockGamesRef.once(),
      ).thenAnswer((_) async => mockGamesSnapshot);
      when(() => mockGamesSnapshot.value).thenReturn(null);

      final mockNrlGames = [
        {
          'RoundNumber': 1,
          'MatchNumber': 1,
          'HomeTeam': ' Broncos ',
          'AwayTeam': ' Roosters ',
          'HomeTeamScore': 24,
          'AwayTeamScore': 18,
          'KickOffTime': '2026-06-02T19:00:00Z',
          'DateUtc': '2026-06-02T19:00:00Z',
        },
      ];

      await FixtureDownloader(
        db: mockDb,
        fetchFixtureJson: (url) async {
          if (url.toString().contains('afl')) return [];
          return mockNrlGames;
        },
      ).downloadForAdministrator(
        authUid: 'user123',
        compKey: 'comp2026',
        now: DateTime.parse('2026-05-25T12:00:00Z'),
        requireAdministrator: _allowAnyone,
      );

      final capturedUpdates =
          verify(() => mockRootRef.update(captureAny())).captured.single
              as Map<String, dynamic>;
      expect(capturedUpdates, isNot(contains('/Teams/nrl-broncos')));
      expect(capturedUpdates, contains('/Teams/nrl-roosters'));
      expect(capturedUpdates, isNot(contains('/Teams/nrl- broncos ')));
      expect(
        Map<String, dynamic>.from(
          capturedUpdates['/Teams/nrl-roosters'] as Map,
        ),
        containsPair('name', 'Roosters'),
      );
    });

    test(
      'ignores kickoff change in feed once stored kickoff has passed, including new kickoff inside grace period',
      () async {
        final storedKickoffStr = '2026-06-01T10:00:00Z';
        final storedKickoff = DateTime.parse(storedKickoffStr);
        // 16 minutes after stored kickoff: past the 900s grace period, so tipping
        // has closed and tips are visible.
        final now = storedKickoff.add(const Duration(minutes: 16));
        // Feed moves kickoff to 15 minutes after stored kickoff (still <= now,
        // but within 900s grace of now so without freezing tipping would reopen).
        final feedMovedInsideGraceStr = '2026-06-01T10:15:00Z';

        final mockCompRef = MockDatabaseReference();
        final mockCompSnapshot = MockDataSnapshot();
        when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
        when(
          () => mockCompRef.once(),
        ).thenAnswer((_) async => mockCompSnapshot);
        when(() => mockCompSnapshot.value).thenReturn({
          'name': 'Comp 2026',
          'aflFixtureJsonURL': 'https://afl.example.com',
          'nrlFixtureJsonURL': 'https://nrl.example.com',
          'combinedRounds2': [
            {
              'roundStartDate': '2026-06-01T07:00:00Z',
              'roundEndDate': '2026-06-01T13:00:00Z',
            },
          ],
        });

        final mockGamesRef = MockDatabaseReference();
        final mockGamesSnapshot = MockDataSnapshot();
        when(
          () => mockDb.ref('/DAUCompsGames/comp2026'),
        ).thenReturn(mockGamesRef);
        when(
          () => mockGamesRef.once(),
        ).thenAnswer((_) async => mockGamesSnapshot);
        when(() => mockGamesSnapshot.value).thenReturn({
          'nrl-01-001': {
            'DateUtc': storedKickoffStr,
            'DateUtcEpochMs': storedKickoff.millisecondsSinceEpoch,
            'HomeTeam': 'Broncos',
            'AwayTeam': 'Roosters',
            'RoundNumber': 1,
            'MatchNumber': 1,
          },
        });

        final mockLockRef = MockDatabaseReference();
        when(
          () => mockDb.ref('/AllDAUComps/comp2026/downloadLock'),
        ).thenReturn(mockLockRef);
        final mockTransactionResult = MockTransactionResult();
        when(() => mockTransactionResult.committed).thenReturn(true);
        when(() => mockLockRef.runTransaction(any())).thenAnswer((
          invocation,
        ) async {
          final handler =
              invocation.positionalArguments[0] as TransactionHandler;
          final mutableData = MutableData('downloadLock', null);
          await handler(mutableData);
          return mockTransactionResult;
        });
        when(() => mockLockRef.set(any())).thenAnswer((_) async {});

        final mockStatusRef = MockDatabaseReference();
        when(
          () => mockDb.ref('/Stats/comp2026/scoring_status'),
        ).thenReturn(mockStatusRef);
        when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

        final mockRootRef = MockDatabaseReference();
        when(() => mockDb.ref('/')).thenReturn(mockRootRef);
        when(() => mockRootRef.update(any())).thenAnswer((_) async {});

        final mockTeamsRef = MockDatabaseReference();
        final mockTeamsSnapshot = MockDataSnapshot();
        when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
        when(
          () => mockTeamsRef.once(),
        ).thenAnswer((_) async => mockTeamsSnapshot);
        when(() => mockTeamsSnapshot.value).thenReturn({
          'nrl-broncos': {'name': 'Broncos', 'league': 'nrl'},
          'nrl-roosters': {'name': 'Roosters', 'league': 'nrl'},
        });

        await FixtureDownloader(
          db: mockDb,
          fetchFixtureJson: (url) async {
            if (url.toString().contains('afl')) return [];
            return [
              {
                'RoundNumber': 1,
                'MatchNumber': 1,
                'HomeTeam': 'Broncos',
                'AwayTeam': 'Roosters',
                'DateUtc': feedMovedInsideGraceStr,
              },
            ];
          },
        ).downloadForAdministrator(
          authUid: 'user123',
          compKey: 'comp2026',
          now: now,
          requireAdministrator: _allowAnyone,
        );

        final capturedUpdates =
            verify(() => mockRootRef.update(captureAny())).captured.single
                as Map<String, dynamic>;
        expect(
          capturedUpdates['/DAUCompsGames/comp2026/nrl-01-001/DateUtc'],
          storedKickoffStr,
        );
        expect(
          capturedUpdates['/DAUCompsGames/comp2026/nrl-01-001/DateUtcEpochMs'],
          storedKickoff.millisecondsSinceEpoch,
        );
        expect(
          tippingHasClosed(
            DateTime.parse(
              capturedUpdates['/DAUCompsGames/comp2026/nrl-01-001/DateUtc']
                  as String,
            ),
            now,
            900,
          ),
          isTrue,
        );
      },
    );

    test(
      'moving a live-scored game from round 1 to round 2 recalculates ends (empty round gets end=start) and rescores both rounds',
      () async {
        final mockDb = MockDatabase();
        final mockCompRef = MockDatabaseReference();
        final mockCompSnapshot = MockDataSnapshot();
        final mockGamesRef = MockDatabaseReference();
        final mockGamesSnapshot = MockDataSnapshot();
        final mockLockRef = MockDatabaseReference();
        final mockStatusRef = MockDatabaseReference();
        final mockRootRef = MockDatabaseReference();
        final mockTeamsRef = MockDatabaseReference();
        final mockTeamsSnapshot = MockDataSnapshot();
        final mockLiveScoresRef = MockDatabaseReference();
        final mockLiveScoresSnapshot = MockDataSnapshot();
        final mockAllTippersRef = MockDatabaseReference();
        final mockAllTippersSnapshot = MockDataSnapshot();
        final mockAllTipsRef = MockDatabaseReference();
        final mockAllTipsSnapshot = MockDataSnapshot();
        final mockIdempotencyRef = MockDatabaseReference();
        final mockRoundOneStatsRootRef = MockDatabaseReference();
        final mockRoundTwoStatsRootRef = MockDatabaseReference();
        final mockGameStatsRootRef = MockDatabaseReference();
        final mockTransactionResult = MockTransactionResult();

        final now = DateTime.parse('2026-06-02T11:00:00Z');

        final compJson = <String, dynamic>{
          'name': 'Comp 2026',
          'aflFixtureJsonURL': 'https://afl.example.com',
          'nrlFixtureJsonURL': 'https://nrl.example.com',
          'combinedRounds2': [
            {
              'roundStartDate': '2026-06-01T00:00:00Z',
              'roundEndDate': '2026-06-02T13:00:00Z',
            },
            {
              'roundStartDate': '2026-06-08T00:00:00Z',
              // Admin moved round 2 start to 2026-06-02 before nrl-01-001.
              'adminOverrideRoundStartDate': '2026-06-02T00:00:00Z',
              'roundEndDate': '2026-06-08T13:00:00Z',
            },
          ],
        };

        final gamesJson = <String, dynamic>{
          'nrl-01-001': {
            'RoundNumber': 1,
            'MatchNumber': 1,
            'HomeTeam': 'Broncos',
            'AwayTeam': 'Roosters',
            'Location': 'Suncorp',
            'DateUtc': '2026-06-02 10:00:00Z',
          },
        };

        when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
        when(
          () => mockCompRef.once(),
        ).thenAnswer((_) async => mockCompSnapshot);
        when(() => mockCompSnapshot.value).thenReturn(compJson);

        when(
          () => mockDb.ref('/DAUCompsGames/comp2026'),
        ).thenReturn(mockGamesRef);
        when(
          () => mockGamesRef.once(),
        ).thenAnswer((_) async => mockGamesSnapshot);
        when(() => mockGamesSnapshot.value).thenReturn(gamesJson);

        when(
          () => mockDb.ref('/AllDAUComps/comp2026/downloadLock'),
        ).thenReturn(mockLockRef);
        when(() => mockTransactionResult.committed).thenReturn(true);
        when(() => mockLockRef.runTransaction(any())).thenAnswer((
          invocation,
        ) async {
          final handler =
              invocation.positionalArguments[0] as TransactionHandler;
          final mutableData = MutableData('downloadLock', null);
          await handler(mutableData);
          return mockTransactionResult;
        });
        when(() => mockLockRef.set(any())).thenAnswer((_) async {});

        when(
          () => mockDb.ref('/Stats/comp2026/scoring_status'),
        ).thenReturn(mockStatusRef);
        when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

        when(() => mockDb.ref('/')).thenReturn(mockRootRef);
        when(() => mockRootRef.update(any())).thenAnswer((_) async {});

        when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
        when(
          () => mockTeamsRef.once(),
        ).thenAnswer((_) async => mockTeamsSnapshot);
        when(() => mockTeamsSnapshot.value).thenReturn({
          'nrl-broncos': {'name': 'Broncos', 'league': 'nrl'},
          'nrl-roosters': {'name': 'Roosters', 'league': 'nrl'},
        });

        await FixtureDownloader(
          db: mockDb,
          fetchFixtureJson: (url) async {
            if (url.toString().contains('afl')) return [];
            return [
              {
                'RoundNumber': 1,
                'MatchNumber': 1,
                'HomeTeam': 'Broncos',
                'AwayTeam': 'Roosters',
                'Location': 'Suncorp',
                'DateUtc': '2026-06-02 10:00:00Z',
              },
            ];
          },
        ).downloadForAdministrator(
          authUid: 'admin-uid',
          compKey: 'comp2026',
          now: now,
          requireAdministrator: _allowAnyone,
        );

        final capturedUpdates =
            verify(() => mockRootRef.update(captureAny())).captured.single
                as Map<String, dynamic>;

        // Source round (index 0) now has no games -> end = start.
        expect(
          capturedUpdates['/AllDAUComps/comp2026/combinedRounds2/0/roundEndDate'],
          '2026-06-01 00:00:00Z',
        );
        // Destination round (index 1) end recalculated from moved game + 3h.
        expect(
          capturedUpdates['/AllDAUComps/comp2026/combinedRounds2/1/roundEndDate'],
          '2026-06-02 13:00:00Z',
        );

        // Apply recalculated end dates before running full backend rescore.
        final rounds = compJson['combinedRounds2'] as List<Object?>;
        (rounds[0] as Map<String, dynamic>)['roundEndDate'] =
            capturedUpdates['/AllDAUComps/comp2026/combinedRounds2/0/roundEndDate'];
        (rounds[1] as Map<String, dynamic>)['roundEndDate'] =
            capturedUpdates['/AllDAUComps/comp2026/combinedRounds2/1/roundEndDate'];

        when(
          () => mockDb.ref(
            '/Stats/comp2026/scoring_idempotency_backend_v1/admin-rescore-move',
          ),
        ).thenReturn(mockIdempotencyRef);
        when(() => mockIdempotencyRef.runTransaction(any())).thenAnswer((
          invocation,
        ) async {
          final handler =
              invocation.positionalArguments[0] as TransactionHandler;
          final mutableData = MutableData('admin-rescore-move', null);
          await handler(mutableData);
          return mockTransactionResult;
        });
        when(() => mockIdempotencyRef.set(any())).thenAnswer((_) async {});

        // Live crowd-sourced score makes the started-unscored game carry points.
        when(
          () => mockDb.ref('/Stats/comp2026/live_scores_backend_v1'),
        ).thenReturn(mockLiveScoresRef);
        when(
          () => mockLiveScoresRef.once(),
        ).thenAnswer((_) async => mockLiveScoresSnapshot);
        when(() => mockLiveScoresSnapshot.value).thenReturn({
          'nrl-01-001': {
            'current': {
              'crowdSourcedScores': {
                '0': {
                  'submittedTimeUTC': '2026-06-02T10:20:00Z',
                  'scoreTeam': 'home',
                  'tipperID': 'score-tipper',
                  'interimScore': 20,
                  'gameComplete': false,
                },
                '1': {
                  'submittedTimeUTC': '2026-06-02T10:21:00Z',
                  'scoreTeam': 'away',
                  'tipperID': 'score-tipper',
                  'interimScore': 10,
                  'gameComplete': false,
                },
              },
            },
          },
        });

        _stubNoPrivateTippers(mockDb);
        when(() => mockDb.ref('/AllTippers')).thenReturn(mockAllTippersRef);
        when(
          () => mockAllTippersRef.once(),
        ).thenAnswer((_) async => mockAllTippersSnapshot);
        when(() => mockAllTippersSnapshot.value).thenReturn({
          'tipper-1': {
            'authuid': 'auth-1',
            'email': 'tipper@example.com',
            'name': 'Tipper',
            'tipperRole': 'tipper',
            'compsParticipatedIn': ['comp2026'],
            'isAnonymous': false,
          },
        });

        when(() => mockDb.ref('/AllTips/comp2026')).thenReturn(mockAllTipsRef);
        when(
          () => mockAllTipsRef.once(),
        ).thenAnswer((_) async => mockAllTipsSnapshot);
        when(() => mockAllTipsSnapshot.value).thenReturn({
          'tipper-1': {
            'nrl-01-001': {'r': 'b', 't': 1760000001},
          },
        });

        when(
          () => mockDb.ref('/Stats/comp2026/round_stats_backend_v1/1'),
        ).thenReturn(mockRoundOneStatsRootRef);
        when(
          () => mockRoundOneStatsRootRef.set(any()),
        ).thenAnswer((_) async {});
        when(
          () => mockDb.ref('/Stats/comp2026/round_stats_backend_v1/2'),
        ).thenReturn(mockRoundTwoStatsRootRef);
        when(
          () => mockRoundTwoStatsRootRef.set(any()),
        ).thenAnswer((_) async {});
        when(
          () => mockDb.ref('/Stats/comp2026/game_stats_backend_v1'),
        ).thenReturn(mockGameStatsRootRef);
        when(() => mockGameStatsRootRef.set(any())).thenAnswer((_) async {});

        final rescoreResult = await executeBackendScoringCommand(
          db: mockDb,
          command: BackendScoringCommand(
            commandType: BackendScoringCommandType.adminRescore,
            compKey: 'comp2026',
            roundNumber: null,
            tipperId: null,
            gameKey: null,
            sourceEventId: 'admin-rescore-move',
            sourcePath: '/admin/backendScoring/adminRescore',
            scopeKey: 'comp:comp2026/all_rounds/all_tippers',
            commandId: 'admin-rescore-move',
          ),
          now: now,
        );

        expect(rescoreResult.skipped, isFalse);
        expect(rescoreResult.message, contains('1 rounds'));
        expect(rescoreResult.message, contains('skipped 1 empty rounds'));

        // Points left round 1 (replaced with null) and appeared in round 2.
        verify(() => mockRoundOneStatsRootRef.set(null)).called(1);
        final roundTwoStats =
            verify(
                  () => mockRoundTwoStatsRootRef.set(captureAny()),
                ).captured.single
                as Map<String, dynamic>;
        expect(roundTwoStats['tipper-1'], isA<Map>());
        expect((roundTwoStats['tipper-1'] as Map)['nS'], 2);
      },
    );
  });

  group('executeAdminScoringRescore tests', () {
    test('rejects non-admin callers before scoring', () async {
      final db = FakeReadDatabase(const {});

      await expectLater(
        executeAdminScoringRescore(
          authUid: 'user123',
          compKey: 'comp2026',
          db: db,
          now: DateTime.parse('2026-07-19T12:00:00Z'),
        ),
        throwsA(isA<PermissionDeniedError>()),
      );
    });

    test('admin caller executes a full-comp backend rescore command', () async {
      final db = FakeReadDatabase(const {});
      BackendScoringCommand? capturedCommand;
      Object? capturedDb;
      final now = DateTime.parse('2026-07-19T12:00:00Z');

      final result = await executeAdminScoringRescore(
        authUid: 'admin123',
        requireAdministrator: _allowAnyone,
        compKey: 'comp2026',
        db: db,
        now: now,
        executeCommand: ({required db, required command, required now}) async {
          capturedDb = db;
          capturedCommand = command;
          return BackendScoringCommandResult(
            status: 'completed',
            skipped: false,
            commandId: command.commandId,
            commandType: command.commandType.apiValue,
            scopeKey: command.scopeKey,
            compKey: command.compKey,
            message: 'Backend rescore complete.',
          );
        },
      );

      expect(capturedDb, same(db));
      expect(
        capturedCommand?.commandType,
        BackendScoringCommandType.adminRescore,
      );
      expect(capturedCommand?.compKey, 'comp2026');
      expect(capturedCommand?.scopeKey, 'comp:comp2026/all_rounds/all_tippers');
      expect(capturedCommand?.roundNumber, isNull);
      expect(capturedCommand?.tipperId, isNull);
      expect(result.status, 'completed');
      expect(result.message, 'Backend rescore complete.');
    });
  });

  group('checkFixtureUrlActive tests', () {
    // With the administrator check stubbed out, checking a url reads nothing.
    final reads = <String>[];
    setUp(reads.clear);
    tearDown(() => expect(reads, isEmpty, reason: 'read the database'));

    test('rejects non-admin callers before checking the url', () async {
      await expectLater(
        checkFixtureUrlActive(
          authUid: 'user123',
          db: FakeReadDatabase(const {}),
          url: 'https://example.com/fixture.json',
          checkUrl: (_) async => true,
        ),
        throwsA(isA<PermissionDeniedError>()),
      );
    });

    test('rejects a malformed url for an admin caller', () async {
      await expectLater(
        checkFixtureUrlActive(
          authUid: 'admin123',
          db: _RecordingDatabase(reads),
          requireAdministrator: _allowAnyone,
          url: 'not a url',
          checkUrl: (_) async => true,
        ),
        throwsA(isA<InvalidArgumentError>()),
      );
    });

    test(
      'returns the checker result for an admin caller with a valid url',
      () async {
        Uri? checkedUri;

        final active = await checkFixtureUrlActive(
          authUid: 'admin123',
          db: _RecordingDatabase(reads),
          requireAdministrator: _allowAnyone,
          url: 'https://example.com/fixture.json',
          checkUrl: (uri) async {
            checkedUri = uri;
            return false;
          },
          resolveHost: (_) async => [InternetAddress('93.184.216.34')],
        );

        expect(active, isFalse);
        expect(checkedUri, Uri.parse('https://example.com/fixture.json'));
      },
    );

    test('rejects a non-http(s) scheme for an admin caller', () async {
      await expectLater(
        checkFixtureUrlActive(
          authUid: 'admin123',
          db: _RecordingDatabase(reads),
          requireAdministrator: _allowAnyone,
          url: 'file:///etc/passwd',
          checkUrl: (_) async => true,
        ),
        throwsA(isA<InvalidArgumentError>()),
      );
    });

    test(
      'rejects a url whose literal host is a private/loopback address',
      () async {
        await expectLater(
          checkFixtureUrlActive(
            authUid: 'admin123',
            db: _RecordingDatabase(reads),
            requireAdministrator: _allowAnyone,
            url: 'http://169.254.169.254/latest/meta-data/',
            checkUrl: (_) async => true,
          ),
          throwsA(isA<InvalidArgumentError>()),
        );
      },
    );

    test(
      'rejects a url whose hostname resolves to a private address',
      () async {
        await expectLater(
          checkFixtureUrlActive(
            authUid: 'admin123',
            db: _RecordingDatabase(reads),
            requireAdministrator: _allowAnyone,
            url: 'https://internal.example.com/fixture.json',
            checkUrl: (_) async => true,
            resolveHost: (_) async => [InternetAddress('10.1.2.3')],
          ),
          throwsA(isA<InvalidArgumentError>()),
        );
      },
    );
  });

  group('isAllowedFixtureUrlHost tests', () {
    test('rejects known-blocked hostnames without a lookup', () async {
      var lookupCalled = false;
      final allowed = await isAllowedFixtureUrlHost(
        Uri.parse('http://metadata.google.internal/computeMetadata/v1/'),
        resolveHost: (_) async {
          lookupCalled = true;
          return [];
        },
      );

      expect(allowed, isFalse);
      expect(lookupCalled, isFalse);
    });

    test('rejects an IP-literal host without a lookup', () async {
      var lookupCalled = false;
      final allowed = await isAllowedFixtureUrlHost(
        Uri.parse('http://127.0.0.1/fixture.json'),
        resolveHost: (_) async {
          lookupCalled = true;
          return [];
        },
      );

      expect(allowed, isFalse);
      expect(lookupCalled, isFalse);
    });

    test('allows a public IP-literal host', () async {
      final allowed = await isAllowedFixtureUrlHost(
        Uri.parse('http://93.184.216.34/fixture.json'),
      );

      expect(allowed, isTrue);
    });

    test('rejects a hostname when every resolved address is blocked', () async {
      final allowed = await isAllowedFixtureUrlHost(
        Uri.parse('https://internal.example.com/fixture.json'),
        resolveHost: (_) async => [InternetAddress('192.168.1.5')],
      );

      expect(allowed, isFalse);
    });

    test('allows a hostname when it resolves to a public address', () async {
      final allowed = await isAllowedFixtureUrlHost(
        Uri.parse('https://fixtures.example.com/fixture.json'),
        resolveHost: (_) async => [InternetAddress('93.184.216.34')],
      );

      expect(allowed, isTrue);
    });

    test('rejects a hostname when the lookup fails', () async {
      final allowed = await isAllowedFixtureUrlHost(
        Uri.parse('https://does-not-resolve.example.com/fixture.json'),
        resolveHost: (_) async => throw Exception('lookup failed'),
      );

      expect(allowed, isFalse);
    });
  });

  group('isDisallowedFixtureUrlAddress tests', () {
    test('flags loopback, link-local, and multicast addresses', () {
      expect(
        isDisallowedFixtureUrlAddress(InternetAddress('127.0.0.1')),
        isTrue,
      );
      expect(isDisallowedFixtureUrlAddress(InternetAddress('::1')), isTrue);
      expect(
        isDisallowedFixtureUrlAddress(InternetAddress('169.254.169.254')),
        isTrue,
      );
      expect(
        isDisallowedFixtureUrlAddress(InternetAddress('224.0.0.1')),
        isTrue,
      );
    });

    test('flags RFC1918 private ranges', () {
      expect(
        isDisallowedFixtureUrlAddress(InternetAddress('10.0.0.1')),
        isTrue,
      );
      expect(
        isDisallowedFixtureUrlAddress(InternetAddress('172.16.0.1')),
        isTrue,
      );
      expect(
        isDisallowedFixtureUrlAddress(InternetAddress('172.31.255.255')),
        isTrue,
      );
      expect(
        isDisallowedFixtureUrlAddress(InternetAddress('172.32.0.1')),
        isFalse,
      );
      expect(
        isDisallowedFixtureUrlAddress(InternetAddress('192.168.1.1')),
        isTrue,
      );
    });

    test('flags IPv6 unique-local addresses', () {
      expect(isDisallowedFixtureUrlAddress(InternetAddress('fc00::1')), isTrue);
      expect(isDisallowedFixtureUrlAddress(InternetAddress('fd12::1')), isTrue);
    });

    test('allows public addresses', () {
      expect(
        isDisallowedFixtureUrlAddress(InternetAddress('93.184.216.34')),
        isFalse,
      );
      expect(
        isDisallowedFixtureUrlAddress(InternetAddress('2606:2800:220:1::1')),
        isFalse,
      );
    });
  });

  group('fetchFixtureUrlActive tests', () {
    test('returns true for a 200 response with no redirect', () async {
      final requestedUris = <Uri>[];

      final active = await fetchFixtureUrlActive(
        Uri.parse('https://example.com/fixture.json'),
        resolveHost: (_) async => [InternetAddress('93.184.216.34')],
        fetchHop: (uri) async {
          requestedUris.add(uri);
          return const FixtureUrlHopResult(statusCode: 200);
        },
      );

      expect(active, isTrue);
      expect(requestedUris, [Uri.parse('https://example.com/fixture.json')]);
    });

    test('returns false when the request fails', () async {
      final requestedUris = <Uri>[];

      final active = await fetchFixtureUrlActive(
        Uri.parse('https://example.com/fixture.json'),
        resolveHost: (_) async => [InternetAddress('93.184.216.34')],
        fetchHop: (uri) async {
          requestedUris.add(uri);
          throw const SocketException('unreachable');
        },
      );

      expect(active, isFalse);
      expect(requestedUris, [Uri.parse('https://example.com/fixture.json')]);
    });

    test('returns false for a non-redirect, non-200 response', () async {
      final active = await fetchFixtureUrlActive(
        Uri.parse('https://example.com/fixture.json'),
        resolveHost: (_) async => [InternetAddress('93.184.216.34')],
        fetchHop: (_) async => const FixtureUrlHopResult(statusCode: 404),
      );

      expect(active, isFalse);
    });

    test(
      'follows a redirect to an allowed host and returns the final result',
      () async {
        final requestedUris = <Uri>[];

        final active = await fetchFixtureUrlActive(
          Uri.parse('https://example.com/fixture.json'),
          resolveHost: (host) async => [
            if (host == 'example.com')
              InternetAddress('93.184.216.34')
            else
              InternetAddress('93.184.216.35'),
          ],
          fetchHop: (uri) async {
            requestedUris.add(uri);
            if (uri.host == 'example.com') {
              return const FixtureUrlHopResult(
                statusCode: 302,
                redirectLocation: 'https://cdn.example.com/fixture.json',
              );
            }
            return const FixtureUrlHopResult(statusCode: 200);
          },
        );

        expect(active, isTrue);
        expect(requestedUris, [
          Uri.parse('https://example.com/fixture.json'),
          Uri.parse('https://cdn.example.com/fixture.json'),
        ]);
      },
    );

    test(
      'resolves a relative redirect location against the current uri',
      () async {
        final requestedUris = <Uri>[];

        final active = await fetchFixtureUrlActive(
          Uri.parse('https://example.com/a/fixture.json'),
          resolveHost: (_) async => [InternetAddress('93.184.216.34')],
          fetchHop: (uri) async {
            requestedUris.add(uri);
            if (requestedUris.length == 1) {
              return const FixtureUrlHopResult(
                statusCode: 301,
                redirectLocation: '/b/fixture.json',
              );
            }
            return const FixtureUrlHopResult(statusCode: 200);
          },
        );

        expect(active, isTrue);
        expect(requestedUris, [
          Uri.parse('https://example.com/a/fixture.json'),
          Uri.parse('https://example.com/b/fixture.json'),
        ]);
      },
    );

    test(
      'rejects a redirect to a private/loopback address instead of following it',
      () async {
        final requestedUris = <Uri>[];

        final active = await fetchFixtureUrlActive(
          Uri.parse('https://example.com/fixture.json'),
          resolveHost: (_) async => [InternetAddress('93.184.216.34')],
          fetchHop: (uri) async {
            requestedUris.add(uri);
            return const FixtureUrlHopResult(
              statusCode: 302,
              redirectLocation: 'http://169.254.169.254/latest/meta-data/',
            );
          },
        );

        expect(active, isFalse);
        // Only the initial (allowed) host was ever actually requested — the
        // disallowed redirect target must be rejected before being fetched.
        expect(requestedUris, [Uri.parse('https://example.com/fixture.json')]);
      },
    );

    test('gives up after exceeding the maximum redirect hops', () async {
      var fetchCount = 0;

      final active = await fetchFixtureUrlActive(
        Uri.parse('https://example.com/fixture.json'),
        resolveHost: (_) async => [InternetAddress('93.184.216.34')],
        fetchHop: (uri) async {
          fetchCount += 1;
          return FixtureUrlHopResult(
            statusCode: 302,
            redirectLocation: '$uri?hop=$fetchCount',
          );
        },
      );

      expect(active, isFalse);
      expect(fetchCount, maxFixtureUrlRedirectHops + 1);
    });

    test(
      'returns false when a redirect response has no location header',
      () async {
        final active = await fetchFixtureUrlActive(
          Uri.parse('https://example.com/fixture.json'),
          resolveHost: (_) async => [InternetAddress('93.184.216.34')],
          fetchHop: (_) async => const FixtureUrlHopResult(statusCode: 302),
        );

        expect(active, isFalse);
      },
    );
  });

  group('backend scoring command tests', () {
    test('parses a tipWritten command payload', () {
      final command = BackendScoringCommand.fromJson({
        'commandType': 'tipWritten',
        'compKey': 'comp2026',
        'tipperId': 'tipper-1',
        'gameKey': 'nrl-01-001',
        'sourceEventId': 'event-123',
        'sourcePath': '/AllTips/comp2026/tipper-1/nrl-01-001',
        'scopeKey': 'comp:comp2026/game:nrl-01-001/tipper:tipper-1',
        'commandId': 'event-123',
      });

      expect(command.commandType, BackendScoringCommandType.tipWritten);
      expect(command.compKey, 'comp2026');
      expect(command.roundNumber, isNull);
      expect(command.tipperId, 'tipper-1');
      expect(command.gameKey, 'nrl-01-001');
    });

    test('rejects incomplete tipWritten command payloads', () {
      expect(
        () => BackendScoringCommand.fromJson({
          'commandType': 'tipWritten',
          'compKey': 'comp2026',
          'tipperId': 'tipper-1',
          'sourceEventId': 'event-123',
          'sourcePath': '/AllTips/comp2026/tipper-1/nrl-01-001',
          'scopeKey': 'comp:comp2026/game:nrl-01-001/tipper:tipper-1',
          'commandId': 'event-123',
        }),
        throwsArgumentError,
      );
    });

    test('rejects command IDs that are unsafe RTDB keys', () {
      expect(
        () => BackendScoringCommand.fromJson({
          'commandType': 'tipWritten',
          'compKey': 'comp2026',
          'tipperId': 'tipper-1',
          'gameKey': 'nrl-01-001',
          'sourceEventId': 'event/unsafe',
          'sourcePath': '/AllTips/comp2026/tipper-1/nrl-01-001',
          'scopeKey': 'comp:comp2026/game:nrl-01-001/tipper:tipper-1',
          'commandId': 'event/unsafe',
        }),
        throwsArgumentError,
      );
    });

    test('parses a liveScoreWritten command payload', () {
      final command = BackendScoringCommand.fromJson({
        'commandType': 'liveScoreWritten',
        'compKey': 'comp2026',
        'gameKey': 'nrl-01-001',
        'sourceEventId': 'event-live-1',
        'sourcePath':
            '/Stats/comp2026/live_scores_backend_v1/nrl-01-001/current',
        'scopeKey': 'comp:comp2026/game:nrl-01-001',
        'commandId': 'event-live-1',
      });

      expect(command.commandType, BackendScoringCommandType.liveScoreWritten);
      expect(command.compKey, 'comp2026');
      expect(command.roundNumber, isNull);
      expect(command.tipperId, isNull);
      expect(command.gameKey, 'nrl-01-001');
    });

    test('parses an adminRescore command payload', () {
      final command = BackendScoringCommand.fromJson({
        'commandType': 'adminRescore',
        'compKey': 'comp2026',
        'roundNumber': 13,
        'sourceEventId': 'admin-13',
        'sourcePath': '/admin/backendScoring/adminRescore',
        'scopeKey': 'comp:comp2026/round:13/all_tippers',
        'commandId': 'admin-13',
      });

      expect(command.commandType, BackendScoringCommandType.adminRescore);
      expect(command.compKey, 'comp2026');
      expect(command.roundNumber, 13);
      expect(command.tipperId, isNull);
      expect(command.gameKey, isNull);
    });

    test('parses an all-round adminRescore command payload', () {
      final command = BackendScoringCommand.fromJson({
        'commandType': 'adminRescore',
        'compKey': 'comp2026',
        'sourceEventId': 'admin-all',
        'sourcePath': '/admin/backendScoring/adminRescore',
        'scopeKey': 'comp:comp2026/all_rounds/all_tippers',
        'commandId': 'admin-all',
      });

      expect(command.commandType, BackendScoringCommandType.adminRescore);
      expect(command.compKey, 'comp2026');
      expect(command.roundNumber, isNull);
      expect(command.tipperId, isNull);
      expect(command.gameKey, isNull);
    });

    test('skips replayed completed commands without recalculating', () async {
      final mockDb = MockDatabase();
      final mockIdempotencyRef = MockDatabaseReference();
      final mockSnapshot = MockDataSnapshot();
      final mockTransactionResult = MockTransactionResult();
      final command = BackendScoringCommand(
        commandType: BackendScoringCommandType.tipWritten,
        compKey: 'comp2026',
        roundNumber: null,
        tipperId: 'tipper-1',
        gameKey: 'nrl-01-001',
        sourceEventId: 'event-123',
        sourcePath: '/AllTips/comp2026/tipper-1/nrl-01-001',
        scopeKey: 'comp:comp2026/game:nrl-01-001/tipper:tipper-1',
        commandId: 'event-123',
      );

      when(
        () => mockDb.ref(
          '/Stats/comp2026/scoring_idempotency_backend_v1/event-123',
        ),
      ).thenReturn(mockIdempotencyRef);
      when(() => mockTransactionResult.committed).thenReturn(false);
      when(() => mockIdempotencyRef.runTransaction(any())).thenAnswer((
        invocation,
      ) async {
        final handler = invocation.positionalArguments[0] as TransactionHandler;
        final mutableData = MutableData(
          'event-123',
          BackendScoringIdempotencyRecord(
            status: BackendScoringIdempotencyStatus.completed,
            commandId: 'event-123',
            commandType: 'tipWritten',
            compKey: 'comp2026',
            sourceEventId: 'event-123',
            sourcePath: '/AllTips/comp2026/tipper-1/nrl-01-001',
            scopeKey: 'round:1/tipper:tipper-1',
            startedAt: '2026-06-03T12:00:00Z',
            completedAt: '2026-06-03T12:00:01Z',
            expiresAt: '2026-06-04T12:00:00Z',
          ).toJson(),
        );
        final result = await handler(mutableData);
        if (result == null) {
          return mockTransactionResult;
        }
        final committedResult = MockTransactionResult();
        when(() => committedResult.committed).thenReturn(true);
        return committedResult;
      });
      when(
        () => mockIdempotencyRef.once(),
      ).thenAnswer((_) async => mockSnapshot);
      when(() => mockSnapshot.value).thenReturn({
        'status': 'completed',
        'commandId': 'event-123',
        'commandType': 'tipWritten',
        'compKey': 'comp2026',
        'sourceEventId': 'event-123',
        'sourcePath': '/AllTips/comp2026/tipper-1/nrl-01-001',
        'scopeKey': 'comp:comp2026/game:nrl-01-001/tipper:tipper-1',
        'startedAt': '2026-06-03T12:00:00Z',
        'completedAt': '2026-06-03T12:00:01Z',
        'expiresAt': '2026-06-04T12:00:00Z',
      });

      final result = await executeBackendScoringCommand(
        db: mockDb,
        command: command,
        now: DateTime.parse('2026-06-03T12:30:00Z'),
      );

      expect(result.skipped, isTrue);
      expect(result.status, 'completed');
      verifyNever(() => mockIdempotencyRef.set(any()));
      verify(() => mockIdempotencyRef.runTransaction(any())).called(1);
    });

    test('skips in-progress commands after a transaction retry', () async {
      final mockDb = MockDatabase();
      final mockIdempotencyRef = MockDatabaseReference();
      final mockSnapshot = MockDataSnapshot();
      final mockTransactionResult = MockTransactionResult();
      final command = BackendScoringCommand(
        commandType: BackendScoringCommandType.tipWritten,
        compKey: 'comp2026',
        roundNumber: null,
        tipperId: 'tipper-1',
        gameKey: 'nrl-01-001',
        sourceEventId: 'event-124',
        sourcePath: '/AllTips/comp2026/tipper-1/nrl-01-001',
        scopeKey: 'comp:comp2026/game:nrl-01-001/tipper:tipper-1',
        commandId: 'event-124',
      );

      when(
        () => mockDb.ref(
          '/Stats/comp2026/scoring_idempotency_backend_v1/event-124',
        ),
      ).thenReturn(mockIdempotencyRef);
      when(() => mockTransactionResult.committed).thenReturn(false);
      when(() => mockIdempotencyRef.runTransaction(any())).thenAnswer((
        invocation,
      ) async {
        final handler = invocation.positionalArguments[0] as TransactionHandler;
        final mutableData = MutableData('event-124', null);
        final result = await handler(mutableData);
        if (result == null) {
          return mockTransactionResult;
        }
        final retryMutableData = MutableData(
          'event-124',
          BackendScoringIdempotencyRecord(
            status: BackendScoringIdempotencyStatus.started,
            commandId: 'event-124',
            commandType: 'tipWritten',
            compKey: 'comp2026',
            sourceEventId: 'event-124',
            sourcePath: '/AllTips/comp2026/tipper-1/nrl-01-001',
            scopeKey: 'comp:comp2026/game:nrl-01-001/tipper:tipper-1',
            startedAt: '2026-06-03T12:00:00Z',
            expiresAt: '2026-06-04T12:00:00Z',
          ).toJson(),
        );
        await handler(retryMutableData);
        return mockTransactionResult;
      });
      when(
        () => mockIdempotencyRef.once(),
      ).thenAnswer((_) async => mockSnapshot);
      when(() => mockSnapshot.value).thenReturn({
        'status': 'started',
        'commandId': 'event-124',
        'commandType': 'tipWritten',
        'compKey': 'comp2026',
        'sourceEventId': 'event-124',
        'sourcePath': '/AllTips/comp2026/tipper-1/nrl-01-001',
        'scopeKey': 'comp:comp2026/game:nrl-01-001/tipper:tipper-1',
        'startedAt': '2026-06-03T12:00:00Z',
        'expiresAt': '2026-06-04T12:00:00Z',
      });

      final result = await executeBackendScoringCommand(
        db: mockDb,
        command: command,
        now: DateTime.parse('2026-06-03T12:30:00Z'),
      );

      expect(result.skipped, isTrue);
      expect(result.status, 'started');
      verify(() => mockIdempotencyRef.runTransaction(any())).called(1);
      verify(() => mockIdempotencyRef.once()).called(1);
      verifyNever(
        () => mockDb.ref('/Stats/comp2026/round_stats_backend_v1/1/tipper-1'),
      );
    });

    // fixtureCaseDiffers: the fixture names the teams in a different case from
    // the stored team keys (e.g. 'GWS Giants' becoming 'GWS GIANTS'). Scoring
    // must still resolve both games to the existing teams.
    for (final (hasGraceTip, fixtureCaseDiffers) in [
      (false, false),
      (true, false),
      (false, true),
    ]) {
      test(
        'tipWritten scores ${hasGraceTip ? 'a submitted grace-period tip' : 'default Away'} in the target round${fixtureCaseDiffers ? ' when fixture team names differ in case from team keys' : ''}',
        () async {
          final mockDb = MockDatabase();
          final mockCompRef = MockDatabaseReference();
          final mockCompSnapshot = MockDataSnapshot();
          final mockTeamsRef = MockDatabaseReference();
          final mockTeamsSnapshot = MockDataSnapshot();
          final mockGamesRef = MockDatabaseReference();
          final mockGamesSnapshot = MockDataSnapshot();
          final mockTipsRef = MockDatabaseReference();
          final mockTipsSnapshot = MockDataSnapshot();
          final mockLiveScoresRef = MockDatabaseReference();
          final mockLiveScoresSnapshot = MockDataSnapshot();
          final mockTipperRef = MockDatabaseReference();
          final mockTipperSnapshot = MockDataSnapshot();
          final mockIdempotencyRef = MockDatabaseReference();
          final mockRoundStatsRef = MockDatabaseReference();
          final mockOtherRoundStatsRef = MockDatabaseReference();
          final mockStatusRef = MockDatabaseReference();
          final mockTransactionResult = MockTransactionResult();
          Map<String, dynamic>? capturedStartedIdempotencyRecord;

          final command = BackendScoringCommand(
            commandType: BackendScoringCommandType.tipWritten,
            compKey: 'comp2026',
            roundNumber: null,
            tipperId: 'tipper-1',
            gameKey: 'nrl-01-001',
            sourceEventId: 'event-456',
            sourcePath: '/AllTips/comp2026/tipper-1/nrl-01-001',
            scopeKey: 'comp:comp2026/game:nrl-01-001/tipper:tipper-1',
            commandId: 'event-456',
          );

          when(
            () => mockDb.ref('/AllDAUComps/comp2026'),
          ).thenReturn(mockCompRef);
          when(
            () => mockCompRef.once(),
          ).thenAnswer((_) async => mockCompSnapshot);
          when(() => mockCompSnapshot.value).thenReturn({
            'name': 'Comp 2026',
            'aflFixtureJsonURL': 'https://example.com/afl.json',
            'nrlFixtureJsonURL': 'https://example.com/nrl.json',
            'combinedRounds2': [
              {
                'roundStartDate': '2026-01-01T00:00:00Z',
                'roundEndDate': '2026-01-07T23:59:59Z',
              },
              {
                'roundStartDate': '2026-01-08T00:00:00Z',
                'roundEndDate': '2026-01-14T23:59:59Z',
              },
            ],
          });

          _stubNoPrivateTippers(mockDb, tipperId: 'tipper-1');
          when(
            () => mockDb.ref('/AllTippers/tipper-1'),
          ).thenReturn(mockTipperRef);
          when(
            () => mockTipperRef.once(),
          ).thenAnswer((_) async => mockTipperSnapshot);
          when(() => mockTipperSnapshot.value).thenReturn({
            'authuid': 'auth-1',
            'email': 'alice@example.com',
            'name': 'Alice',
            'tipperRole': 'tipper',
            'isAnonymous': false,
          });

          when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
          when(
            () => mockTeamsRef.once(),
          ).thenAnswer((_) async => mockTeamsSnapshot);
          when(() => mockTeamsSnapshot.value).thenReturn({
            fixtureCaseDiffers ? 'nrl-Broncos' : 'nrl-broncos': {
              'name': 'Broncos',
              'league': 'nrl',
            },
            'nrl-roosters': {'name': 'Roosters', 'league': 'nrl'},
          });

          final homeTeamName = fixtureCaseDiffers ? 'BRONCOS' : 'Broncos';
          final awayTeamName = fixtureCaseDiffers ? 'roosters' : 'Roosters';
          when(
            () => mockDb.ref('/DAUCompsGames/comp2026'),
          ).thenReturn(mockGamesRef);
          when(
            () => mockGamesRef.once(),
          ).thenAnswer((_) async => mockGamesSnapshot);
          when(() => mockGamesSnapshot.value).thenReturn({
            'nrl-01-001': {
              'RoundNumber': 1,
              'MatchNumber': 1,
              'HomeTeam': homeTeamName,
              'AwayTeam': awayTeamName,
              'Location': 'Stadium One',
              'DateUtc': '2026-01-03T10:00:00Z',
              'HomeTeamScore': 30,
              'AwayTeamScore': 10,
            },
            'nrl-02-001': {
              'RoundNumber': 2,
              'MatchNumber': 1,
              'HomeTeam': homeTeamName,
              'AwayTeam': awayTeamName,
              'Location': 'Stadium Two',
              'DateUtc': '2026-01-10T10:00:00Z',
              'HomeTeamScore': 20,
              'AwayTeamScore': 16,
            },
          });

          when(
            () => mockDb.ref('/Stats/comp2026/live_scores_backend_v1'),
          ).thenReturn(mockLiveScoresRef);
          when(
            () => mockLiveScoresRef.once(),
          ).thenAnswer((_) async => mockLiveScoresSnapshot);
          when(() => mockLiveScoresSnapshot.value).thenReturn(null);

          when(
            () => mockDb.ref('/AllTips/comp2026/tipper-1'),
          ).thenReturn(mockTipsRef);
          when(
            () => mockTipsRef.once(),
          ).thenAnswer((_) async => mockTipsSnapshot);
          when(() => mockTipsSnapshot.value).thenReturn({
            if (hasGraceTip)
              'nrl-01-001': {
                'r': 'a',
                't':
                    DateTime.parse(
                      '2026-01-03T10:01:00Z',
                    ).millisecondsSinceEpoch ~/
                    1000,
              },
            'nrl-02-001': {'r': 'd', 't': 1760000000},
          });

          when(
            () => mockDb.ref(
              '/Stats/comp2026/scoring_idempotency_backend_v1/event-456',
            ),
          ).thenReturn(mockIdempotencyRef);
          when(() => mockTransactionResult.committed).thenReturn(true);
          when(() => mockIdempotencyRef.runTransaction(any())).thenAnswer((
            invocation,
          ) async {
            final handler =
                invocation.positionalArguments[0] as TransactionHandler;
            final mutableData = MutableData('event-456', null);
            final result = await handler(mutableData);
            if (result == null) {
              final abortedResult = MockTransactionResult();
              when(() => abortedResult.committed).thenReturn(false);
              return abortedResult;
            }
            capturedStartedIdempotencyRecord = Map<String, dynamic>.from(
              mutableData.value as Map,
            );
            return mockTransactionResult;
          });
          when(() => mockIdempotencyRef.set(any())).thenAnswer((_) async {});

          when(
            () =>
                mockDb.ref('/Stats/comp2026/round_stats_backend_v1/1/tipper-1'),
          ).thenReturn(mockRoundStatsRef);
          when(() => mockRoundStatsRef.set(any())).thenAnswer((_) async {});
          when(
            () =>
                mockDb.ref('/Stats/comp2026/round_stats_backend_v1/2/tipper-1'),
          ).thenReturn(mockOtherRoundStatsRef);
          when(
            () => mockOtherRoundStatsRef.set(any()),
          ).thenAnswer((_) async {});

          when(
            () => mockDb.ref('/Stats/comp2026/scoring_status'),
          ).thenReturn(mockStatusRef);
          when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

          final result = await executeBackendScoringCommand(
            db: mockDb,
            command: command,
            now: DateTime.parse('2026-01-03T12:00:00Z'),
          );

          expect(result.skipped, isFalse);
          expect(result.status, 'completed');
          verify(() => mockIdempotencyRef.runTransaction(any())).called(1);

          final captured = verify(
            () => mockRoundStatsRef.set(captureAny()),
          ).captured.single;
          expect(captured, isA<Map>());
          expect(captured, containsPair('nS', hasGraceTip ? 4 : 0));
          expect(captured, containsPair('nMs', 4));
          expect(captured, containsPair('aTo', 0));
          expect(captured, containsPair('nTo', 0));
          expect(capturedStartedIdempotencyRecord, isNotNull);
          expect(capturedStartedIdempotencyRecord?['status'], 'started');
          expect(
            DateTime.parse(
              (capturedStartedIdempotencyRecord ??
                      fail('No started idempotency record'))['expiresAt']
                  as String,
            ).toUtc(),
            DateTime.parse('2026-01-04T12:00:00Z'),
          );

          verifyNever(() => mockOtherRoundStatsRef.set(any()));
          verify(() => mockIdempotencyRef.set(any())).called(1);
          verify(() => mockStatusRef.set(any())).called(1);
        },
      );
    }

    test(
      'official score commands batch round stats and split paid and free cohorts',
      () async {
        final mockDb = MockDatabase();
        final mockCompRef = MockDatabaseReference();
        final mockCompSnapshot = MockDataSnapshot();
        final mockTeamsRef = MockDatabaseReference();
        final mockTeamsSnapshot = MockDataSnapshot();
        final mockGamesRef = MockDatabaseReference();
        final mockGamesSnapshot = MockDataSnapshot();
        final mockLiveScoresRef = MockDatabaseReference();
        final mockLiveScoresSnapshot = MockDataSnapshot();
        final mockAllTippersRef = MockDatabaseReference();
        final mockAllTippersSnapshot = MockDataSnapshot();
        final mockAllTipsRef = MockDatabaseReference();
        final mockAllTipsSnapshot = MockDataSnapshot();
        final mockPaidTipperTipsRef = MockDatabaseReference();
        final mockFreeTipperTipsRef = MockDatabaseReference();
        final mockIdempotencyRef = MockDatabaseReference();
        final mockRoundStatsRootRef = MockDatabaseReference();
        final mockPaidRoundStatsRef = MockDatabaseReference();
        final mockFreeRoundStatsRef = MockDatabaseReference();
        final mockGameStatsRootRef = MockDatabaseReference();
        final mockStatusRef = MockDatabaseReference();
        final mockTransactionResult = MockTransactionResult();
        Map<String, dynamic>? capturedStartedIdempotencyRecord;

        final command = BackendScoringCommand(
          commandType: BackendScoringCommandType.officialScoreWritten,
          compKey: 'comp2026',
          roundNumber: null,
          tipperId: null,
          gameKey: 'nrl-01-001',
          sourceEventId: 'event-789',
          sourcePath: '/DAUCompsGames/comp2026/nrl-01-001',
          scopeKey: 'comp:comp2026/game:nrl-01-001',
          commandId: 'event-789',
        );

        when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
        when(
          () => mockCompRef.once(),
        ).thenAnswer((_) async => mockCompSnapshot);
        when(() => mockCompSnapshot.value).thenReturn({
          'name': 'Comp 2026',
          'aflFixtureJsonURL': 'https://example.com/afl.json',
          'nrlFixtureJsonURL': 'https://example.com/nrl.json',
          'combinedRounds2': [
            {
              'roundStartDate': '2026-01-01T00:00:00Z',
              'roundEndDate': '2026-01-07T23:59:59Z',
            },
          ],
        });

        when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
        when(
          () => mockTeamsRef.once(),
        ).thenAnswer((_) async => mockTeamsSnapshot);
        when(() => mockTeamsSnapshot.value).thenReturn({
          'nrl-broncos': {'name': 'Broncos', 'league': 'nrl'},
          'nrl-roosters': {'name': 'Roosters', 'league': 'nrl'},
        });

        when(
          () => mockDb.ref('/DAUCompsGames/comp2026'),
        ).thenReturn(mockGamesRef);
        when(
          () => mockGamesRef.once(),
        ).thenAnswer((_) async => mockGamesSnapshot);
        when(() => mockGamesSnapshot.value).thenReturn({
          'nrl-01-001': {
            'RoundNumber': 1,
            'MatchNumber': 1,
            'HomeTeam': 'Broncos',
            'AwayTeam': 'Roosters',
            'Location': 'Stadium One',
            'DateUtc': '2026-01-03T10:00:00Z',
            'HomeTeamScore': 10,
            'AwayTeamScore': 30,
          },
          'nrl-01-002': {
            'RoundNumber': 1,
            'MatchNumber': 2,
            'HomeTeam': 'Broncos',
            'AwayTeam': 'Roosters',
            'Location': 'Stadium Future',
            'DateUtc': '2026-01-03T11:00:00Z',
          },
        });

        when(
          () => mockDb.ref('/Stats/comp2026/live_scores_backend_v1'),
        ).thenReturn(mockLiveScoresRef);
        when(
          () => mockLiveScoresRef.once(),
        ).thenAnswer((_) async => mockLiveScoresSnapshot);
        when(() => mockLiveScoresSnapshot.value).thenReturn(null);

        _stubNoPrivateTippers(mockDb);
        when(() => mockDb.ref('/AllTippers')).thenReturn(mockAllTippersRef);
        when(
          () => mockAllTippersRef.once(),
        ).thenAnswer((_) async => mockAllTippersSnapshot);
        when(() => mockAllTippersSnapshot.value).thenReturn({
          'paid-tipper': {
            'authuid': 'auth-paid',
            'email': 'paid@example.com',
            'name': 'Paid',
            'tipperRole': 'tipper',
            'compsParticipatedIn': {1: 'comp2026'},
            'isAnonymous': false,
          },
          'free-tipper': {
            'authuid': 'auth-free',
            'email': 'free@example.com',
            'name': 'Free',
            'tipperRole': 'tipper',
            'isAnonymous': false,
          },
          'inactive-tipper': {
            'authuid': 'auth-inactive',
            'email': 'inactive@example.com',
            'name': 'Inactive',
            'tipperRole': 'tipper',
            'isAnonymous': false,
          },
        });

        when(() => mockDb.ref('/AllTips/comp2026')).thenReturn(mockAllTipsRef);
        when(
          () => mockAllTipsRef.once(),
        ).thenAnswer((_) async => mockAllTipsSnapshot);
        when(() => mockAllTipsSnapshot.value).thenReturn({
          'paid-tipper': {
            // No submitted tip for this started game; backend should synthesize
            // the legacy default away tip because this tipper has submitted at
            // least one tip elsewhere in the comp.
            'nrl-02-001': {'r': 'a', 't': 1760000000},
            'nrl-01-002': {'r': 'a', 't': 1760000002},
          },
          'free-tipper': {
            'nrl-01-001': {'r': 'b', 't': 1760000001},
          },
        });
        when(
          () => mockDb.ref('/AllTips/comp2026/paid-tipper'),
        ).thenReturn(mockPaidTipperTipsRef);
        when(
          () => mockPaidTipperTipsRef.once(),
        ).thenAnswer((_) async => mockAllTipsSnapshot);
        when(
          () => mockDb.ref('/AllTips/comp2026/free-tipper'),
        ).thenReturn(mockFreeTipperTipsRef);
        when(
          () => mockFreeTipperTipsRef.once(),
        ).thenAnswer((_) async => mockAllTipsSnapshot);

        when(
          () => mockDb.ref(
            '/Stats/comp2026/scoring_idempotency_backend_v1/event-789',
          ),
        ).thenReturn(mockIdempotencyRef);
        when(() => mockTransactionResult.committed).thenReturn(true);
        when(() => mockIdempotencyRef.runTransaction(any())).thenAnswer((
          invocation,
        ) async {
          final handler =
              invocation.positionalArguments[0] as TransactionHandler;
          final mutableData = MutableData('event-789', null);
          final result = await handler(mutableData);
          if (result == null) {
            final abortedResult = MockTransactionResult();
            when(() => abortedResult.committed).thenReturn(false);
            return abortedResult;
          }
          capturedStartedIdempotencyRecord = Map<String, dynamic>.from(
            mutableData.value as Map,
          );
          return mockTransactionResult;
        });
        when(() => mockIdempotencyRef.set(any())).thenAnswer((_) async {});

        when(
          () => mockDb.ref('/Stats/comp2026/round_stats_backend_v1/1'),
        ).thenReturn(mockRoundStatsRootRef);
        when(
          () => mockRoundStatsRootRef.update(any()),
        ).thenAnswer((_) async {});
        when(
          () => mockDb.ref(
            '/Stats/comp2026/round_stats_backend_v1/1/paid-tipper',
          ),
        ).thenReturn(mockPaidRoundStatsRef);
        when(() => mockPaidRoundStatsRef.set(any())).thenAnswer((_) async {});
        when(
          () => mockDb.ref(
            '/Stats/comp2026/round_stats_backend_v1/1/free-tipper',
          ),
        ).thenReturn(mockFreeRoundStatsRef);
        when(() => mockFreeRoundStatsRef.set(any())).thenAnswer((_) async {});

        when(
          () => mockDb.ref('/Stats/comp2026/game_stats_backend_v1'),
        ).thenReturn(mockGameStatsRootRef);
        when(() => mockGameStatsRootRef.update(any())).thenAnswer((_) async {});

        when(
          () => mockDb.ref('/Stats/comp2026/scoring_status'),
        ).thenReturn(mockStatusRef);
        when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

        final result = await executeBackendScoringCommand(
          db: mockDb,
          command: command,
          now: DateTime.parse('2026-01-03T12:00:00Z'),
        );

        expect(result.skipped, isFalse);
        expect(result.status, 'completed');
        verify(() => mockDb.ref('/AllTips/comp2026')).called(1);
        verifyNever(() => mockDb.ref('/AllTips/comp2026/paid-tipper'));
        verifyNever(() => mockDb.ref('/AllTips/comp2026/free-tipper'));

        final roundUpdates =
            verify(
                  () => mockRoundStatsRootRef.update(captureAny()),
                ).captured.single
                as Map<String, dynamic>;
        expect(roundUpdates, containsPair('paid-tipper', isA<Map>()));
        expect(roundUpdates, containsPair('free-tipper', isA<Map>()));
        expect(roundUpdates, isNot(contains('inactive-tipper')));
        verifyNever(() => mockPaidRoundStatsRef.set(any()));
        verifyNever(() => mockFreeRoundStatsRef.set(any()));

        final gameUpdates =
            verify(
                  () => mockGameStatsRootRef.update(captureAny()),
                ).captured.single
                as Map<String, dynamic>;
        final paidGameStats = Map<String, dynamic>.from(
          gameUpdates['paid/nrl-01-001'] as Map,
        );
        final freeGameStats = Map<String, dynamic>.from(
          gameUpdates['free/nrl-01-001'] as Map,
        );
        final paidUnscoredGameStats = Map<String, dynamic>.from(
          gameUpdates['paid/nrl-01-002'] as Map,
        );
        expect(paidGameStats['avgScoreTipCount'], 1);
        expect(paidGameStats['pctTipD'], 1.0);
        expect(paidGameStats['pctTipB'], 0.0);
        expect(paidUnscoredGameStats['avgScore'], 0.0);
        expect(paidUnscoredGameStats['avgScoreTipCount'], 1);
        expect(paidUnscoredGameStats['pctTipA'], 1.0);
        expect(paidUnscoredGameStats['pctTipB'], 0.0);
        expect(gameUpdates, isNot(contains('free/nrl-01-002')));
        expect(roundUpdates['paid-tipper'], isA<Map>());
        expect(
          Map<String, dynamic>.from(roundUpdates['paid-tipper'] as Map)['nS'],
          2,
        );
        expect(freeGameStats['avgScoreTipCount'], 2);
        expect(freeGameStats['pctTipB'], 0.5);
        expect(freeGameStats['pctTipD'], 0.5);
        expect(roundUpdates['free-tipper'], isA<Map>());
        expect(
          Map<String, dynamic>.from(roundUpdates['free-tipper'] as Map)['nS'],
          0,
        );
        expect(capturedStartedIdempotencyRecord, isNotNull);
        expect(capturedStartedIdempotencyRecord?['status'], 'started');
        verify(() => mockIdempotencyRef.set(any())).called(1);
        verify(() => mockStatusRef.set(any())).called(1);
      },
    );

    test(
      'live score commands rebuild the affected round from live score state',
      () async {
        final mockDb = MockDatabase();
        final mockCompRef = MockDatabaseReference();
        final mockCompSnapshot = MockDataSnapshot();
        final mockTeamsRef = MockDatabaseReference();
        final mockTeamsSnapshot = MockDataSnapshot();
        final mockGamesRef = MockDatabaseReference();
        final mockGamesSnapshot = MockDataSnapshot();
        final mockLiveScoresRef = MockDatabaseReference();
        final mockLiveScoresSnapshot = MockDataSnapshot();
        final mockAllTippersRef = MockDatabaseReference();
        final mockAllTippersSnapshot = MockDataSnapshot();
        final mockAllTipsRef = MockDatabaseReference();
        final mockAllTipsSnapshot = MockDataSnapshot();
        final mockIdempotencyRef = MockDatabaseReference();
        final mockRoundStatsRootRef = MockDatabaseReference();
        final mockGameStatsRootRef = MockDatabaseReference();
        final mockStatusRef = MockDatabaseReference();
        final mockTransactionResult = MockTransactionResult();

        final command = BackendScoringCommand(
          commandType: BackendScoringCommandType.liveScoreWritten,
          compKey: 'comp2026',
          roundNumber: null,
          tipperId: null,
          gameKey: 'nrl-01-001',
          sourceEventId: 'event-live-1',
          sourcePath:
              '/Stats/comp2026/live_scores_backend_v1/nrl-01-001/current',
          scopeKey: 'comp:comp2026/game:nrl-01-001',
          commandId: 'event-live-1',
        );

        when(
          () => mockDb.ref(
            '/Stats/comp2026/scoring_idempotency_backend_v1/event-live-1',
          ),
        ).thenReturn(mockIdempotencyRef);
        when(() => mockTransactionResult.committed).thenReturn(true);
        when(() => mockIdempotencyRef.runTransaction(any())).thenAnswer((
          invocation,
        ) async {
          final handler =
              invocation.positionalArguments[0] as TransactionHandler;
          final mutableData = MutableData('event-live-1', null);
          final result = await handler(mutableData);
          if (result == null) {
            final abortedResult = MockTransactionResult();
            when(() => abortedResult.committed).thenReturn(false);
            return abortedResult;
          }
          return mockTransactionResult;
        });
        when(() => mockIdempotencyRef.set(any())).thenAnswer((_) async {});

        when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
        when(
          () => mockCompRef.once(),
        ).thenAnswer((_) async => mockCompSnapshot);
        when(() => mockCompSnapshot.value).thenReturn({
          'name': 'Comp 2026',
          'aflFixtureJsonURL': 'https://example.com/afl.json',
          'nrlFixtureJsonURL': 'https://example.com/nrl.json',
          'combinedRounds2': [
            {
              'roundStartDate': '2026-01-01T00:00:00Z',
              'roundEndDate': '2026-01-07T23:59:59Z',
            },
          ],
        });

        when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
        when(
          () => mockTeamsRef.once(),
        ).thenAnswer((_) async => mockTeamsSnapshot);
        when(() => mockTeamsSnapshot.value).thenReturn({
          'nrl-broncos': {'name': 'Broncos', 'league': 'nrl'},
          'nrl-roosters': {'name': 'Roosters', 'league': 'nrl'},
        });

        when(
          () => mockDb.ref('/Stats/comp2026/live_scores_backend_v1'),
        ).thenReturn(mockLiveScoresRef);
        when(
          () => mockLiveScoresRef.once(),
        ).thenAnswer((_) async => mockLiveScoresSnapshot);
        final liveScoreGameValue = {
          'current': {
            'crowdSourcedScores': {
              '0': {
                'submittedTimeUTC': '2026-01-03T10:05:00Z',
                'scoreTeam': 'home',
                'tipperID': 'score-tipper',
                'interimScore': '10',
                'gameComplete': false,
              },
              '1': {
                'submittedTimeUTC': '2026-01-03T10:06:00Z',
                'scoreTeam': 'away',
                'tipperID': 'score-tipper',
                'interimScore': 30.0,
                'gameComplete': false,
              },
              'malformed': {'scoreTeam': 'away'},
            },
          },
          'history': {
            '1760000000000000-home': {
              'submittedTimeUTC': '2026-01-03T10:05:00Z',
              'scoreTeam': 'home',
              'tipperID': 'score-tipper',
              'interimScore': 10,
              'gameComplete': false,
            },
          },
        };
        when(
          () => mockLiveScoresSnapshot.value,
        ).thenReturn({'nrl-01-001': liveScoreGameValue});
        when(
          () => mockDb.ref('/DAUCompsGames/comp2026'),
        ).thenReturn(mockGamesRef);
        when(
          () => mockGamesRef.once(),
        ).thenAnswer((_) async => mockGamesSnapshot);
        when(() => mockGamesSnapshot.value).thenReturn({
          'nrl-01-001': {
            'RoundNumber': 1,
            'MatchNumber': 1,
            'HomeTeam': 'Broncos',
            'AwayTeam': 'Roosters',
            'Location': 'Stadium One',
            'DateUtc': '2026-01-03T10:00:00Z',
          },
        });

        _stubNoPrivateTippers(mockDb);
        when(() => mockDb.ref('/AllTippers')).thenReturn(mockAllTippersRef);
        when(
          () => mockAllTippersRef.once(),
        ).thenAnswer((_) async => mockAllTippersSnapshot);
        when(() => mockAllTippersSnapshot.value).thenReturn({
          'paid-tipper': {
            'authuid': 'auth-paid',
            'email': 'paid@example.com',
            'name': 'Paid',
            'tipperRole': 'tipper',
            'compsParticipatedIn': ['comp2026'],
            'isAnonymous': false,
          },
          'free-tipper': {
            'authuid': 'auth-free',
            'email': 'free@example.com',
            'name': 'Free',
            'tipperRole': 'tipper',
            'isAnonymous': false,
          },
        });

        when(() => mockDb.ref('/AllTips/comp2026')).thenReturn(mockAllTipsRef);
        when(
          () => mockAllTipsRef.once(),
        ).thenAnswer((_) async => mockAllTipsSnapshot);
        when(() => mockAllTipsSnapshot.value).thenReturn({
          'paid-tipper': {
            'nrl-01-001': {'r': 'd', 't': 1760000001},
          },
        });

        when(
          () => mockDb.ref('/Stats/comp2026/round_stats_backend_v1/1'),
        ).thenReturn(mockRoundStatsRootRef);
        when(
          () => mockRoundStatsRootRef.update(any()),
        ).thenAnswer((_) async {});
        when(
          () => mockDb.ref('/Stats/comp2026/game_stats_backend_v1'),
        ).thenReturn(mockGameStatsRootRef);
        when(() => mockGameStatsRootRef.update(any())).thenAnswer((_) async {});
        when(
          () => mockDb.ref('/Stats/comp2026/scoring_status'),
        ).thenReturn(mockStatusRef);
        when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

        final result = await executeBackendScoringCommand(
          db: mockDb,
          command: command,
          now: DateTime.parse('2026-01-03T12:00:00Z'),
        );

        expect(result.skipped, isFalse);
        expect(result.status, 'completed');

        final roundUpdates =
            verify(
                  () => mockRoundStatsRootRef.update(captureAny()),
                ).captured.single
                as Map<String, dynamic>;
        expect(roundUpdates, containsPair('paid-tipper', isA<Map>()));
        expect(roundUpdates, isNot(contains('free-tipper')));
        expect(
          Map<String, dynamic>.from(roundUpdates['paid-tipper'] as Map)['nS'],
          2,
        );

        final gameUpdates =
            verify(
                  () => mockGameStatsRootRef.update(captureAny()),
                ).captured.single
                as Map<String, dynamic>;
        final paidGameStats = Map<String, dynamic>.from(
          gameUpdates['paid/nrl-01-001'] as Map,
        );
        final freeGameStats = Map<String, dynamic>.from(
          gameUpdates['free/nrl-01-001'] as Map,
        );
        expect(paidGameStats['avgScoreTipCount'], 1);
        expect(paidGameStats['pctTipD'], 1.0);
        expect(freeGameStats['avgScoreTipCount'], 1);
        expect(freeGameStats['pctTipD'], 1.0);
        verify(() => mockIdempotencyRef.set(any())).called(1);
        verify(() => mockStatusRef.set(any())).called(1);
      },
    );

    test(
      'admin rescore rebuilds the requested backend round for all tippers',
      () async {
        final mockDb = MockDatabase();
        final mockCompRef = MockDatabaseReference();
        final mockCompSnapshot = MockDataSnapshot();
        final mockTeamsRef = MockDatabaseReference();
        final mockTeamsSnapshot = MockDataSnapshot();
        final mockGamesRef = MockDatabaseReference();
        final mockGamesSnapshot = MockDataSnapshot();
        final mockLiveScoresRef = MockDatabaseReference();
        final mockLiveScoresSnapshot = MockDataSnapshot();
        final mockAllTippersRef = MockDatabaseReference();
        final mockAllTippersSnapshot = MockDataSnapshot();
        final mockAllTipsRef = MockDatabaseReference();
        final mockAllTipsSnapshot = MockDataSnapshot();
        final mockIdempotencyRef = MockDatabaseReference();
        final mockRoundStatsRootRef = MockDatabaseReference();
        final mockGameStatsRootRef = MockDatabaseReference();
        final mockStatusRef = MockDatabaseReference();
        final mockTransactionResult = MockTransactionResult();

        final command = BackendScoringCommand(
          commandType: BackendScoringCommandType.adminRescore,
          compKey: 'comp2026',
          roundNumber: 1,
          tipperId: null,
          gameKey: null,
          sourceEventId: 'admin-rescore-1',
          sourcePath: '/admin/backendScoring/adminRescore',
          scopeKey: 'comp:comp2026/round:1/all_tippers',
          commandId: 'admin-rescore-1',
        );

        when(
          () => mockDb.ref(
            '/Stats/comp2026/scoring_idempotency_backend_v1/admin-rescore-1',
          ),
        ).thenReturn(mockIdempotencyRef);
        when(() => mockTransactionResult.committed).thenReturn(true);
        when(() => mockIdempotencyRef.runTransaction(any())).thenAnswer((
          invocation,
        ) async {
          final handler =
              invocation.positionalArguments[0] as TransactionHandler;
          final mutableData = MutableData('admin-rescore-1', null);
          final result = await handler(mutableData);
          if (result == null) {
            final abortedResult = MockTransactionResult();
            when(() => abortedResult.committed).thenReturn(false);
            return abortedResult;
          }
          return mockTransactionResult;
        });
        when(() => mockIdempotencyRef.set(any())).thenAnswer((_) async {});

        when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
        when(
          () => mockCompRef.once(),
        ).thenAnswer((_) async => mockCompSnapshot);
        when(() => mockCompSnapshot.value).thenReturn({
          'name': 'Comp 2026',
          'aflFixtureJsonURL': 'https://example.com/afl.json',
          'nrlFixtureJsonURL': 'https://example.com/nrl.json',
          'aflRegularCompEndDateUTC': '2026-01-02T23:59:59Z',
          'combinedRounds2': [
            {
              'roundStartDate': '2026-01-01T00:00:00Z',
              'roundEndDate': '2026-01-07T23:59:59Z',
            },
            {
              'roundStartDate': '2026-01-08T00:00:00Z',
              'roundEndDate': '2026-01-14T23:59:59Z',
            },
            {
              'roundStartDate': '2026-01-15T00:00:00Z',
              'roundEndDate': '2026-01-21T23:59:59Z',
            },
          ],
        });

        when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
        when(
          () => mockTeamsRef.once(),
        ).thenAnswer((_) async => mockTeamsSnapshot);
        when(() => mockTeamsSnapshot.value).thenReturn({
          'afl-Cats': {'name': 'Cats', 'league': 'afl'},
          'afl-Demons': {'name': 'Demons', 'league': 'afl'},
          'nrl-broncos': {'name': 'Broncos', 'league': 'nrl'},
          'nrl-roosters': {'name': 'Roosters', 'league': 'nrl'},
        });

        when(
          () => mockDb.ref('/Stats/comp2026/live_scores_backend_v1'),
        ).thenReturn(mockLiveScoresRef);
        when(
          () => mockLiveScoresRef.once(),
        ).thenAnswer((_) async => mockLiveScoresSnapshot);
        when(() => mockLiveScoresSnapshot.value).thenReturn(null);

        when(
          () => mockDb.ref('/DAUCompsGames/comp2026'),
        ).thenReturn(mockGamesRef);
        when(
          () => mockGamesRef.once(),
        ).thenAnswer((_) async => mockGamesSnapshot);
        when(() => mockGamesSnapshot.value).thenReturn({
          'nrl-01-001': {
            'RoundNumber': 1,
            'MatchNumber': 1,
            'HomeTeam': 'Broncos',
            'AwayTeam': 'Roosters',
            'Location': 'Stadium One',
            'DateUtc': '2026-01-03T10:00:00Z',
            'HomeTeamScore': 10,
            'AwayTeamScore': 30,
          },
          'nrl-02-001': {
            'RoundNumber': 2,
            'MatchNumber': 1,
            'HomeTeam': 'Broncos',
            'AwayTeam': 'Roosters',
            'Location': 'Stadium Two',
            'DateUtc': '2026-01-10T10:00:00Z',
            'HomeTeamScore': 30,
            'AwayTeamScore': 10,
          },
          'afl-01-001': {
            'RoundNumber': 1,
            'MatchNumber': 1,
            'HomeTeam': 'Cats',
            'AwayTeam': 'Demons',
            'Location': 'AFL Stadium',
            'DateUtc': '2026-01-03T10:30:00Z',
            'HomeTeamScore': 80,
            'AwayTeamScore': 70,
          },
        });

        _stubNoPrivateTippers(mockDb);
        when(() => mockDb.ref('/AllTippers')).thenReturn(mockAllTippersRef);
        when(
          () => mockAllTippersRef.once(),
        ).thenAnswer((_) async => mockAllTippersSnapshot);
        when(() => mockAllTippersSnapshot.value).thenReturn({
          'paid-tipper': {
            'authuid': 'auth-paid',
            'email': 'paid@example.com',
            'name': 'Paid',
            'tipperRole': 'tipper',
            'compsParticipatedIn': ['comp2026'],
            'isAnonymous': false,
          },
          'free-tipper': {
            'authuid': 'auth-free',
            'email': 'free@example.com',
            'name': 'Free',
            'tipperRole': 'tipper',
            'isAnonymous': false,
          },
        });

        when(() => mockDb.ref('/AllTips/comp2026')).thenReturn(mockAllTipsRef);
        when(
          () => mockAllTipsRef.once(),
        ).thenAnswer((_) async => mockAllTipsSnapshot);
        when(() => mockAllTipsSnapshot.value).thenReturn({
          'paid-tipper': {
            'nrl-02-001': {'r': 'a', 't': 1760000002},
            'afl-01-001': {'r': 'b', 't': 1760000003},
          },
          'free-tipper': {
            'nrl-01-001': {'r': 'b', 't': 1760000001},
            'nrl-02-001': {'r': 'a', 't': 1760000002},
            'afl-01-001': {'r': 'b', 't': 1760000003},
          },
        });

        when(
          () => mockDb.ref('/Stats/comp2026/round_stats_backend_v1/1'),
        ).thenReturn(mockRoundStatsRootRef);
        when(() => mockRoundStatsRootRef.set(any())).thenAnswer((_) async {});
        when(
          () => mockDb.ref('/Stats/comp2026/game_stats_backend_v1'),
        ).thenReturn(mockGameStatsRootRef);
        when(() => mockGameStatsRootRef.update(any())).thenAnswer((_) async {});
        when(
          () => mockDb.ref('/Stats/comp2026/scoring_status'),
        ).thenReturn(mockStatusRef);
        when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

        final result = await executeBackendScoringCommand(
          db: mockDb,
          command: command,
          now: DateTime.parse('2026-01-03T09:00:00Z'),
        );

        expect(result.skipped, isFalse);
        expect(result.status, 'completed');
        expect(result.message, contains('Admin rescore completed for round 1'));

        final roundUpdates =
            verify(
                  () => mockRoundStatsRootRef.set(captureAny()),
                ).captured.single
                as Map<String, dynamic>;
        expect(roundUpdates.keys, containsAll(['paid-tipper', 'free-tipper']));
        expect(
          Map<String, dynamic>.from(roundUpdates['paid-tipper'] as Map)['nS'],
          0,
        );
        expect(
          Map<String, dynamic>.from(roundUpdates['paid-tipper'] as Map)['nTo'],
          1,
        );
        expect(
          Map<String, dynamic>.from(roundUpdates['paid-tipper'] as Map)['aS'],
          0,
        );
        expect(
          Map<String, dynamic>.from(roundUpdates['free-tipper'] as Map)['nS'],
          0,
        );

        final gameUpdates =
            verify(
                  () => mockGameStatsRootRef.update(captureAny()),
                ).captured.single
                as Map<String, dynamic>;
        expect(
          gameUpdates.keys,
          containsAll(['paid/nrl-01-001', 'free/nrl-01-001']),
        );
        expect(gameUpdates, isNot(contains('paid/afl-01-001')));
        expect(gameUpdates, isNot(contains('free/afl-01-001')));
        final paidGameStats = Map<String, dynamic>.from(
          gameUpdates['paid/nrl-01-001'] as Map,
        );
        expect(paidGameStats['pctTipD'], 1.0);
        expect(paidGameStats['avgScore'], 2.0);
        expect(paidGameStats['avgScoreTipCount'], 1);
        verify(() => mockDb.ref('/AllTips/comp2026')).called(1);
        verify(() => mockIdempotencyRef.set(any())).called(1);
        verify(() => mockStatusRef.set(any())).called(1);
      },
    );

    test('admin rescore without round rebuilds all backend rounds', () async {
      final mockDb = MockDatabase();
      final mockCompRef = MockDatabaseReference();
      final mockCompSnapshot = MockDataSnapshot();
      final mockTeamsRef = MockDatabaseReference();
      final mockTeamsSnapshot = MockDataSnapshot();
      final mockGamesRef = MockDatabaseReference();
      final mockGamesSnapshot = MockDataSnapshot();
      final mockLiveScoresRef = MockDatabaseReference();
      final mockLiveScoresSnapshot = MockDataSnapshot();
      final mockAllTippersRef = MockDatabaseReference();
      final mockAllTippersSnapshot = MockDataSnapshot();
      final mockAllTipsRef = MockDatabaseReference();
      final mockAllTipsSnapshot = MockDataSnapshot();
      final mockIdempotencyRef = MockDatabaseReference();
      final mockRoundOneStatsRootRef = MockDatabaseReference();
      final mockRoundTwoStatsRootRef = MockDatabaseReference();
      final mockRoundThreeStatsRootRef = MockDatabaseReference();
      final mockGameStatsRootRef = MockDatabaseReference();
      final mockStatusRef = MockDatabaseReference();
      final mockTransactionResult = MockTransactionResult();

      final command = BackendScoringCommand(
        commandType: BackendScoringCommandType.adminRescore,
        compKey: 'comp2026',
        roundNumber: null,
        tipperId: null,
        gameKey: null,
        sourceEventId: 'admin-rescore-all',
        sourcePath: '/admin/backendScoring/adminRescore',
        scopeKey: 'comp:comp2026/all_rounds/all_tippers',
        commandId: 'admin-rescore-all',
      );

      when(
        () => mockDb.ref(
          '/Stats/comp2026/scoring_idempotency_backend_v1/admin-rescore-all',
        ),
      ).thenReturn(mockIdempotencyRef);
      when(() => mockTransactionResult.committed).thenReturn(true);
      when(() => mockIdempotencyRef.runTransaction(any())).thenAnswer((
        invocation,
      ) async {
        final handler = invocation.positionalArguments[0] as TransactionHandler;
        final mutableData = MutableData('admin-rescore-all', null);
        final result = await handler(mutableData);
        if (result == null) {
          final abortedResult = MockTransactionResult();
          when(() => abortedResult.committed).thenReturn(false);
          return abortedResult;
        }
        return mockTransactionResult;
      });
      when(() => mockIdempotencyRef.set(any())).thenAnswer((_) async {});

      when(() => mockDb.ref('/AllDAUComps/comp2026')).thenReturn(mockCompRef);
      when(() => mockCompRef.once()).thenAnswer((_) async => mockCompSnapshot);
      when(() => mockCompSnapshot.value).thenReturn({
        'name': 'Comp 2026',
        'aflFixtureJsonURL': 'https://example.com/afl.json',
        'nrlFixtureJsonURL': 'https://example.com/nrl.json',
        'combinedRounds2': [
          {
            'roundStartDate': '2026-01-01T00:00:00Z',
            'roundEndDate': '2026-01-07T23:59:59Z',
          },
          {
            'roundStartDate': '2026-01-08T00:00:00Z',
            'roundEndDate': '2026-01-14T23:59:59Z',
          },
          {
            'roundStartDate': '2026-01-15T00:00:00Z',
            'roundEndDate': '2026-01-21T23:59:59Z',
          },
        ],
      });

      when(() => mockDb.ref('/Teams')).thenReturn(mockTeamsRef);
      when(
        () => mockTeamsRef.once(),
      ).thenAnswer((_) async => mockTeamsSnapshot);
      when(() => mockTeamsSnapshot.value).thenReturn({
        'nrl-broncos': {'name': 'Broncos', 'league': 'nrl'},
        'nrl-roosters': {'name': 'Roosters', 'league': 'nrl'},
      });

      when(
        () => mockDb.ref('/Stats/comp2026/live_scores_backend_v1'),
      ).thenReturn(mockLiveScoresRef);
      when(
        () => mockLiveScoresRef.once(),
      ).thenAnswer((_) async => mockLiveScoresSnapshot);
      when(() => mockLiveScoresSnapshot.value).thenReturn(null);

      when(
        () => mockDb.ref('/DAUCompsGames/comp2026'),
      ).thenReturn(mockGamesRef);
      when(
        () => mockGamesRef.once(),
      ).thenAnswer((_) async => mockGamesSnapshot);
      when(() => mockGamesSnapshot.value).thenReturn({
        'nrl-01-001': {
          'RoundNumber': 1,
          'MatchNumber': 1,
          'HomeTeam': 'Broncos',
          'AwayTeam': 'Roosters',
          'Location': 'Stadium One',
          'DateUtc': '2026-01-03T10:00:00Z',
          'HomeTeamScore': 10,
          'AwayTeamScore': 30,
        },
        'nrl-02-001': {
          'RoundNumber': 2,
          'MatchNumber': 1,
          'HomeTeam': 'Broncos',
          'AwayTeam': 'Roosters',
          'Location': 'Stadium Two',
          'DateUtc': '2026-01-10T10:00:00Z',
          'HomeTeamScore': 30,
          'AwayTeamScore': 10,
        },
      });

      _stubNoPrivateTippers(mockDb);
      when(() => mockDb.ref('/AllTippers')).thenReturn(mockAllTippersRef);
      when(
        () => mockAllTippersRef.once(),
      ).thenAnswer((_) async => mockAllTippersSnapshot);
      when(() => mockAllTippersSnapshot.value).thenReturn({
        'tipper-1': {
          'authuid': 'auth-1',
          'email': 'tipper@example.com',
          'name': 'Tipper',
          'tipperRole': 'tipper',
          'compsParticipatedIn': ['comp2026'],
          'isAnonymous': false,
        },
      });

      when(() => mockDb.ref('/AllTips/comp2026')).thenReturn(mockAllTipsRef);
      when(
        () => mockAllTipsRef.once(),
      ).thenAnswer((_) async => mockAllTipsSnapshot);
      when(() => mockAllTipsSnapshot.value).thenReturn({
        'tipper-1': {
          'nrl-01-001': {'r': 'd', 't': 1760000001},
          'nrl-02-001': {'r': 'a', 't': 1760000002},
        },
      });

      when(
        () => mockDb.ref('/Stats/comp2026/round_stats_backend_v1/1'),
      ).thenReturn(mockRoundOneStatsRootRef);
      when(() => mockRoundOneStatsRootRef.set(any())).thenAnswer((_) async {});
      when(
        () => mockDb.ref('/Stats/comp2026/round_stats_backend_v1/2'),
      ).thenReturn(mockRoundTwoStatsRootRef);
      when(() => mockRoundTwoStatsRootRef.set(any())).thenAnswer((_) async {});
      when(
        () => mockDb.ref('/Stats/comp2026/round_stats_backend_v1/3'),
      ).thenReturn(mockRoundThreeStatsRootRef);
      when(
        () => mockRoundThreeStatsRootRef.set(any()),
      ).thenAnswer((_) async {});
      when(
        () => mockDb.ref('/Stats/comp2026/game_stats_backend_v1'),
      ).thenReturn(mockGameStatsRootRef);
      when(() => mockGameStatsRootRef.set(any())).thenAnswer((_) async {});
      when(
        () => mockDb.ref('/Stats/comp2026/scoring_status'),
      ).thenReturn(mockStatusRef);
      when(() => mockStatusRef.set(any())).thenAnswer((_) async {});

      final result = await executeBackendScoringCommand(
        db: mockDb,
        command: command,
        now: DateTime.parse('2026-01-10T12:00:00Z'),
      );

      expect(result.skipped, isFalse);
      expect(result.status, 'completed');
      expect(result.message, contains('Admin rescore completed for 2 rounds'));
      expect(result.message, contains('skipped 1 empty rounds'));

      final roundOneUpdates =
          verify(
                () => mockRoundOneStatsRootRef.set(captureAny()),
              ).captured.single
              as Map<String, dynamic>;
      final roundTwoUpdates =
          verify(
                () => mockRoundTwoStatsRootRef.set(captureAny()),
              ).captured.single
              as Map<String, dynamic>;
      expect(roundOneUpdates, containsPair('tipper-1', isA<Map>()));
      expect(roundTwoUpdates, containsPair('tipper-1', isA<Map>()));
      expect(
        Map<String, dynamic>.from(roundOneUpdates['tipper-1'] as Map)['nS'],
        2,
      );
      expect(
        Map<String, dynamic>.from(roundTwoUpdates['tipper-1'] as Map)['nS'],
        4,
      );
      verify(() => mockDb.ref('/AllTips/comp2026')).called(1);
      verify(() => mockDb.ref('/AllTippers')).called(1);
      final roundThreeReplacement = verify(
        () => mockRoundThreeStatsRootRef.set(captureAny()),
      ).captured.single;
      expect(roundThreeReplacement, isNull);
      final gameStatsReplacement =
          verify(() => mockGameStatsRootRef.set(captureAny())).captured.single
              as Map<String, dynamic>;
      expect(gameStatsReplacement.keys, containsAll(['paid', 'free']));
      expect(
        Map<String, dynamic>.from(gameStatsReplacement['paid'] as Map).keys,
        containsAll(['nrl-01-001', 'nrl-02-001']),
      );
      expect(
        Map<String, dynamic>.from(gameStatsReplacement['free'] as Map).keys,
        containsAll(['nrl-01-001', 'nrl-02-001']),
      );
      verifyNever(() => mockGameStatsRootRef.update(any()));
      final status =
          verify(() => mockStatusRef.set(captureAny())).captured.single
              as Map<String, dynamic>;
      expect(status, containsPair('roundsRebuilt', [1, 2]));
      expect(status, containsPair('roundsSkipped', [3]));
      verify(() => mockIdempotencyRef.set(any())).called(1);
    });
  });

  group('game stats are published only once tipping has closed', () {
    final kickoff = DateTime.utc(2026, 8, 4, 10);

    /// The updates published for a game that kicked off at [kickoff], when the
    /// time is [now] and the grace period setting reads [setting] (or cannot be
    /// read at all when [readFails]).
    Future<Map<String, dynamic>> publishedAt(
      DateTime now, {
      Object? setting,
      bool readFails = false,
    }) async {
      final configRef = MockDatabaseReference();
      final configSnapshot = MockDataSnapshot();
      if (!readFails) {
        when(
          () => mockDb.ref('/AppConfig/tipGracePeriodSeconds'),
        ).thenReturn(configRef);
        when(() => configRef.once()).thenAnswer((_) async => configSnapshot);
        when(() => configSnapshot.value).thenReturn(setting);
      }
      final comp = _badgeTestComp(now);
      final game = _badgeTestGame('nrl-01-001', kickoff)
        ..scoring = Scoring(homeTeamScore: null, awayTeamScore: null);
      final tipper = _badgeTestTipper('paid', comp: comp);
      return backendGameStatsForRound(
        db: mockDb,
        comp: comp,
        roundGames: [game],
        allTippers: [tipper],
        tipsByTipper: {
          'paid': {
            game.dbkey: Tip(
              game: game,
              tipper: tipper,
              tip: GameResult.a,
              submittedTimeUTC: kickoff.subtract(const Duration(hours: 1)),
            ),
          },
        },
        now: now,
      );
    }

    test(
      'withheld during the default grace period, published when it ends',
      () async {
        expect(await publishedAt(kickoff), isEmpty);
        expect(
          await publishedAt(kickoff.add(const Duration(seconds: 119))),
          isEmpty,
        );
        expect(
          await publishedAt(kickoff.add(const Duration(seconds: 120))),
          contains('paid/nrl-01-001'),
        );
      },
    );

    test('follows the configured grace period', () async {
      expect(
        await publishedAt(
          kickoff.add(const Duration(seconds: 200)),
          setting: 300,
        ),
        isEmpty,
      );
      expect(
        await publishedAt(
          kickoff.add(const Duration(seconds: 300)),
          setting: 300,
        ),
        contains('paid/nrl-01-001'),
      );
    });

    test('with no grace period it is published at kickoff', () async {
      expect(
        await publishedAt(kickoff, setting: 0),
        contains('paid/nrl-01-001'),
      );
    });

    test('an invalid or excessive setting is read as the default', () async {
      for (final Object? setting in <Object?>['300', -1, 0.5, 901]) {
        expect(
          await publishedAt(
            kickoff.add(const Duration(seconds: 119)),
            setting: setting,
          ),
          isEmpty,
          reason: '$setting',
        );
        expect(
          await publishedAt(
            kickoff.add(const Duration(seconds: 120)),
            setting: setting,
          ),
          contains('paid/nrl-01-001'),
          reason: '$setting',
        );
      }
    });

    test(
      'a setting that cannot be read holds the stats back for the longest grace period',
      () async {
        expect(
          await publishedAt(
            kickoff.add(const Duration(seconds: 899)),
            readFails: true,
          ),
          isEmpty,
        );
        expect(
          await publishedAt(
            kickoff.add(const Duration(seconds: 900)),
            readFails: true,
          ),
          contains('paid/nrl-01-001'),
        );
      },
    );
  });

  group('loadComp', () {
    Map<String, Object?> round(String start, String end) => {
      'roundStartDate': start,
      'roundEndDate': end,
    };

    test('numbers rounds stored as a map by their keys', () async {
      // The database returns an array as a map when its keys are sparse.
      final comp = await loadComp(
        FakeReadDatabase({
          '/AllDAUComps/comp2026': {
            'name': 'Comp 2026',
            'aflFixtureJsonURL': 'https://afl.example.com',
            'nrlFixtureJsonURL': 'https://nrl.example.com',
            'combinedRounds2': {
              '2': round('2026-03-20T00:00:00Z', '2026-03-22T00:00:00Z'),
              '0': round('2026-03-06T00:00:00Z', '2026-03-08T00:00:00Z'),
              '1': 'not a round',
            },
          },
        }),
        'comp2026',
      );

      expect(comp.dbkey, 'comp2026');
      expect(comp.daurounds.map((round) => round.dAUroundNumber), [1, 3]);
    });

    test('throws NotFoundError for a missing comp', () async {
      await expectLater(
        loadComp(FakeReadDatabase({}), 'missing'),
        throwsA(isA<NotFoundError>()),
      );
    });
  });

  test('a scheduled download needs a current comp', () async {
    await expectLater(
      FixtureDownloader(
        db: FakeReadDatabase({}),
        fetchFixtureJson: (_) async => throw StateError('fetch should not run'),
      ).downloadScheduled(now: DateTime.utc(2026, 7)),
      throwsA(
        isA<NotFoundError>().having(
          (error) => error.toString(),
          'message',
          contains('Current DAU comp is not configured'),
        ),
      ),
    );
  });
}
