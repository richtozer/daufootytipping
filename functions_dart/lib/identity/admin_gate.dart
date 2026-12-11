import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/caller.dart';
import 'package:dart_functions/identity/caller_token.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/identity_reasons.dart';

/// Refuses anyone who is not an administrator.
///
/// An administrator is the tipper whose `/AuthIndex` entry names them and whose
/// private record names them back and says `admin` (see [resolveCallerTipper]):
/// the same test the R2 database rules apply, so what the rules let an
/// administrator do and what the functions let them do cannot come apart. A role
/// changed by `admin-update-tipper` takes effect at once, in both places. Nothing
/// is read from public data, and an unreadable or half-written record grants
/// nothing: a failed read refuses the call.
Future<void> requireAdmin(RestDatabase database, CallerToken caller) async {
  if (caller.isAnonymous) {
    throw _notAdmin();
  }
  await requireAdministratorUid(
    (path) async => (await database.ref(path).once()).value,
    caller.uid,
  );
}

/// Refuses a caller who is not an administrator. A test supplies its own.
typedef AdministratorCheck = Future<void> Function(String authUid);

/// The administrator check against [db], by the same test as the identity
/// callables and the R2 database rules: the caller's `/AuthIndex` entry and
/// private record must name each other and say `admin`. Nothing in public data
/// counts, and a failed read refuses the call.
AdministratorCheck requireAdministratorIn(RestDatabase db) =>
    (authUid) => requireAdministratorUid(
      (path) async => (await db.ref(path).once()).value,
      authUid,
    );

/// [requireAdmin] over any way of reading a value: [read] gives the value at a
/// path.
Future<void> requireAdministratorUid(ReadValue read, String uid) async {
  final resolution = await resolveCallerTipperFrom(read, uid);
  if (resolution is! ResolvedCaller || !resolution.isAdmin) {
    throw _notAdmin();
  }
}

PermissionDeniedError _notAdmin() => PermissionDeniedError(
  'Only an administrator can do that.',
  reason: identityReasonNotAdmin,
);
