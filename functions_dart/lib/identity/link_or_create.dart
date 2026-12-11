import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/admission.dart';
import 'package:dart_functions/identity/caller.dart';
import 'package:dart_functions/identity/caller_token.dart';
import 'package:dart_functions/identity/claim_moves.dart';
import 'package:dart_functions/identity/claims.dart';
import 'package:dart_functions/identity/create_intent.dart';
import 'package:dart_functions/identity/faults.dart';
import 'package:dart_functions/identity/keys.dart';
import 'package:dart_functions/identity/push_id.dart';
import 'package:dart_functions/identity/tipper_lease.dart';
import 'package:dart_functions/identity/tipper_records.dart';
import 'package:dart_functions/identity/tipper_shapes.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';

/// `link-or-create-tipper`.
///
/// Ties the signed-in account to its tipper record, or creates one, and is also
/// the sign-in refresh for an account that is already linked. The caller has
/// been admitted by `runAdmitted`; [admission] carries the mode in force.
///
/// The verified login address comes only from [caller]'s token. Nothing is
/// written unless the request is unambiguous: more than one matching record, or
/// any matching record that has not been through the backfill, is refused
/// before the first write.
Future<LinkOrCreateTipperResult> linkOrCreateTipper({
  required RestDatabase database,
  required CallerToken caller,
  required LinkOrCreateTipperRequest request,
  required Admission admission,
  int Function()? nowMs,
  Checkpoint? checkpoint,
}) async {
  final clock = nowMs ?? () => DateTime.now().millisecondsSinceEpoch;
  final email = _verifiedEmail(caller);
  if (!isValidRtdbKey(caller.uid)) {
    throw InvalidArgumentError('This account cannot be used.');
  }
  final context = _Context(
    database: database,
    caller: caller,
    email: email,
    admission: admission,
    clock: clock,
    checkpoint: checkpoint,
  );

  final resolution = await resolveCallerTipper(database, caller.uid);
  if (resolution is ResolvedCaller) {
    return _refresh(context, resolution.tipperId);
  }
  if (resolution is UnresolvedCaller &&
      resolution.reason != CallerFailure.noMapping) {
    // An index entry that does not check out is flagged for repair, never
    // trusted and never returned.
    throw FailedPreconditionError(
      'This account needs an administrator to repair it. Please contact support.',
      reason: identityReasonNeedsAudit,
    );
  }

  // A create of this account's own that was interrupted has left a record (or
  // half of one) with its login address. That is not a stranger to be refused
  // or linked: the create is resumed. Anything else that matches still counts.
  final ownIntent = await pendingCreateIntentTipperId(database, caller.uid);
  final records = await loadTipperRecords(database);
  final candidates = <TipperRecord>[
    for (final record in findCandidates(records.values, email))
      if (record.id != ownIntent) record,
  ];
  if (candidates.any((record) => record.needsAudit)) {
    throw FailedPreconditionError(
      'This record is waiting to be checked by an administrator. Please contact support.',
      reason: identityReasonNeedsAudit,
    );
  }
  if (candidates.length > 1) {
    throw FailedPreconditionError(
      'More than one tipper matches this account. Please contact support.',
      reason: identityReasonAmbiguous,
    );
  }
  if (candidates.length == 1) {
    return _link(context, candidates.single);
  }
  return _create(context, request);
}

/// What every step needs.
class _Context {
  const _Context({
    required this.database,
    required this.caller,
    required this.email,
    required this.admission,
    required this.clock,
    required this.checkpoint,
  });

  final RestDatabase database;
  final CallerToken caller;
  final String email;
  final Admission admission;
  final int Function() clock;
  final Checkpoint? checkpoint;

  Future<void> at(String step) async => checkpoint?.call(step);
}

/// The verified login address, or the refusal that explains why there is none.
String _verifiedEmail(CallerToken caller) {
  if (caller.isAnonymous) {
    throw PermissionDeniedError(
      'Anonymous accounts cannot be linked to a tipper.',
      reason: identityReasonNotLinked,
    );
  }
  final email = caller.email;
  if (email == null || !caller.emailVerified || normaliseEmail(email).isEmpty) {
    throw PermissionDeniedError(
      'Please verify your email address first.',
      reason: identityReasonUnverifiedEmail,
    );
  }
  return email;
}

FailedPreconditionError _claimed() => FailedPreconditionError(
  'This tipper is already linked to another account. Please contact support.',
  reason: identityReasonClaimed,
);

