/// The fixture download: fetches a comp's NRL and AFL fixtures and applies
/// them to the database, for an administrator or the scheduler.
library;

import 'dart:io';

import 'package:dart_functions/comp_records.dart';
import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/admin_gate.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';
import 'package:firebase_dart/database.dart' show TransactionResult;
import 'package:intl/intl.dart';

/// How long a download's lock holds off another run. A lock older than this
/// was left by a run that died, and is taken over.
const Duration _fixtureDownloadLockTtl = Duration(minutes: 10);

/// The most expired idempotency records one download prunes.
const int _idempotencyPruneLimit = 500;

void _log(String message) => stdout.writeln('[adminFixtureDownload] $message');

Future<Object?> _read(RestDatabase db, String path) async =>
    (await db.ref(path).once()).value;

/// What a download run did.
enum FixtureDownloadOutcome { nothingToDo, applied }

/// The outcome as the scheduled endpoint reports it.
extension FixtureDownloadOutcomeApi on FixtureDownloadOutcome {
  /// The outcome's name in the endpoint's response.
  String get apiValue => switch (this) {
    FixtureDownloadOutcome.nothingToDo => 'nothing_to_do',
    FixtureDownloadOutcome.applied => 'applied',
  };
}

/// A run's outcome, and the message the caller and the status show.
class FixtureDownloadResult {
  const FixtureDownloadResult({required this.outcome, required this.message});

  /// What the run did.
  final FixtureDownloadOutcome outcome;

  /// Says what the run did, for the caller and the admin screen.
  final String message;
}

Future<String> _readCurrentDauCompKey(RestDatabase db) async {
  final value = await _read(
    db,
    '${paths.configPathRoot}/${paths.currentDAUCompKey}',
  );
  if (value is String && value.isNotEmpty) {
    return value;
  }
  throw NotFoundError('Current DAU comp is not configured');
}

/// Whether a game of [compKey] has started and still has no official score.
Future<bool> _hasStartedResultNotKnownGames({
  required RestDatabase db,
  required String compKey,
  required DateTime now,
}) async {
  final gamesRef = db.ref('${paths.gamesPathRoot}/$compKey');
  final snapshot = await gamesRef.once();
  final rawGames = snapshot.value;
  if (rawGames is! Map) {
    return false;
  }

  for (final gameEntry in rawGames.entries) {
    final rawGame = gameEntry.value;
    if (rawGame is! Map) {
      continue;
    }

    final dateUtcRaw = rawGame['DateUtc'];
    if (dateUtcRaw is! String) {
      continue;
    }

    final dateUtc = DateTime.tryParse(dateUtcRaw);
    if (dateUtc == null || !dateUtc.isBefore(now)) {
      continue;
    }

    final homeScore = rawGame['HomeTeamScore'];
    final awayScore = rawGame['AwayTeamScore'];
    if (homeScore == null || awayScore == null) {
      return true;
    }
  }

  return false;
}

/// Writes a fixture download's progress where the admin screen reads it.
class _FixtureDownloadStatus {
  const _FixtureDownloadStatus(
    this._db,
    this._compKey, {
    required String triggeredBy,
    required DateTime now,
  }) : _triggeredBy = triggeredBy,
       _now = now;

  final RestDatabase _db;
  final String _compKey;
  final String _triggeredBy;
  final DateTime _now;

  Future<void> write(String state, String message, {String? error}) => _db
      .ref('${paths.statsPathRoot}/$_compKey/${paths.scoringStatusKey}')
      .set(<String, Object?>{
        'state': state,
        'inProgress': state == 'downloading',
        'triggeredBy': _triggeredBy,
        'lastCheckedAt': _now.toIso8601String(),
        'message': message,
        if (state == 'applied') 'lastAppliedAt': _now.toIso8601String(),
        'error': ?error,
      });
}

/// Fetches a fixture file: the NRL or AFL games, as decoded JSON.
typedef FixtureFetcher = Future<List<Object?>> Function(Uri url);

/// What runs after a download is applied: in production, the rescore and the
/// token cleanup.
typedef AfterFixtureDownload =
    Future<void> Function(DAUComp comp, DateTime now);

