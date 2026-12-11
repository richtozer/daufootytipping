import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;

// The create intent at `/CreateIntents/{uid}`: the durable note an account's
// create keeps, so a retry or a double tap makes exactly one record and no
// claim made on the account's behalf is lost.

/// The create intent for this account: the tipper id to use, and the claims an
/// earlier attempt may have made under a different alias or address, which must
/// now be released.
class CreateIntent {
  const CreateIntent({
    required this.tipperId,
    required this.staleAliasKeys,
    required this.staleLogonKeys,
  });

  final String tipperId;
  final List<String> staleAliasKeys;
  final List<String> staleLogonKeys;
}

/// The non-empty keys an intent lists under [field] (`aliasKeys` or
/// `logonKeys`), whether the database returns them as a list or as an object.
List<String> createIntentKeys(Object? intent, String field) {
  final value = intent is Map ? intent[field] : null;
  if (value is List) {
    return <String>[
      for (final key in value)
        if (key is String && key.isNotEmpty) key,
    ];
  }
  if (value is Map) {
    return <String>[
      for (final key in value.values)
        if (key is String && key.isNotEmpty) key,
    ];
  }
  return const <String>[];
}

List<String> _union(List<String> existing, String key) =>
    <String>{...existing, key}.toList()..sort();

/// Claims `/CreateIntents/{uid}` for this account, or reuses the one an earlier
/// attempt left, so a retry or a double-tap makes exactly one record.
///
/// The intent names every alias and login key that may have been claimed on
/// this account's behalf, as sets that only grow here: a retry with a different
/// alias adds its key and leaves the old one listed, so the old claim is still
/// known if the process dies before releasing it. The keys are removed again by
/// [trimCreateIntent], and only after they have been released.
Future<CreateIntent> claimCreateIntent(
  RestDatabaseReference ref, {
  required String freshId,
  required int nowMs,
  required String aliasKey,
  required String logonKey,
}) async {
  var tipperId = freshId;
  var staleAlias = <String>[];
  var staleLogon = <String>[];
  await ref.atomicUpdate((current) {
    if (current is Map && current['tipperId'] is String) {
      tipperId = current['tipperId'] as String;
      final aliasKeys = _union(
        createIntentKeys(current, 'aliasKeys'),
        aliasKey,
      );
      final logonKeys = _union(
        createIntentKeys(current, 'logonKeys'),
        logonKey,
      );
      staleAlias = <String>[
        for (final key in aliasKeys)
          if (key != aliasKey) key,
      ];
      staleLogon = <String>[
        for (final key in logonKeys)
          if (key != logonKey) key,
      ];
      if (aliasKeys.length == createIntentKeys(current, 'aliasKeys').length &&
          logonKeys.length == createIntentKeys(current, 'logonKeys').length) {
        return keepCurrentValue;
      }
      return <String, Object?>{
        ...Map<String, Object?>.from(current),
        'aliasKeys': aliasKeys,
        'logonKeys': logonKeys,
      };
    }
    tipperId = freshId;
    staleAlias = <String>[];
    staleLogon = <String>[];
    return <String, Object?>{
      'tipperId': freshId,
      'createdAtMs': nowMs,
      'aliasKeys': <String>[aliasKey],
      'logonKeys': <String>[logonKey],
    };
  });
  return CreateIntent(
    tipperId: tipperId,
    staleAliasKeys: staleAlias,
    staleLogonKeys: staleLogon,
  );
}

/// Removes keys from the intent once they have been released. Until then the
/// intent keeps naming them.
Future<void> trimCreateIntent(
  RestDatabaseReference ref, {
  required List<String> releasedAlias,
  required List<String> releasedLogon,
}) async {
  if (releasedAlias.isEmpty && releasedLogon.isEmpty) {
    return;
  }
  await ref.atomicUpdate((current) {
    if (current is! Map) {
      return keepCurrentValue;
    }
    final aliasKeys = <String>[
      for (final key in createIntentKeys(current, 'aliasKeys'))
        if (!releasedAlias.contains(key)) key,
    ];
    final logonKeys = <String>[
      for (final key in createIntentKeys(current, 'logonKeys'))
        if (!releasedLogon.contains(key)) key,
    ];
    return <String, Object?>{
      ...Map<String, Object?>.from(current),
      'aliasKeys': aliasKeys,
      'logonKeys': logonKeys,
    };
  });
}

/// A create that crashed after its commit leaves its intent behind. Once the
/// account resolves to that tipper the intent has done its job, so drop it; an
/// intent for a different tipper is not ours to touch.
Future<void> dropFinishedCreateIntent(
  RestDatabase database,
  String uid,
  String tipperId,
) async {
  await database
      .ref('${paths.createIntentsPath}/$uid')
      .atomicUpdate(
        (current) => current is Map && current['tipperId'] == tipperId
            ? null
            : keepCurrentValue,
      );
}

/// The tipper id of this account's interrupted create, if there is one.
Future<String?> pendingCreateIntentTipperId(
  RestDatabase database,
  String uid,
) async {
  final intent =
      (await database.ref('${paths.createIntentsPath}/$uid').once()).value;
  final id = intent is Map ? intent['tipperId'] : null;
  return id is String && id.isNotEmpty ? id : null;
}
