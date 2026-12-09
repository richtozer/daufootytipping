/// A scoring command's idempotency record: claiming it before the command
/// runs, so that a replay or a duplicate is skipped, and recording how the run
/// ended.
library;

import 'package:dart_functions/errors.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';

/// How long a started command holds off a duplicate. A record older than this
/// was left by a run that died, and is claimed again.
const Duration _backendIdempotencyTtl = Duration(hours: 24);

/// What a scoring command did, as the worker's endpoint reports it.
class BackendScoringCommandResult {
  /// A result with every field given.
  const BackendScoringCommandResult({
    required this.status,
    required this.skipped,
    required this.commandId,
    required this.commandType,
    required this.scopeKey,
    required this.compKey,
    required this.message,
  });

  /// `completed`, or for a skipped command the status of the run before it.
  final String status;

  /// Whether the command was skipped as a replay or a duplicate, or changed
  /// nothing.
  final bool skipped;

  /// The command's id.
  final String commandId;

  /// The command's type.
  final String commandType;

  /// What the command covers, such as one game or one comp.
  final String scopeKey;

  /// The comp the command belongs to.
  final String compKey;

  /// Says what the command did.
  final String message;

  /// The result as the endpoint's response body.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'status': status,
    'skipped': skipped,
    'commandId': commandId,
    'commandType': commandType,
    'scopeKey': scopeKey,
    'compKey': compKey,
    'message': message,
  };
}

/// What a claimed command's work reports: its message, and anything more the
/// comp's scoring status should show.
typedef ScoringCommandOutcome = ({
  String message,
  Map<String, Object?> statusDetails,
});

/// The outcome of [claimScoringCommand].
sealed class ScoringCommandClaim {
  /// Only the two outcomes below extend this.
  const ScoringCommandClaim();
}

/// A replay of a completed command, or a duplicate of one still running.
final class SkippedScoringCommand extends ScoringCommandClaim {
  /// A skip answered with [result].
  const SkippedScoringCommand(this.result);

  /// The result to answer with.
  final BackendScoringCommandResult result;
}

/// A command this run has claimed, and must now run with [run].
final class ClaimedScoringCommand extends ScoringCommandClaim {
  const ClaimedScoringCommand._(
    this._db,
    this._command,
    this._now,
    this._startedRecord,
  );

  final RestDatabase _db;
  final BackendScoringCommand _command;
  final DateTime _now;
  final BackendScoringIdempotencyRecord _startedRecord;

  /// Runs [work], then records the command as completed, or as failed before
  /// rethrowing what [work] threw. Either way the comp's scoring status says
  /// so.
  Future<BackendScoringCommandResult> run(
    Future<ScoringCommandOutcome> Function() work,
  ) async {
    try {
      final outcome = await work();
      await _record(BackendScoringIdempotencyStatus.completed);
      await _writeStatus('completed', {
        'completedAt': _now.toIso8601String(),
        'updatedAt': _now.toIso8601String(),
        ...outcome.statusDetails,
        'message': outcome.message,
      });
      return BackendScoringCommandResult(
        status: 'completed',
        skipped: false,
        commandId: _command.commandId,
        commandType: _command.commandType.name,
        scopeKey: _command.scopeKey,
        compKey: _command.compKey,
        message: outcome.message,
      );
    } catch (error) {
      await _record(
        BackendScoringIdempotencyStatus.failed,
        error: error.toString(),
      );
      await _writeStatus('failed', {
        'failedAt': _now.toIso8601String(),
        'updatedAt': _now.toIso8601String(),
        'error': error.toString(),
      });
      rethrow;
    }
  }

  Future<void> _record(
    BackendScoringIdempotencyStatus status, {
    String? error,
  }) => _idempotencyRef(_db, _command).set(
    BackendScoringIdempotencyRecord(
      status: status,
      commandId: _command.commandId,
      commandType: _command.commandType.name,
      compKey: _command.compKey,
      sourceEventId: _command.sourceEventId,
      sourcePath: _command.sourcePath,
      scopeKey: _command.scopeKey,
      startedAt: _startedRecord.startedAt,
      expiresAt: _startedRecord.expiresAt,
      completedAt: status == BackendScoringIdempotencyStatus.completed
          ? _now.toIso8601String()
          : null,
      failedAt: status == BackendScoringIdempotencyStatus.failed
          ? _now.toIso8601String()
          : null,
      error: error,
    ).toJson(),
  );