/// Downloads a comp's fixtures and applies them to the database. A lock keeps
/// a second run off a comp for up to [_fixtureDownloadLockTtl].
class FixtureDownloader {
  const FixtureDownloader({
    required this.db,
    required this.fetchFixtureJson,
    this.afterSuccessfulDownload,
  });

  /// The database the fixtures are applied to.
  final RestDatabase db;

  /// Fetches each league's fixture file.
  final FixtureFetcher fetchFixtureJson;

  /// Runs once the download is applied, before the idempotency prune.
  final AfterFixtureDownload? afterSuccessfulDownload;

  /// The scheduler's run, on the current comp: it downloads only while a
  /// started game has no result.
  Future<FixtureDownloadResult> downloadScheduled({
    required DateTime now,
  }) async {
    final compKey = await _readCurrentDauCompKey(db);
    final comp = await loadComp(db, compKey);
    final shouldTrigger = await _hasStartedResultNotKnownGames(
      db: db,
      compKey: compKey,
      now: now,
    );
    if (shouldTrigger) {
      return _download(comp, now: now, triggeredBy: 'scheduler');
    }
    await _FixtureDownloadStatus(
      db,
      compKey,
      triggeredBy: 'scheduler',
      now: now,
    ).write(
      'nothing_to_do',
      'No started games without fixture results were found for ${comp.name}.',
    );
    return FixtureDownloadResult(
      outcome: FixtureDownloadOutcome.nothingToDo,
      message:
          'Nothing to do. No started games without fixture results were found for ${comp.name}.',
    );
  }

  /// An administrator's run, on [compKey]. Refuses anyone else.
  Future<String> downloadForAdministrator({
    required String authUid,
    required String compKey,
    required DateTime now,
    AdministratorCheck? requireAdministrator,
  }) async {
    _log('fixtureDownload: checking the caller is an administrator');
    await (requireAdministrator ?? requireAdministratorIn(db))(authUid);

    final comp = await loadComp(db, compKey);
    final result = await _download(comp, now: now, triggeredBy: 'admin');
    return result.message;
  }

  /// Holds the comp's download lock while [_apply] runs, and records a
  /// failure in the status before rethrowing it.
  Future<FixtureDownloadResult> _download(
    DAUComp comp, {
    required DateTime now,
    required String triggeredBy,
  }) async {
    final compKey = compKeyOf(comp);
    _log('fixtureDownload: loading compKey=$compKey');
    final lockRef = db.ref(
      '${paths.daucompsPath}/$compKey/${paths.downloadLockKey}',
    );
    await _acquireFixtureDownloadLock(lockRef, now: now, compKey: compKey);

    final status = _FixtureDownloadStatus(
      db,
      compKey,
      triggeredBy: triggeredBy,
      now: now,
    );
    try {
      return FixtureDownloadResult(
        outcome: FixtureDownloadOutcome.applied,
        message: await _apply(comp, compKey, status, now),
      );
    } catch (e) {
      _log('fixtureDownload: failed with $e');
      try {
        await status.write(
          'failed',
          'Fixture download failed.',
          error: e.toString(),
        );
      } on Object catch (statusError) {
        _log('fixtureDownload: status not saved: $statusError');
      }
      rethrow;
    } finally {
      await lockRef.set(null);
    }
  }

  /// Fetches both fixtures, writes what they change, and returns the message
  /// the status and the caller show.
  Future<String> _apply(
    DAUComp comp,
    String compKey,
    _FixtureDownloadStatus status,
    DateTime now,
  ) async {
    await status.write('downloading', 'Downloading fixtures...');
    _log('fixtureDownload: fetching NRL fixture ${comp.nrlFixtureJsonURL}');
    final nrlGames = await fetchFixtureJson(comp.nrlFixtureJsonURL);
    _log('fixtureDownload: fetching AFL fixture ${comp.aflFixtureJsonURL}');
    final aflGames = await fetchFixtureJson(comp.aflFixtureJsonURL);

    await status.write('downloading', 'Applying fixture updates...');
    final updates = await _fixtureUpdates(
      comp,
      compKey,
      nrlGames: nrlGames,
      aflGames: aflGames,
      now: now,
    );
    _log('fixtureDownload: applying ${updates.length} database updates');
    await db.ref('/').update(updates);

    await afterSuccessfulDownload?.call(comp, now);
    await _pruneIdempotencyRecordsQuietly(compKey, now);

    final message =
        'Fixture data loaded. Found ${nrlGames.length} NRL games and ${aflGames.length} AFL games';
    await status.write('applied', message);
    return message;
  }

