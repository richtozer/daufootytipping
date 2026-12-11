import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:daufootytipping/constants/paths.dart' as paths;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/services/daucomps_snapshot_applier.dart';
import 'package:daufootytipping/services/startup_profiling.dart';

/// Result of applying a `/AllDAUComps` snapshot to the current view model state.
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
  final DAUComp? compToRelink;
}

/// Coordinates startup profiling and snapshot application for `/AllDAUComps`
/// database events.
class DauCompsSnapshotHandler {
  const DauCompsSnapshotHandler();

  static const DauCompsSnapshotApplier _snapshotApplier =
      DauCompsSnapshotApplier();

  /// Records startup profiling events around [process], and logs and rethrows
  /// any errors encountered while handling the snapshot.
  Future<void> runWithProfiling({
    required bool exists,
    required Object? rawValue,
    required bool isFirstLoad,
    required Future<int> Function() process,
  }) async {
    try {
      final Stopwatch processingStopwatch = Stopwatch()..start();
      final int entryCount = rawValue is Map ? rawValue.length : 0;
      final int? payloadBytes = StartupProfiling.estimatePayloadBytes(rawValue);
      StartupProfiling.instant(
        'startup.daucomps_snapshot_received',
        arguments: <String, Object?>{
          'exists': exists,
          'entryCount': entryCount,
          'payloadBytes': payloadBytes ?? -1,
          'firstLoad': isFirstLoad,
        },
      );

      final daucompsCount = await process();

      processingStopwatch.stop();
      StartupProfiling.instant(
        'startup.daucomps_snapshot_processed',
        arguments: <String, Object?>{
          'elapsedMs': processingStopwatch.elapsedMilliseconds,
          'daucompsCount': daucompsCount,
          'firstLoad': isFirstLoad,
        },
      );
    } catch (e) {
      log('Error listening to ${paths.daucompsPath}: $e');
      rethrow;
    }
  }

  /// Applies [rawValue] via [DauCompsSnapshotApplier], refreshes the [activeComp]
  /// and [selectedComp] pointers, and returns the selected comp when its rounds
  /// changed so its games must be relinked.
  DauCompsSnapshotOutcome applySnapshot({
    required Object? rawValue,
    required List<DAUComp> currentComps,
    required DAUComp? activeComp,
    required DAUComp? selectedComp,
  }) {
    final databaseMap = Map<String, Object?>.from(rawValue as Map);
    final result = _snapshotApplier.apply(
      databaseValue: databaseMap,
      currentComps: currentComps,
      combinedRoundsPath: paths.combinedRoundsPath,
    );

    final refreshedActiveComp = activeComp == null
        ? null
        : result.comps.firstWhereOrNull((c) => c.dbkey == activeComp.dbkey);
    final refreshedSelectedComp = selectedComp == null
        ? null
        : result.comps.firstWhereOrNull((c) => c.dbkey == selectedComp.dbkey);

    final compToRelink =
        refreshedSelectedComp != null &&
            result.compKeysNeedingRelink.contains(refreshedSelectedComp.dbkey)
        ? refreshedSelectedComp
        : null;

    return DauCompsSnapshotOutcome(
      comps: result.comps,
      activeComp: refreshedActiveComp,
      selectedComp: refreshedSelectedComp,
      compToRelink: compToRelink,
    );
  }
}