/// Link an existing record. No access exists until the account is claimed in
/// `/AuthIndex` (the commit), so every earlier state grants none.
Future<LinkOrCreateTipperResult> _link(
  _Context context,
  TipperRecord record,
) => withTipperLease(
  context.database,
  tipperId: record.id,
  operationId: context.admission.operationId,
  nowMs: context.clock,
  body: () async {
    final database = context.database;
    final uid = context.caller.uid;
    await finishPendingClaimMove(database, record.id, context.checkpoint);
    final authuidRef = database.ref(
      '${paths.tipperPrivatePath}/${record.id}/authuid',
    );
    final placeholderRef = database.ref(
      '${paths.placeholdersPath}/${record.id}',
    );
    final stored = (await placeholderRef.once()).value;
    final placeholder = stored is String && stored.isNotEmpty ? stored : null;

    // 1. Take the record's private `authuid`: it must be empty, already this
    //    account, or exactly the placeholder the audit recorded for it. Any
    //    other value, or an ownership that cannot be established, is claimed.
    final replaced = await replaceIf(
      authuidRef,
      value: uid,
      auditedPlaceholder: placeholder,
    );
    if (!replaced.holdsValue) {
      throw _claimed();
    }
    await context.at('link:private-authuid');

    // 2. The login address. It grants no access, so it is done before the
    //    commit: a conflict leaves nothing linked.
    try {
      await _settleLogon(context, record);
    } on ClaimMoveConflict {
      await _restoreAuthuid(authuidRef, uid, replaced.previous);
      throw _claimed();
    }
    await context.at('link:logon');

    // 3. The commit.
    final committed = await claim(
      database.ref('${paths.authIndexPath}/$uid'),
      record.id,
    );
    if (committed == ClaimOutcome.heldByOther) {
      await _restoreAuthuid(authuidRef, uid, replaced.previous);
      throw _claimed();
    }
    await context.at('link:committed');

    // 4. Refresh the profile. Access exists now and nothing below removes it.
    await _writeProfile(context, record);
    await context.at('link:profile');
    await dropFinishedCreateIntent(database, uid, record.id);
    if (placeholder != null) {
      await release(placeholderRef, placeholder);
    }
    return LinkOrCreateTipperResult(
      tipperId: record.id,
      outcome: LinkOutcome.linked,
    );
  },
);

/// Undo step 1 after a lost race, putting back what was there.
Future<void> _restoreAuthuid(
  RestDatabaseReference authuidRef,
  String uid,
  Object? previous,
) async {
  if (previous == uid) {
    return;
  }
  await authuidRef.atomicUpdate(
    (current) => current == uid ? previous : keepCurrentValue,
  );
}

/// Makes the record's login address the verified one, claiming it. Already the
/// same address: only the claim is made sure of (a claim held by someone else
/// is left to the audit rather than failing a link that is otherwise sound).
/// A different address is a contact change, so it is a journalled claim move.
Future<void> _settleLogon(_Context context, TipperRecord record) async {
  final stored = record.logon;
  final wantedKey = logonIndexKey(context.email);
  if (stored != null &&
      normaliseEmail(stored) == normaliseEmail(context.email)) {
    await claim(
      context.database.ref('${paths.logonIndexPath}/$wantedKey'),
      record.id,
    );
    return;
  }
  await performClaimMove(
    context.database,
    tipperId: record.id,
    target: ClaimMoveTarget(
      kind: ClaimKind.logon,
      toKey: wantedKey,
      toValue: context.email,
    ),
    nowMs: context.clock(),
    checkpoint: context.checkpoint,
  );
}

/// The refresh a sign-in always does: clear `isAnonymous`, stamp the time of
/// this sign-in, fill the contact email only when it is missing or invalid,
/// and follow a changed photo. The public record only gets the photo: it
/// carries no private field.
Future<void> _writeProfile(_Context context, TipperRecord record) async {
  final database = context.database;
  final stamp = stampOf(context.clock());
  final fillEmail = !isValidContactEmail(record.email);

  await database.ref('${paths.tipperPrivatePath}/${record.id}').update({
    'isAnonymous': false,
    'acctLoggedOnUTC': stamp,
    if (fillEmail) 'email': context.email,
  });

  final photo = context.caller.pictureUrl;
  if (photo != null && photo != record.fields['photoURL']) {
    await database.ref('${paths.tippersPath}/${record.id}').update({
      'photoURL': photo,
    });
  }
}