  /// Every database write a download makes: the games, any team not seen
  /// before, the round dates and the download time.
  Future<Map<String, Object?>> _fixtureUpdates(
    DAUComp comp,
    String compKey, {
    required List<Object?> nrlGames,
    required List<Object?> aflGames,
    required DateTime now,
  }) async {
    final existingGames = _jsonMapOrEmpty(
      await _read(db, '${paths.gamesPathRoot}/$compKey'),
    );
    const importApplier = FixtureImportApplier();
    final ops = importApplier.buildGameUpdates(
      nrlGames,
      aflGames,
      existingGames: existingGames,
      now: now,
      log: (msg) => _log('fixtureDownload: $msg'),
    );
    final existingTeams = _jsonMapOrEmpty(await _read(db, paths.teamsPathRoot));
    final updates = <String, Object?>{
      ..._gameUpdates(compKey, ops),
      ..._newTeamUpdates(ops, existingTeams.keys),
    };

    // The combined rounds are worked out from the games tagged by league.
    importApplier.tagGamesWithLeagueInPlace(nrlGames, 'nrl');
    importApplier.tagGamesWithLeagueInPlace(aflGames, 'afl');
    return updates
      ..addAll(
        _roundDateUpdates(
          comp,
          '${paths.daucompsPath}/$compKey',
          ops: ops,
          existingGames: existingGames,
          allGames: [...nrlGames, ...aflGames],
        ),
      )
      ..['${paths.daucompsPath}/$compKey/${paths.lastFixtureUTCKey}'] = now
          .toIso8601String();
  }

  /// Prunes expired scoring idempotency records. A failure is only logged:
  /// the download itself has succeeded.
  Future<void> _pruneIdempotencyRecordsQuietly(
    String compKey,
    DateTime now,
  ) async {
    try {
      final prunedCount = await pruneExpiredBackendScoringIdempotencyRecords(
        compKey: compKey,
        db: db,
        now: now,
      );
      _log(
        'fixtureDownload: pruned $prunedCount expired backend scoring '
        'idempotency records',
      );
    } catch (e) {
      _log('fixtureDownload: backend scoring idempotency prune failed: $e');
    }
  }
}

/// Takes the comp's download lock, or throws [AbortedError] while another run
/// holds it. A lock older than [_fixtureDownloadLockTtl] is taken over.
Future<void> _acquireFixtureDownloadLock(
  RestDatabaseReference lockRef, {
  required DateTime now,
  required String compKey,
}) async {
  final TransactionResult transactionResult;
  try {
    transactionResult = await lockRef.runTransaction((mutableData) {
      final currentValue = mutableData.value;
      final lockTimestamp = currentValue is String
          ? DateTime.tryParse(currentValue)
          : null;
      if (lockTimestamp != null &&
          now.difference(lockTimestamp) < _fixtureDownloadLockTtl) {
        return null;
      }
      mutableData.value = now.toIso8601String();
      return mutableData;
    });
  } catch (e) {
    throw AbortedError('Fixture download failed to acquire lock: $e');
  }

  if (!transactionResult.committed) {
    _log('fixtureDownload: lock already held for compKey=$compKey');
    throw AbortedError('Fixture download is already in progress.');
  }
  _log('fixtureDownload: lock acquired for compKey=$compKey');
}

Map<String, dynamic> _jsonMapOrEmpty(Object? value) => value == null
    ? <String, dynamic>{}
    : Map<String, dynamic>.from(value as Map);

/// Each game's changed fields, and the removal of the live scores of a game
/// that now has its official score.
Map<String, Object?> _gameUpdates(String compKey, List<GameUpdate> ops) => {
  for (final op in ops) ...{
    for (final MapEntry(:key, :value) in op.attributes.entries)
      '${paths.gamesPathRoot}/$compKey/${op.dbkey}/$key': value,
    if (op.attributes['HomeTeamScore'] != null &&
        op.attributes['AwayTeamScore'] != null)
      '${paths.statsPathRoot}/$compKey/${paths.liveScoresBackendRoot}/${op.dbkey}':
          null,
  },
};

