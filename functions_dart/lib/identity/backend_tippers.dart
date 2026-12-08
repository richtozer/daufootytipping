import 'package:dart_functions/errors.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';

/// Joins a tipper's public record with its private record into one map, which
/// is what the backend's readers were written for.
///
/// The identity fields come from the private record alone; the public record
/// gives the rest. A private record with no public record is never read,
/// because the loaders start from the public list.
Map<String, Object?> mergeTipperRecords(
  Map<Object?, Object?> publicRecord,
  Object? privateRecord,
) => <String, Object?>{
  for (final entry in publicRecord.entries)
    if (!tipperPrivateFieldNames.contains(entry.key.toString()))
      entry.key.toString(): entry.value,
  if (privateRecord is Map<Object?, Object?>)
    for (final field in tipperPrivateFieldNames)
      if (privateRecord.containsKey(field)) field: privateRecord[field],
};

/// Builds the backend's view of a tipper from a record in either shape.
///
/// Scoring and the app-badge count read `isAnonymous`, `name` and
/// `compsParticipatedIn`. The other identity fields ride along because
/// [Tipper] requires them; nothing here uses them to make a decision.
Tipper backendTipperFromRecord(String tipperId, Map<String, Object?> record) {
  final identity = TipperPrivate.fromJson(record);
  final name = record['name'];
  final photoUrl = record['photoURL'];
  return Tipper(
    dbkey: tipperId,
    authuid: identity.authuid ?? '',
    email: identity.email,
    logon: identity.logon,
    name: name is String ? name : tipperId,
    tipperRole: identity.tipperRole,
    photoURL: photoUrl is String ? photoUrl : null,
    compsPaidFor: _paidComps(record['compsParticipatedIn']),
    acctCreatedUTC: identity.acctCreatedUTC,
    acctLoggedOnUTC: identity.acctLoggedOnUTC,
    isAnonymous: identity.isAnonymous,
  );
}

// The REST client, Admin SDK and emulator handles share only
// `ref(path).once()` returning a snapshot with `value`, and no common type.
// ignore: assay/avoid_dynamic
Future<Object?> _readValue(dynamic db, String path) async {
  // Those three calls are all the handles have in common (see above).
  // ignore: avoid_dynamic_calls
  return (await db.ref(path).once()).value;
}

/// Every tipper, public record joined with private record where one exists.
///
/// [db] is whichever handle the scoring command opened (the REST client, the
/// Admin SDK or the standalone emulator client). They share only
/// `ref(path).once()` returning a snapshot with `value`, hence `dynamic`.
Future<List<Tipper>> loadBackendTippers(Object? db) async {
  final publicValue = await _readValue(db, paths.tippersPath);
  if (publicValue is! Map<Object?, Object?>) {
    return <Tipper>[];
  }
  final privateValue = await _readValue(db, paths.tipperPrivatePath);
  final privateRecords = privateValue is Map<Object?, Object?>
      ? privateValue
      : const <Object?, Object?>{};

  final tippers = <Tipper>[];
  for (final entry in publicValue.entries) {
    final publicRecord = entry.value;
    if (publicRecord is! Map<Object?, Object?>) {
      continue;
    }
    final tipperId = entry.key.toString();
    tippers.add(
      backendTipperFromRecord(
        tipperId,
        mergeTipperRecords(publicRecord, privateRecords[entry.key]),
      ),
    );
  }
  return tippers;
}

/// One tipper, or [NotFoundError] when there is no public record for the id.
Future<Tipper> loadBackendTipper(Object? db, String tipperId) async {
  final publicValue = await _readValue(db, '${paths.tippersPath}/$tipperId');
  if (publicValue is! Map<Object?, Object?>) {
    throw NotFoundError('Tipper not found for key: $tipperId');
  }
  final privateValue = await _readValue(
    db,
    '${paths.tipperPrivatePath}/$tipperId',
  );
  return backendTipperFromRecord(
    tipperId,
    mergeTipperRecords(publicValue, privateValue),
  );
}

/// The comps a tipper has paid for. Scoring only compares comp keys, so each is
/// a bare [DAUComp] carrying just its key.
List<DAUComp> _paidComps(Object? compsParticipatedIn) {
  final Iterable<Object?> rawCompKeys;
  if (compsParticipatedIn is List<Object?>) {
    rawCompKeys = compsParticipatedIn;
  } else if (compsParticipatedIn is Map<Object?, Object?>) {
    rawCompKeys = compsParticipatedIn.values;
  } else {
    return const <DAUComp>[];
  }

  final comps = <DAUComp>[];
  for (final rawCompKey in rawCompKeys) {
    final compKey = rawCompKey.toString().trim();
    if (compKey.isEmpty) {
      continue;
    }
    comps.add(
      DAUComp(
        dbkey: compKey,
        name: compKey,
        aflFixtureJsonURL: Uri.parse(
          'https://example.invalid/afl-fixtures.json',
        ),
        nrlFixtureJsonURL: Uri.parse(
          'https://example.invalid/nrl-fixtures.json',
        ),
        daurounds: const [],
      ),
    );
  }
  return comps;
}
