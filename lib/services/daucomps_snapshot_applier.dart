import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:daufootytipping/constants/paths.dart' as paths;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/services/daucomps_rounds_parser.dart';
import 'package:daufootytipping/services/startup_profiling.dart';

/// The comps after a `/AllDAUComps` snapshot, with the active and selected
/// comps found again among them.
class DauCompsSnapshotOutcome {
  const DauCompsSnapshotOutcome({
    required this.comps,
    required this.activeComp,
    required this.selectedComp,
    required this.compToRelink,
  });

  final List<DAUComp> comps;
  final DAUComp? activeComp;
  final DAUComp? selectedComp;

  /// The selected comp when the snapshot replaced it or changed its rounds, so
  /// its games must be linked again; otherwise null.
  final DAUComp? compToRelink;
}

/// Applies `/AllDAUComps` snapshots to the comps already loaded, keeping each
/// unchanged comp object and updating rounds in place.
class DauCompsSnapshotApplier {
  final DaucompsRoundsParser _parser = const DaucompsRoundsParser();

  const DauCompsSnapshotApplier();

  /// Applies [raw], the snapshot value (null when the path is empty), to
  /// [current], finds [active] and [selected] again among the result, and
  /// records startup profiling events around the work. Logs and rethrows a
  /// snapshot it cannot read.
  DauCompsSnapshotOutcome apply(
    Object? raw,
    List<DAUComp> current,
    DAUComp? active,
    DAUComp? selected, {
    bool firstLoad = false,
  }) {
    try {
      final Stopwatch stopwatch = Stopwatch()..start();
      StartupProfiling.instant(
        'startup.daucomps_snapshot_received',
        arguments: <String, Object?>{
          'exists': raw != null,
          'entryCount': raw is Map ? raw.length : 0,
          'payloadBytes': StartupProfiling.estimatePayloadBytes(raw) ?? -1,
          'firstLoad': firstLoad,
        },
      );
      final (comps, relinkKeys) = _merge(
        raw == null ? const {} : raw as Map,
        current,
      );
      DAUComp? findAgain(DAUComp? comp) => comp == null
          ? null
          : comps.firstWhereOrNull((c) => c.dbkey == comp.dbkey);
      final DAUComp? selectedAgain = findAgain(selected);
      stopwatch.stop();
      StartupProfiling.instant(
        'startup.daucomps_snapshot_processed',
        arguments: <String, Object?>{
          'elapsedMs': stopwatch.elapsedMilliseconds,
          'daucompsCount': comps.length,
          'firstLoad': firstLoad,
        },
      );
      return DauCompsSnapshotOutcome(
        comps: comps,
        activeComp: findAgain(active),
        selectedComp: selectedAgain,
        compToRelink: relinkKeys.contains(selectedAgain?.dbkey)
            ? selectedAgain
            : null,
      );
    } catch (e) {
      log('Error listening to ${paths.daucompsPath}: $e');
      rethrow;
    }
  }

  /// Merges [databaseValue] into [currentComps]. Returns the comps and the keys
  /// of those replaced or whose rounds changed.
  (List<DAUComp>, Set<String>) _merge(
    Map<Object?, Object?> databaseValue,
    List<DAUComp> currentComps,
  ) {
    final existing = <String, DAUComp>{
      for (final c in currentComps) ?c.dbkey: c,
    };
    final processed = <String>{};
    final relink = <String>{};

    for (final entry in databaseValue.entries) {
      final dbKey = entry.key as String;
      final json = Map<String, Object?>.from(entry.value as Map);
      processed.add(dbKey);

      // Build comparison object from DB
      final dbRounds = _parser.parseRounds(json);
      final dbComp = DAUComp.fromJson(json, dbKey, dbRounds);
      _parser.applyCutoffFilter(dbComp);

      if (existing[dbKey] case final existingComp?) {
        if (_finalFieldsChanged(existingComp, dbComp)) {
          existing[dbKey] = dbComp;
          relink.add(dbKey);
          continue;
        }

        final roundsChanged = _updateMutableAndRounds(existingComp, dbComp);
        if (roundsChanged) relink.add(dbKey);
      } else {
        existing[dbKey] = dbComp;
      }
    }

    // Remove comps not present in DB
    existing.removeWhere((dbKey, _) => !processed.contains(dbKey));

    return (existing.values.toList(), relink);
  }

  bool _finalFieldsChanged(DAUComp a, DAUComp b) {
    return a.name != b.name ||
        a.aflFixtureJsonURL != b.aflFixtureJsonURL ||
        a.nrlFixtureJsonURL != b.nrlFixtureJsonURL;
  }

  bool _updateMutableAndRounds(DAUComp target, DAUComp source) {
    bool changed = false;
    if (target.aflRegularCompEndDateUTC != source.aflRegularCompEndDateUTC) {
      target.aflRegularCompEndDateUTC = source.aflRegularCompEndDateUTC;
      changed = true;
    }
    if (target.nrlRegularCompEndDateUTC != source.nrlRegularCompEndDateUTC) {
      target.nrlRegularCompEndDateUTC = source.nrlRegularCompEndDateUTC;
      changed = true;
    }
    if (target.lastFixtureUpdateTimestampUTC !=
        source.lastFixtureUpdateTimestampUTC) {
      target.lastFixtureUpdateTimestampUTC =
          source.lastFixtureUpdateTimestampUTC;
      changed = true;
    }

    final roundsChanged = _updateRounds(target, source.daurounds);
    return changed || roundsChanged;
  }

  bool _updateRounds(DAUComp existingComp, List<DAURound> databaseRounds) {
    bool roundsChanged = false;
    final existingRoundsMap = {
      for (final r in existingComp.daurounds) r.dAUroundNumber: r,
    };
    final databaseRoundsMap = {
      for (final r in databaseRounds) r.dAUroundNumber: r,
    };

    for (final dbRound in databaseRounds) {
      final n = dbRound.dAUroundNumber;
      if (existingRoundsMap[n] case final existingRound?) {
        if (_updateSingleRound(existingRound, dbRound)) {
          roundsChanged = true;
        }
      } else {
        existingComp.daurounds.add(dbRound);
        roundsChanged = true;
      }
    }

    final toRemove = existingComp.daurounds
        .where((r) => !databaseRoundsMap.containsKey(r.dAUroundNumber))
        .toList();
    for (final r in toRemove) {
      existingComp.daurounds.remove(r);
      roundsChanged = true;
    }

    if (roundsChanged) {
      existingComp.daurounds.sort(
        (a, b) => a.dAUroundNumber.compareTo(b.dAUroundNumber),
      );
    }
    return roundsChanged;
  }

  bool _updateSingleRound(DAURound existingRound, DAURound databaseRound) {
    bool changed = false;
    if (existingRound.firstGameKickOffUTC !=
        databaseRound.firstGameKickOffUTC) {
      existingRound.firstGameKickOffUTC = databaseRound.firstGameKickOffUTC;
      changed = true;
    }
    if (existingRound.lastGameKickOffUTC != databaseRound.lastGameKickOffUTC) {
      existingRound.lastGameKickOffUTC = databaseRound.lastGameKickOffUTC;
      changed = true;
    }
    if (existingRound.adminOverrideRoundStartDate !=
        databaseRound.adminOverrideRoundStartDate) {
      existingRound.adminOverrideRoundStartDate =
          databaseRound.adminOverrideRoundStartDate;
      changed = true;
    }
    return changed;
  }
}
