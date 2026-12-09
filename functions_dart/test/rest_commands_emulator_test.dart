import 'package:dart_functions/fixture_download/fixture_downloader.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';
import 'package:test/test.dart';

import '../bin/server.dart';
import 'support/emulator.dart';

const String _comp = 'comp2026';
const String _tipper = 'tipper-1';
const String _game = 'nrl-01-001';

Map<String, Object?> _compRecord() => <String, Object?>{
  'name': 'Comp 2026',
  'aflFixtureJsonURL': 'https://example.com/afl.json',
  'nrlFixtureJsonURL': 'https://example.com/nrl.json',
  'combinedRounds2': [
    {
      'roundStartDate': '2026-01-01T00:00:00Z',
      'roundEndDate': '2026-01-07T23:59:59Z',
    },
  ],
};

Map<String, Object?> _fixtureGame() => <String, Object?>{
  'RoundNumber': 1,
  'MatchNumber': 1,
  'HomeTeam': 'Broncos',
  'AwayTeam': 'Roosters',
  'Location': 'Stadium One',
  'DateUtc': '2026-01-03T10:00:00Z',
  'HomeTeamScore': 30,
  'AwayTeamScore': 10,
};

Future<void> _seed(RestDatabase database) async {
  await database.ref('${paths.daucompsPath}/$_comp').set(_compRecord());
  await database.ref(paths.teamsPathRoot).set(<String, Object?>{
    'nrl-broncos': {'name': 'Broncos', 'league': 'nrl'},
    'nrl-roosters': {'name': 'Roosters', 'league': 'nrl'},
  });
  await database.ref('${paths.gamesPathRoot}/$_comp').set(<String, Object?>{
    _game: _fixtureGame(),
  });
  await database.ref('${paths.tippersPath}/$_tipper').set(<String, Object?>{
    'authuid': 'auth-1',
    'email': 'alice@example.com',
    'name': 'Alice',
    'tipperRole': 'tipper',
    'isAnonymous': false,
  });
  await database.ref('${paths.tipsPathRoot}/$_comp/$_tipper/$_game').set(
    <String, Object?>{'r': 'a', 't': 1767434400},
  );
}

BackendScoringCommand _tipWritten() =>
    BackendScoringCommand.fromJson(<String, dynamic>{
      'commandType': 'tipWritten',
      'compKey': _comp,
      'tipperId': _tipper,
      'gameKey': _game,
      'sourceEventId': 'event-1',
      'sourcePath': '${paths.tipsPathRoot}/$_comp/$_tipper/$_game',
      'scopeKey': 'comp:$_comp/game:$_game/tipper:$_tipper',
      'commandId': 'event_1',
    });

/// The scoring and fixture commands on the production REST client, against the
/// emulator: the idempotency and lock transactions, and the multi-path update.
void main() {
  group('the commands on the REST database', skip: emulatorSkipReason, () {
    late RestDatabase database;

    setUp(() async {
      database = openEmulatorDatabase();
      await clearEmulatorDatabase(database);
      await _seed(database);
    });

    tearDown(() => clearEmulatorDatabase(database));

    test('a scoring command delivered twice is scored once', () async {
      final now = DateTime.utc(2026, 1, 5);

      final first = await executeBackendScoringCommand(
        db: database,
        command: _tipWritten(),
        now: now,
      );
      final statsRef = database.ref(
        '${paths.statsPathRoot}/$_comp/'
        '${paths.roundStatsBackendRoot}/1/$_tipper',
      );
      final roundStats = (await statsRef.once()).value;
      // A marker the replay must leave alone: a replay that scored again
      // would write the stats afresh and drop it.
      await statsRef.child('replayMarker').set(true);
      final replay = await executeBackendScoringCommand(
        db: database,
        command: _tipWritten(),
        now: now,
      );
      final statsAfterReplay = (await statsRef.once()).value;

      expect(first.status, 'completed');
      expect(first.skipped, isFalse);
      expect(roundStats, isA<Map>());
      expect((roundStats as Map)['nMs'], 4);
      expect(replay.skipped, isTrue);
      expect(replay.status, 'completed');
      expect((statsAfterReplay as Map)['replayMarker'], isTrue);
    });

    test('a fixture download writes the games and releases its lock', () async {
      await database.ref('${paths.gamesPathRoot}/$_comp').remove();

      final lockRef = database.ref(
        '${paths.daucompsPath}/$_comp/${paths.downloadLockKey}',
      );
      Object? lockDuringDownload;

      await FixtureDownloader(
        db: database,
        fetchFixtureJson: (url) async {
          lockDuringDownload ??= (await lockRef.once()).value;
          return url.path.endsWith('nrl.json') ? [_fixtureGame()] : [];
        },
      ).downloadForAdministrator(
        authUid: 'admin-uid',
        compKey: _comp,
        now: DateTime.utc(2026, 1, 5),
        requireAdministrator: (_) async {},
      );

      final game =
          (await database.ref('${paths.gamesPathRoot}/$_comp/$_game').once())
              .value;
      final lock = (await lockRef.once()).value;

      expect(lockDuringDownload, isNotNull, reason: 'held while downloading');
      expect(game, isA<Map>());
      expect((game as Map)['HomeTeam'], 'Broncos');
      expect(lock, isNull);
    });

    test('a failed fixture download says so and releases its lock', () async {
      final lockRef = database.ref(
        '${paths.daucompsPath}/$_comp/${paths.downloadLockKey}',
      );

      Object? lockDuringDownload;
      await expectLater(
        FixtureDownloader(
          db: database,
          fetchFixtureJson: (_) async {
            lockDuringDownload = (await lockRef.once()).value;
            throw StateError('fixture offline');
          },
        ).downloadForAdministrator(
          authUid: 'admin-uid',
          compKey: _comp,
          now: DateTime.utc(2026, 1, 5),
          requireAdministrator: (_) async {},
        ),
        throwsA(isA<StateError>()),
      );

      final status =
          (await database
                  .ref(
                    '${paths.statsPathRoot}/$_comp/${paths.scoringStatusKey}',
                  )
                  .once())
              .value;
      expect(status, isA<Map>());
      expect((status as Map)['state'], 'failed');
      expect(status['inProgress'], isFalse);
      expect(status['triggeredBy'], 'admin');
      expect(status['error'], contains('fixture offline'));
      expect(status.containsKey('lastAppliedAt'), isFalse);
      expect(lockDuringDownload, isNotNull, reason: 'held while downloading');
      expect((await lockRef.once()).value, isNull);
    });
  });
}
