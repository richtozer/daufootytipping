import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';

/// Extracts zero-based round index -> raw tipper-stats map rows from either a
/// sparse Firebase list (one-based) or map snapshot value.
Map<int, Map<Object?, Object?>> parseRoundStatsRowsFromSnapshot(Object? value) {
  if (value is List) {
    return _parseListRows(value);
  }
  if (value is Map) {
    return _parseMapRows(value);
  }
  return <int, Map<Object?, Object?>>{};
}

Map<int, Map<Object?, Object?>> _parseListRows(List<Object?> value) {
  final rows = <int, Map<Object?, Object?>>{};
  for (var index = 0; index < value.length; index++) {
    final row = value[index];
    final roundIndex = index - 1;
    if (row is Map && roundIndex >= 0) {
      rows[roundIndex] = Map<Object?, Object?>.from(row);
    }
  }
  return rows;
}

Map<int, Map<Object?, Object?>> _parseMapRows(Map<Object?, Object?> value) {
  final rows = <int, Map<Object?, Object?>>{};
  for (final entry in value.entries) {
    final rawRoundKey = entry.key;
    final roundNumber = rawRoundKey is int
        ? rawRoundKey
        : int.tryParse(rawRoundKey.toString());
    final row = entry.value;
    if (roundNumber == null || row is! Map) {
      continue;
    }
    final roundIndex = roundNumber - 1;
    if (roundIndex >= 0) {
      rows[roundIndex] = Map<Object?, Object?>.from(row);
    }
  }
  return rows;
}

/// Parses a round_stats snapshot [value] into zero-based round index ->
/// tipper DB key -> [RoundStats].
Map<int, Map<String, RoundStats>> parseRoundStatsByTipperDbKey(Object? value) {
  final dbData = parseRoundStatsRowsFromSnapshot(value);
  final result = <int, Map<String, RoundStats>>{};
  for (final row in dbData.entries) {
    final roundIndex = row.key;
    final roundPoints = <String, RoundStats>{};
    for (final entry in row.value.entries) {
      roundPoints[entry.key.toString()] = RoundStats.fromJson(
        Map<String, Object?>.from(entry.value as Map<Object?, Object?>),
        fallbackRoundNumber: roundIndex + 1,
      );
    }
    result[roundIndex] = roundPoints;
  }
  return result;
}

/// Relinks persisted [roundStatsByTipperDbKey] entries to the current
/// [Tipper] instances from [tippers], dropping keys without a matching tipper.
Map<int, Map<Tipper, RoundStats>> relinkRoundStatsToCurrentTippers({
  required Map<int, Map<String, RoundStats>> roundStatsByTipperDbKey,
  required Iterable<Tipper> tippers,
}) {
  final currentTippersByDbKey = <String, Tipper>{
    for (final tipper in tippers) ?tipper.dbkey: tipper,
  };
  final relinkedStats = <int, Map<Tipper, RoundStats>>{};

  for (final roundEntry in roundStatsByTipperDbKey.entries) {
    final roundStats = <Tipper, RoundStats>{};
    for (final tipperEntry in roundEntry.value.entries) {
      final currentTipper = currentTippersByDbKey[tipperEntry.key];
      if (currentTipper != null) {
        roundStats[currentTipper] = tipperEntry.value;
      }
    }
    relinkedStats[roundEntry.key] = roundStats;
  }

  return relinkedStats;
}