/// A record for each team the games name that is not in [existingTeamKeys].
Map<String, Object?> _newTeamUpdates(
  List<GameUpdate> ops,
  Iterable<String> existingTeamKeys,
) {
  final knownKeys = existingTeamKeys.map((key) => key.toLowerCase()).toSet();
  final updates = <String, Object?>{};
  for (final op in ops) {
    final teamNames = [
      op.attributes['HomeTeam'] as String?,
      op.attributes['AwayTeam'] as String?,
    ];
    for (final teamName in teamNames.nonNulls) {
      final teamKey = teamLookupKey(op.league, teamName);
      if (knownKeys.add(teamKey.toLowerCase())) {
        updates['${paths.teamsPathRoot}/$teamKey'] = {
          'name': teamName.trim(),
          'league': op.league,
        };
      }
    }
  }
  return updates;
}

/// The rounds' start and end dates. The first download also works out the
/// combined rounds, and saves the cutoffs that fills in on [comp].
Map<String, Object?> _roundDateUpdates(
  DAUComp comp,
  String compPath, {
  required List<GameUpdate> ops,
  required Map<String, dynamic> existingGames,
  required List<Object?> allGames,
}) {
  const importApplier = FixtureImportApplier();
  final roundsPath = '$compPath/${paths.combinedRoundsPath}';
  final updates = <String, Object?>{};
  final combined = importApplier.computeCombinedRoundsIfMissing(comp, allGames);
  if (combined != null) {
    for (final round in combined) {
      final roundIndex = round.dAUroundNumber - 1;
      updates['$roundsPath/$roundIndex/${paths.roundStartDateKey}'] =
          '${DateFormat('yyyy-MM-dd HH:mm:ss').format(round.firstGameKickOffUTC)}Z';
    }
    for (final (key, cutoff) in [
      (paths.nrlRegularCompEndDateUTCKey, comp.nrlRegularCompEndDateUTC),
      (paths.aflRegularCompEndDateUTCKey, comp.aflRegularCompEndDateUTC),
    ]) {
      if (cutoff != null) {
        updates['$compPath/$key'] = cutoff.toUtc().toIso8601String();
      }
    }
  }
  final roundEndUpdates = importApplier.recalculateRoundEndDates(
    comp: comp,
    gameUpdates: ops,
    existingGames: existingGames,
    roundsOverride: combined,
    forceWriteAll: combined != null,
  );
  for (final MapEntry(:key, :value) in roundEndUpdates.entries) {
    updates['$roundsPath/$key/${paths.roundEndDateKey}'] = value;
  }
  return updates;
}

/// Deletes up to [_idempotencyPruneLimit] of [compKey]'s scoring idempotency
/// records that have expired by [now], and returns how many it deleted.
Future<int> pruneExpiredBackendScoringIdempotencyRecords({
  required String compKey,
  required RestDatabase db,
  required DateTime now,
}) async {
  final idempotencyRef = db.ref(
    '${paths.statsPathRoot}/$compKey/'
    '${paths.scoringIdempotencyBackendRoot}',
  );
  final snapshot = await idempotencyRef.once();
  final rawRecords = snapshot.value;
  if (rawRecords is! Map) {
    return 0;
  }

  // One record per command id, which is always a single key.
  final updates = <String, dynamic>{};
  for (final MapEntry(:key, :value) in rawRecords.entries) {
    if (updates.length >= _idempotencyPruneLimit) {
      break;
    }
    if (key is! String || value is! Map) {
      continue;
    }
    final expiresAtRaw = value['expiresAt'];
    final expiresAt = expiresAtRaw is String
        ? DateTime.tryParse(expiresAtRaw)?.toUtc()
        : null;
    if (expiresAt != null && !expiresAt.isAfter(now.toUtc())) {
      updates[key] = null;
    }
  }
  if (updates.isEmpty) {
    return 0;
  }

  await idempotencyRef.update(updates);
  return updates.length;
}
