import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/admin_gate.dart';
import 'package:dart_functions/identity/admission.dart';
import 'package:dart_functions/identity/caller_token.dart';
import 'package:dart_functions/identity/claim_moves.dart';
import 'package:dart_functions/identity/claims.dart';
import 'package:dart_functions/identity/faults.dart';
import 'package:dart_functions/identity/keys.dart';
import 'package:dart_functions/identity/tipper_lease.dart';
import 'package:dart_functions/identity/tipper_records.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';

/// `admin-update-tipper`: an administrator changes another tipper's name,
/// contact email or role. The paid-competition list is not here; an
/// administrator still sets that directly.
///
/// The tipper acted on is named in the request (that is the point), so the
/// caller is checked first, by [requireAdmin]. Everything that can refuse is
/// checked before the first write, so a refusal changes nothing. Then, under
/// the tipper's lease:
///
/// 1. the **name**, the only step that can lose to another tipper's claim, goes
///    first, as the same journalled, resumable claim move a tipper's own rename
///    uses; if it loses, nothing else has been touched;
/// 2. the **email** and **role** are written together in one atomic update, to
///    the private record.
///
/// A field already holding the requested value is left alone and is not listed
/// in the result, so asking twice changes nothing the second time and a retry
/// after a crash finishes whatever was not done.
///
/// A role change cannot leave the database with no administrator, and only an
/// administrator with a working sign-in account counts. That check
/// and the write are not one atomic step, so two administrators demoting each
/// other in the same moment could both pass it; with a handful of
/// administrators that is accepted and repaired by hand.
Future<AdminUpdateTipperResult> adminUpdateTipper({
  required RestDatabase database,
  required CallerToken caller,
  required AdminUpdateTipperRequest request,
  required Admission admission,
  int Function()? nowMs,
  Checkpoint? checkpoint,
}) async {
  await requireAdmin(database, caller);

  final clock = nowMs ?? () => DateTime.now().millisecondsSinceEpoch;
  final edits = _validatedEdits(request);
  return withTipperLease(
    database,
    tipperId: edits.tipperId,
    operationId: admission.operationId,
    nowMs: clock,
    body: () =>
        _applyEdits(database, edits, clock: clock, checkpoint: checkpoint),
  );
}

/// What a request asks for, trimmed and checked.
typedef _Edits = ({
  String tipperId,
  String? name,
  String? email,
  TipperRole? role,
});

/// The request's edits, or a refusal if the tipper key, name or email cannot
/// be used.
_Edits _validatedEdits(AdminUpdateTipperRequest request) {
  final tipperId = request.tipperId;
  if (!isValidRtdbKey(tipperId)) {
    throw InvalidArgumentError('That tipper cannot be used.');
  }
  final name = request.name?.trim();
  if (name != null && !isValidAlias(name)) {
    throw InvalidArgumentError(
      'Please choose a name that is not blank and is at most $maxAliasLength characters.',
      reason: identityReasonInvalidAlias,
    );
  }
  final email = request.email?.trim();
  if (email != null && !isValidContactEmail(email)) {
    throw InvalidArgumentError(
      'Please give a valid email address.',
      reason: identityReasonInvalidEmail,
    );
  }
  return (tipperId: tipperId, name: name, email: email, role: request.role);
}