  Future<void> _writeStatus(String status, Map<String, Object?> details) => _db
      .ref(
        '${paths.statsPathRoot}/${_command.compKey}/${paths.scoringStatusKey}',
      )
      .set(<String, Object?>{
        'status': status,
        'inProgress': false,
        'commandId': _command.commandId,
        'commandType': _command.commandType.name,
        'compKey': _command.compKey,
        'scopeKey': _command.scopeKey,
        'sourceEventId': _command.sourceEventId,
        'sourcePath': _command.sourcePath,
        'startedAt': _startedRecord.startedAt,
        ...details,
      });
}

/// Claims [command]'s idempotency record by writing it as started.
///
/// A command already completed, or started and not yet expired, is skipped.
/// Throws [AbortedError] when the record cannot be claimed for another reason.
Future<ScoringCommandClaim> claimScoringCommand(
  RestDatabase db,
  BackendScoringCommand command,
  DateTime now,
) async {
  final idempotencyRef = _idempotencyRef(db, command);
  final startedRecord = BackendScoringIdempotencyRecord(
    status: BackendScoringIdempotencyStatus.started,
    commandId: command.commandId,
    commandType: command.commandType.name,
    compKey: command.compKey,
    sourceEventId: command.sourceEventId,
    sourcePath: command.sourcePath,
    scopeKey: command.scopeKey,
    startedAt: now.toIso8601String(),
    expiresAt: now.add(_backendIdempotencyTtl).toIso8601String(),
  );

  final transactionResult = await idempotencyRef.runTransaction((mutableData) {
    final currentValue = mutableData.value;
    if (currentValue is Map &&
        _skipReason(_recordFrom(currentValue), now) != null) {
      return null;
    }
    mutableData.value = startedRecord.toJson();
    return mutableData;
  });
  if (transactionResult.committed) {
    return ClaimedScoringCommand._(db, command, now, startedRecord);
  }

  final currentValue = (await idempotencyRef.once()).value;
  if (currentValue is Map) {
    final existingRecord = _recordFrom(currentValue);
    if (_skipReason(existingRecord, now) case final reason?) {
      return SkippedScoringCommand(
        BackendScoringCommandResult(
          status: existingRecord.status.apiValue,
          skipped: true,
          commandId: command.commandId,
          commandType: command.commandType.name,
          scopeKey: command.scopeKey,
          compKey: command.compKey,
          message: reason,
        ),
      );
    }
  }

  throw AbortedError(
    'Failed to acquire idempotency lock for command ${command.commandId}',
  );
}

RestDatabaseReference _idempotencyRef(
  RestDatabase db,
  BackendScoringCommand command,
) => db.ref(
  '${paths.statsPathRoot}/${command.compKey}/'
  '${paths.scoringIdempotencyBackendRoot}/${command.commandId}',
);

BackendScoringIdempotencyRecord _recordFrom(Map<Object?, Object?> value) =>
    BackendScoringIdempotencyRecord.fromJson(Map<String, dynamic>.from(value));

/// Why a command whose record is [existing] is skipped, or null when it runs.
String? _skipReason(BackendScoringIdempotencyRecord existing, DateTime now) {
  if (existing.status == BackendScoringIdempotencyStatus.completed) {
    return 'Command already completed; skipping replay.';
  }
  if (existing.status == BackendScoringIdempotencyStatus.started &&
      !_isExpired(existing, now)) {
    return 'Command already in progress; skipping duplicate.';
  }
  return null;
}

bool _isExpired(BackendScoringIdempotencyRecord record, DateTime now) {
  final expiresAt = DateTime.tryParse(record.expiresAt)?.toUtc();
  return expiresAt == null || !expiresAt.isAfter(now);
}
