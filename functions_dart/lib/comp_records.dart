/// Reading a comp from the database, and the keys derived from it.
library;

import 'package:dart_functions/errors.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';

/// The comp stored at [compKey], with its combined rounds. Throws
/// [NotFoundError] when there is none.
Future<DAUComp> loadComp(RestDatabase db, String compKey) async {
  final compSnapshot = await db.ref('${paths.daucompsPath}/$compKey').once();
  if (compSnapshot.value == null) {
    throw NotFoundError('DAUComp not found for key: $compKey');
  }

  final compRaw = Map<String, dynamic>.from(compSnapshot.value as Map);
  return DAUComp.fromJson(
    compRaw,
    compKey,
    _deserializeCombinedRounds(compRaw),
  );
}

/// The key of a comp loaded from the database, which always has one.
String compKeyOf(DAUComp comp) =>
    comp.dbkey ?? (throw StateError('Comp ${comp.name} has no key'));

/// The key a team is stored and looked up under: its league, then its name
/// trimmed and lower-cased.
String teamLookupKey(String league, Object? teamName) =>
    '$league-${teamName.toString().trim().toLowerCase()}';

List<DAURound> _deserializeCombinedRounds(Map<String, dynamic> compRaw) {
  final rounds = <DAURound>[];
  final rawRounds = compRaw['combinedRounds2'];
  if (rawRounds is List) {
    for (var i = 0; i < rawRounds.length; i++) {
      final roundRaw = rawRounds[i];
      if (roundRaw is Map) {
        rounds.add(
          DAURound.fromJson(Map<String, dynamic>.from(roundRaw), i + 1),
        );
      }
    }
  } else if (rawRounds is Map) {
    rawRounds.forEach((key, value) {
      if (value is Map) {
        rounds.add(
          DAURound.fromJson(
            Map<String, dynamic>.from(value),
            (int.tryParse(key.toString()) ?? 0) + 1,
          ),
        );
      }
    });
  }

  rounds.sort();
  return rounds;
}