/// Runs under the tipper's lease: every check that can refuse, then the name,
/// then the email and role together.
Future<AdminUpdateTipperResult> _applyEdits(
  RestDatabase database,
  _Edits edits, {
  required int Function() clock,
  required Checkpoint? checkpoint,
}) async {
  final tipperId = edits.tipperId;
  await finishPendingClaimMove(database, tipperId, checkpoint);

  final records = await loadTipperRecords(database);
  final target = records[tipperId];
  if (target == null) {
    throw NotFoundError('There is no such tipper.');
  }
  if (target.needsAudit) {
    throw FailedPreconditionError(
      'This tipper needs an administrator to repair it first.',
      reason: identityReasonNeedsAudit,
    );
  }
  final email = edits.email;
  final emailChanges = email != null && target.email != email;
  if (emailChanges) {
    _requireEmailFree(records, tipperId, email);
  }
  final currentRole = target.fields['tipperRole'];
  if (edits.role == TipperRole.tipper && currentRole == TipperRole.admin.name) {
    await _requireAnotherAdmin(database, records, tipperId);
  }

  final changed = <String>[];

  // 1. The name: the one step another tipper's claim can refuse.
  final name = edits.name;
  if (name != null) {
    if (await _setName(database, target, name, clock, checkpoint)) {
      changed.add('name');
    }
    await checkpoint?.call('admin:name');
  }

  // 2. The email and the role, together.
  final privateBase = '${_root(paths.tipperPrivatePath)}/$tipperId';
  final writes = <Object?, Object?>{};
  if (emailChanges) {
    writes['$privateBase/email'] = email;
    changed.add('email');
  }
  final role = edits.role;
  if (role != null && currentRole != role.name) {
    writes['$privateBase/tipperRole'] = role.name;
    changed.add('role');
  }
  if (writes.isNotEmpty) {
    await database.ref('/').update(writes);
  }

  return AdminUpdateTipperResult(tipperId: tipperId, changed: changed);
}

/// Refuses [email] if a tipper other than [tipperId] holds it as login or
/// contact email.
///
/// Sign-in links an account to every record holding its address as login or
/// contact email, so a second holder would lock that person out. Only a
/// changed email is checked: duplicates made before this check must not stop
/// an unrelated change.
void _requireEmailFree(
  Map<String, TipperRecord> records,
  String tipperId,
  String email,
) {
  final wanted = normaliseEmail(email);
  final taken = records.values.any(
    (record) => record.id != tipperId && record.matchesEmail(wanted),
  );
  if (taken) {
    throw FailedPreconditionError(
      'Another tipper already has that email address.',
      reason: identityReasonEmailTaken,
    );
  }
}

/// Refuses to demote [tipperId] unless another administrator with a working
/// sign-in account remains.
Future<void> _requireAnotherAdmin(
  RestDatabase database,
  Map<String, TipperRecord> records,
  String tipperId,
) async {
  for (final record in records.values) {
    if (record.id != tipperId &&
        record.fields['tipperRole'] == TipperRole.admin.name &&
        await _hasUsableAccount(database, record.id)) {
      return;
    }
  }
  throw FailedPreconditionError(
    'That would leave no administrator.',
    reason: identityReasonLastAdmin,
  );
}

/// Gives [target] the name [name]. Returns whether the name changed; one it
/// already has is only claimed again, in case a crash left it unclaimed.
Future<bool> _setName(
  RestDatabase database,
  TipperRecord target,
  String name,
  int Function() clock,
  Checkpoint? checkpoint,
) async {
  final toKey = aliasIndexKey(name);
  if (target.name == name) {
    await claim(database.ref('${paths.aliasIndexPath}/$toKey'), target.id);
    return false;
  }
  try {
    await performClaimMove(
      database,
      tipperId: target.id,
      target: ClaimMoveTarget(
        kind: ClaimKind.alias,
        toKey: toKey,
        toValue: name,
      ),
      nowMs: clock(),
      checkpoint: checkpoint,
    );
  } on ClaimMoveConflict {
    throw FailedPreconditionError(
      'That name is already taken.',
      reason: identityReasonAliasTaken,
    );
  }
  return true;
}

/// Whether the record has a sign-in account that works: its private `authuid`
/// is a real account and `/AuthIndex` points that account back at it. A
/// historical administrator record nobody can sign in to does not count as
/// "another administrator".
Future<bool> _hasUsableAccount(RestDatabase database, String tipperId) async {
  final uid =
      (await database
              .ref('${paths.tipperPrivatePath}/$tipperId/authuid')
              .once())
          .value;
  if (uid is! String || !isValidRtdbKey(uid)) {
    return false;
  }
  final indexed =
      (await database.ref('${paths.authIndexPath}/$uid').once()).value;
  return indexed == tipperId;
}

String _root(String path) => path.substring(1);
