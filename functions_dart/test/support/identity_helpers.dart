import 'package:dart_functions/identity/admission.dart';
import 'package:dart_functions/identity/caller_token.dart';
import 'package:dart_functions/identity/faults.dart';
import 'package:dart_functions/identity/keys.dart';
import 'package:dart_functions/identity/operation_id.dart';
import 'package:firebase_functions/firebase_functions.dart'
    show HttpResponseException;
import 'package:test/test.dart';

/// Account identity fields for [IdentitySeed.tipper].
class SeedIdentity {
  const SeedIdentity({this.authuid, this.logon, this.email});

  final String? authuid;
  final String? logon;
  final String? email;
}

/// Index and record-presence flags for [IdentitySeed.tipper].
class SeedFlags {
  const SeedFlags({
    this.hasPublic = true,
    this.hasPrivate = true,
    this.claimAlias = true,
    this.claimLogon = true,
    this.indexAccount = false,
  });

  final bool hasPublic;
  final bool hasPrivate;
  final bool claimAlias;
  final bool claimLogon;
  final bool indexAccount;
}

/// Optional profile and placeholder fields for [IdentitySeed.tipper].
class SeedExtras {
  const SeedExtras({this.placeholder, this.photoUrl, this.comps});

  final String? placeholder;
  final String? photoUrl;
  final List<String>? comps;
}

/// Builds the database a test starts from.
class IdentitySeed {
  final Map<String, Object?> data = <String, Object?>{
    'AppConfig': {'createLinkedTipper': true},
  };

  Map<String, Object?> _root(String key) =>
      (data[key] ??= <String, Object?>{}) as Map<String, Object?>;

  /// A tipper in the shape production holds: the name, photo and competitions
  /// in the public record, the identity in the private one. By default fully
  /// audited, with the alias and login claims. [flags.indexAccount] also links
  /// [identity.authuid] in `/AuthIndex`.
  void tipper(
    String id, {
    required String name,
    SeedIdentity identity = const SeedIdentity(),
    SeedFlags flags = const SeedFlags(),
    SeedExtras extras = const SeedExtras(),
  }) {
    final authuid = identity.authuid;
    final logon = identity.logon;
    final placeholder = extras.placeholder;
    if (flags.hasPublic) {
      _root('AllTippers')[id] = <String, Object?>{
        'name': name,
        'photoURL': ?extras.photoUrl,
        'compsParticipatedIn': ?extras.comps,
      };
    }
    if (flags.hasPrivate) {
      _root('TipperPrivate')[id] = <String, Object?>{
        'authuid': ?authuid,
        'logon': ?logon,
        'email': ?identity.email,
        'tipperRole': 'tipper',
        'isAnonymous': false,
        'acctCreatedUTC': '2025-02-01 03:04:05.000Z',
      };
    }
    if (flags.claimAlias) {
      _root('AliasIndex')[aliasIndexKey(name)] = id;
    }
    if (flags.claimLogon && logon != null && flags.hasPrivate) {
      _root('LogonIndex')[logonIndexKey(logon)] = id;
    }
    if (flags.indexAccount && authuid != null) {
      _root('AuthIndex')[authuid] = id;
    }
    if (placeholder != null) {
      _root('Placeholders')[id] = placeholder;
    }
  }
}

CallerToken callerToken(
  String uid,
  String? email, {
  bool verified = true,
  String provider = 'password',
  String? picture,
}) => CallerToken(
  uid: uid,
  email: email,
  emailVerified: verified,
  signInProvider: provider,
  pictureUrl: picture,
);

Admission admissionFor() => Admission(operationId: newOperationId());

/// A checkpoint that makes the operation "crash" right after [step].
Checkpoint crashAfter(String step) =>
    (reached) async => reached == step ? throw SimulatedCrash(step) : null;

String? reasonOf(Object error) {
  if (error is! HttpResponseException) {
    return null;
  }
  final details = error.details;
  return details == null || details.isEmpty
      ? null
      : details.first['reason'] as String?;
}

/// Matches a refusal with this reason.
Matcher refusedAs(String reason) => throwsA(
  predicate<Object>(
    (error) => reasonOf(error) == reason,
    'refused with reason $reason',
  ),
);

Map<String, Object?> rowAt(Map<String, Object?> root, String node, String id) {
  final value = (root[node] as Map?)?[id];
  return value is Map ? Map<String, Object?>.from(value) : <String, Object?>{};
}