/// The account is already linked: validate (done) and refresh. A changed login
/// address is moved last, so a conflict there cannot stop the refresh.
Future<LinkOrCreateTipperResult> _refresh(
  _Context context,
  String tipperId,
) => withTipperLease(
  context.database,
  tipperId: tipperId,
  operationId: context.admission.operationId,
  nowMs: context.clock,
  body: () async {
    await finishPendingClaimMove(
      context.database,
      tipperId,
      context.checkpoint,
    );
    final records = await loadTipperRecords(context.database);
    final record = records[tipperId];
    if (record == null || record.needsAudit) {
      throw FailedPreconditionError(
        'This account needs an administrator to repair it. Please contact support.',
        reason: identityReasonNeedsAudit,
      );
    }
    await _writeProfile(context, record);
    await context.at('refresh:profile');
    await dropFinishedCreateIntent(
      context.database,
      context.caller.uid,
      tipperId,
    );
    await _dropPlaceholder(context.database, tipperId);
    final stored = record.logon;
    if (stored == null ||
        normaliseEmail(stored) != normaliseEmail(context.email)) {
      try {
        await _settleLogon(context, record);
      } on ClaimMoveConflict {
        throw _claimed();
      }
    }
    return LinkOrCreateTipperResult(
      tipperId: tipperId,
      outcome: LinkOutcome.existing,
    );
  },
);

/// Create a new record for an account nothing matched. Order: a durable
/// intent so a retry reuses the same tipper id, then the alias and login
/// claims, then the records, then the `/AuthIndex` claim as the commit, then
/// the intent is dropped. A conflict rolls back everything claimed so far.
Future<LinkOrCreateTipperResult> _create(
  _Context context,
  LinkOrCreateTipperRequest request,
) async {
  final database = context.database;
  final uid = context.caller.uid;

  await _requireCreationAllowed(database);
  final alias = request.alias?.trim();
  if (alias == null) {
    return const LinkOrCreateTipperResult.needsAlias(); // Not an error.
  }
  if (!isValidAlias(alias)) {
    throw InvalidArgumentError(
      'Please choose an alias that is not blank and is at most $maxAliasLength characters.',
      reason: identityReasonInvalidAlias,
    );
  }
  final aliasKey = aliasIndexKey(alias);
  final logonKey = logonIndexKey(context.email);
  final now = context.clock();

  final intent = await claimCreateIntent(
    database.ref('${paths.createIntentsPath}/$uid'),
    freshId: newPushId(now),
    nowMs: now,
    aliasKey: aliasKey,
    logonKey: logonKey,
  );
  final tipperId = intent.tipperId;

  return withTipperLease(
    database,
    tipperId: tipperId,
    operationId: context.admission.operationId,
    nowMs: context.clock,
    body: () async {
      await context.at('create:intent');
      await _releaseStaleClaims(context, tipperId, intent);

      final aliasRef = database.ref('${paths.aliasIndexPath}/$aliasKey');
      if (await claim(aliasRef, tipperId) == ClaimOutcome.heldByOther) {
        return _lostClaim(
          context,
          tipperId,
          FailedPreconditionError(
            'That alias is already taken. Please choose another.',
            reason: identityReasonAliasTaken,
          ),
        );
      }
      await context.at('create:alias');

      final logonRef = database.ref('${paths.logonIndexPath}/$logonKey');
      if (await claim(logonRef, tipperId) == ClaimOutcome.heldByOther) {
        return _lostClaim(context, tipperId, _claimed());
      }
      await context.at('create:logon');

      return _commitCreate(context, tipperId, alias);
    },
  );
}

/// Refuses unless the configuration allows new tippers to be created.
Future<void> _requireCreationAllowed(RestDatabase database) async {
  final allowedRef = database.ref(
    '${paths.configPathRoot}/${paths.createLinkedTipperKey}',
  );
  if ((await allowedRef.once()).value != true) {
    throw FailedPreconditionError(
      'New tippers cannot be created right now.',
      reason: identityReasonCreationDisabled,
    );
  }
}

/// A retry that changed the alias or address lets go of the old claims. The
/// intent kept naming them until now, so a crash here is finished by the next
/// retry rather than leaking them.
Future<void> _releaseStaleClaims(
  _Context context,
  String tipperId,
  CreateIntent intent,
) async {
  final database = context.database;
  for (final stale in intent.staleAliasKeys) {
    await release(database.ref('${paths.aliasIndexPath}/$stale'), tipperId);
  }
  for (final stale in intent.staleLogonKeys) {
    await release(database.ref('${paths.logonIndexPath}/$stale'), tipperId);
  }
  await trimCreateIntent(
    database.ref('${paths.createIntentsPath}/${context.caller.uid}'),
    releasedAlias: intent.staleAliasKeys,
    releasedLogon: intent.staleLogonKeys,
  );
}

/// A claim the create needed is held by someone else: the create is rolled
/// back, and [refusal] thrown, unless this account was linked meanwhile.
Future<LinkOrCreateTipperResult> _lostClaim(
  _Context context,
  String tipperId,
  FailedPreconditionError refusal,
) async {
  await _abandonCreate(context, tipperId);
  final twin = await _linkedMeanwhile(context);
  if (twin != null) {
    return twin;
  }
  throw refusal;
}

/// Writes the new records, then claims the account in `/AuthIndex` as the
/// commit, then drops the intent. A lost commit removes the records again.
Future<LinkOrCreateTipperResult> _commitCreate(
  _Context context,
  String tipperId,
  String alias,
) async {
  final database = context.database;
  final uid = context.caller.uid;
  await _writeNewRecords(context, tipperId, alias);
  await context.at('create:records');

  final committed = await claim(
    database.ref('${paths.authIndexPath}/$uid'),
    tipperId,
  );
  if (committed == ClaimOutcome.heldByOther) {
    await _abandonCreate(context, tipperId, removeRecords: true);
    throw _claimed();
  }
  await context.at('create:committed');

  await database.ref('${paths.createIntentsPath}/$uid').remove();
  return LinkOrCreateTipperResult(
    tipperId: tipperId,
    outcome: LinkOutcome.created,
  );
}

/// Writes a new record's two halves in ONE atomic update, so there is never a
/// private record without its public half (or the reverse) for a retry to trip
/// over. A retry after a completed write finds both and leaves them; a lone half
/// (damage, or state left by older code) is completed rather than refused,
/// because the id came from this account's own intent.
Future<void> _writeNewRecords(
  _Context context,
  String tipperId,
  String alias,
) async {
  final database = context.database;
  final now = context.clock();
  final privateRef = database.ref('${paths.tipperPrivatePath}/$tipperId');
  final publicRef = database.ref('${paths.tippersPath}/$tipperId');
  final existingPrivate = (await privateRef.once()).value;
  final existingPublic = (await publicRef.once()).value;

  if (existingPrivate is Map &&
      existingPrivate['authuid'] != context.caller.uid) {
    throw _claimed();
  }
  final writes = <Object?, Object?>{
    if (existingPrivate is! Map)
      '${_root(paths.tipperPrivatePath)}/$tipperId': newPrivateRecord(
        authuid: context.caller.uid,
        email: context.email,
        nowMs: now,
      ),
    if (existingPublic is! Map)
      '${_root(paths.tippersPath)}/$tipperId': newPublicRecord(
        name: alias,
        photoUrl: context.caller.pictureUrl,
      ),
  };
  if (writes.isNotEmpty) {
    await database.ref('/').update(writes);
  }
}

String _root(String path) => path.substring(1);

/// Rolls back a create that lost a race: every claim the intent names (the
/// current ones and any left by earlier attempts), optionally the records it
/// wrote, and the intent itself. Releases are owner-checked, so a key that is
/// held by someone else is not touched.
Future<void> _abandonCreate(
  _Context context,
  String tipperId, {
  bool removeRecords = false,
}) async {
  final database = context.database;
  final intentRef = database.ref(
    '${paths.createIntentsPath}/${context.caller.uid}',
  );
  final named = (await intentRef.once()).value;
  for (final key in createIntentKeys(named, 'aliasKeys')) {
    await release(database.ref('${paths.aliasIndexPath}/$key'), tipperId);
  }
  for (final key in createIntentKeys(named, 'logonKeys')) {
    await release(database.ref('${paths.logonIndexPath}/$key'), tipperId);
  }
  if (removeRecords) {
    await database.ref('${paths.tipperPrivatePath}/$tipperId').remove();
    await database.ref('${paths.tippersPath}/$tipperId').remove();
  }
  await intentRef.remove();
}

/// A link that crashed after its commit but before dropping the placeholder
/// audit entry. The record belongs to an account now, so the entry no longer
/// describes anything.
Future<void> _dropPlaceholder(RestDatabase database, String tipperId) async {
  await database.ref('${paths.placeholdersPath}/$tipperId').remove();
}

/// If this account was linked while the call was working (a double tap whose
/// twin committed first), the call has not failed: the account is linked.
/// Returns that result, or null if the account is still unlinked.
Future<LinkOrCreateTipperResult?> _linkedMeanwhile(_Context context) async {
  final resolution = await resolveCallerTipper(
    context.database,
    context.caller.uid,
  );
  if (resolution is! ResolvedCaller) {
    return null;
  }
  return LinkOrCreateTipperResult(
    tipperId: resolution.tipperId,
    outcome: LinkOutcome.existing,
  );
}
