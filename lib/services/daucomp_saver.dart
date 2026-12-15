import 'dart:developer';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:daufootytipping/constants/paths.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/comp_draft.dart';
import 'package:daufootytipping/services/url_health_checker.dart';

export 'package:daufootytipping/services/comp_draft.dart'
    show CompDraft, CompSaveOutcome, CompSaveStatus;

/// Stages and persists comp and round attribute updates via [DauCompsRepository].
class DauCompAttributeStore {
  /// Creates a [DauCompAttributeStore] writing to [_repo].
  DauCompAttributeStore(this._repo);

  final DauCompsRepository _repo;

  /// Pending Firebase multi-path updates staged for the next [saveBatch].
  final Map<String, dynamic> updates = {};

  /// Stages an attribute update for [roundNumber] (1-based) on [dauCompDbKey].
  void updateRoundAttribute(
    String dauCompDbKey,
    int roundNumber,
    String attributeName,
    Object attributeValue,
  ) {
    log(
      'updateRoundAttribute() called for $dauCompDbKey, $roundNumber, $attributeName, $attributeValue',
    );
    updates['$daucompsPath/$dauCompDbKey/$combinedRoundsPath/${roundNumber - 1}/$attributeName'] =
        attributeValue;
  }

  /// Stages an attribute update on [dauCompDbKey].
  void updateCompAttribute(
    String dauCompDbKey,
    String attributeName,
    Object? attributeValue,
  ) {
    log(
      'updateCompAttribute() called for $dauCompDbKey, $attributeName, $attributeValue',
    );
    updates['$daucompsPath/$dauCompDbKey/$attributeName'] = attributeValue;
  }

  /// Allocates a new key and stages initial attributes for [newDAUComp].
  Future<void> newDAUComp(DAUComp newDAUComp) async {
    if (newDAUComp.dbkey != null) {
      throw 'newDAUComp() called with existing DAUComp dbkey';
    }
    log('Adding new DAUComp record');
    final key = await _repo.newCompKey(daucompsPath);
    updates['$daucompsPath/$key/$compNameKey'] = newDAUComp.name;
    updates['$daucompsPath/$key/$aflFixtureJsonURLKey'] = newDAUComp
        .aflFixtureJsonURL
        .toString();
    updates['$daucompsPath/$key/$nrlFixtureJsonURLKey'] = newDAUComp
        .nrlFixtureJsonURL
        .toString();
    newDAUComp.dbkey = key;
  }

  /// Writes all staged [updates] once [waitForReady] completes.
  Future<void> saveBatch(Future<void> waitForReady) async {
    if (updates.isEmpty) {
      log('No DAUComp updates to save');
      return;
    }
    await waitForReady;
    final batch = Map.of(updates);
    updates.clear();
    log('Saving batch of ${batch.length} DAUComp database updates');
    await _repo.update(batch);
  }
}

/// Persistence callbacks used by [DauCompSaver] to stage and commit comp and
/// round attribute updates.
class DauCompSaveStorage {
  /// Creates a [DauCompSaveStorage] callback bundle.
  const DauCompSaveStorage({
    required this.createNewComp,
    required this.saveBatch,
    required this.updateCompAttribute,
    required this.updateRoundAttribute,
  });

  /// Allocates and stages initial attributes for a newly created comp.
  final Future<void> Function(DAUComp comp) createNewComp;

  /// Persists all staged comp and round attribute updates.
  final Future<void> Function() saveBatch;

  /// Stages an attribute update on an existing comp.
  final void Function(
    String compDbKey,
    String attributeName,
    Object? attributeValue,
  )
  updateCompAttribute;

  /// Stages an attribute update on a comp's 1-based round.
  final void Function(
    String compDbKey,
    int roundNumber,
    String attributeName,
    Object attributeValue,
  )
  updateRoundAttribute;
}

/// Collaborators needed by [DauCompSaver].
class DauCompSaveContext {
  /// Creates a save context for [DauCompSaver].
  const DauCompSaveContext({
    required this.urlHealthChecker,
    required this.storage,
    required this.downloadFixtures,
  });

  /// Verifies changed fixture URLs respond before writing.
  final UrlHealthChecker urlHealthChecker;

  /// Storage callbacks used to write comp and round attributes.
  final DauCompSaveStorage storage;

  /// Downloads fixtures via the backend after saving when dates moved.
  final Future<String> Function(DAUComp comp) downloadFixtures;
}

/// Persists comp creations and edits from an immutable [CompDraft], invokes
/// [onCompSaved], and downloads fixtures when dates moved.
class DauCompSaver {
  /// Creates a [DauCompSaver] backed by [_context].
  const DauCompSaver(this._context);

  final DauCompSaveContext _context;

  /// Saves changed attributes in [draft] against [baseline] on [existingComp],
  /// or creates a new comp when [existingComp] is null.
  Future<CompSaveOutcome> processAndSave({
    required CompDraft baseline,
    required CompDraft draft,
    required DAUComp? existingComp,
    List<DAURound> baseRounds = const [],
    Future<void> Function(String compDbKey)? onCompSaved,
    bool forceDownload = false,
  }) async {
    try {
      draft.parseCutoffs();
      final aflURLActive = await _context.urlHealthChecker.isActiveIfChanged(
        Uri.parse(draft.aflFixtureJsonURL),
        previousUri: existingComp?.aflFixtureJsonURL,
      );
      final nrlURLActive = await _context.urlHealthChecker.isActiveIfChanged(
        Uri.parse(draft.nrlFixtureJsonURL),
        previousUri: existingComp?.nrlFixtureJsonURL,
      );
      log('aflURLActive = $aflURLActive, nrlURLActive = $nrlURLActive');
      if (!aflURLActive || !nrlURLActive) {
        return const CompSaveOutcome.failed(
          "One or both of the URL's are not active",
        );
      }
      if (existingComp == null) {
        return await _saveNewComp(draft, onCompSaved);
      }
      return await _saveCompEdits(
        baseline: baseline,
        draft: draft,
        existingComp: existingComp,
        baseRounds: baseRounds,
        onCompSaved: onCompSaved,
        forceDownload: forceDownload,
      );
    } catch (e) {
      log('Error in processAndSaveDauComp: $e');
      return CompSaveOutcome.failed('Failed to save DAUComp: $e');
    }
  }

  Future<CompSaveOutcome> _saveNewComp(
    CompDraft draft,
    Future<void> Function(String compDbKey)? onCompSaved,
  ) async {
    final comp = DAUComp(
      name: draft.name,
      aflFixtureJsonURL: Uri.parse(draft.aflFixtureJsonURL),
      nrlFixtureJsonURL: Uri.parse(draft.nrlFixtureJsonURL),
      daurounds: [],
    );
    await _context.storage.createNewComp(comp);
    await _context.storage.saveBatch();
    try {
      if (comp.dbkey case final compKey?) {
        await onCompSaved?.call(compKey);
      }
    } catch (e) {
      log('Error activating newly created DAUComp: $e');
      return CompSaveOutcome.failed(
        'DAUComp record saved, but activation failed: $e',
        newComp: comp,
        recordSaved: true,
      );
    }
    try {
      return CompSaveOutcome.saved(
        await _context.downloadFixtures(comp),
        newComp: comp,
      );
    } catch (e) {
      log('Error downloading fixtures after creating DAUComp: $e');
      return CompSaveOutcome.failed(
        'DAUComp record saved, but fixture download failed: '
        '${_downloadErrorDetail(e)}',
        newComp: comp,
        recordSaved: true,
      );
    }
  }

  Future<CompSaveOutcome> _saveCompEdits({
    required CompDraft baseline,
    required CompDraft draft,
    required DAUComp existingComp,
    required List<DAURound> baseRounds,
    Future<void> Function(String compDbKey)? onCompSaved,
    required bool forceDownload,
  }) async {
    final rounds = CompDraft.copyRoundBoundaries(
      baseRounds.isNotEmpty ? baseRounds : existingComp.daurounds,
    );
    final cutoffs = draft.parseCutoffs();
    final needsDownload =
        forceDownload || draft.fixtureDatesChangedFrom(baseline, rounds);
    final compDbKey = _queueCompEdits(
      baseline: baseline,
      draft: draft,
      existingComp: existingComp,
      cutoffs: cutoffs,
      baseRounds: rounds,
    );
    await _context.storage.saveBatch();
    try {
      await onCompSaved?.call(compDbKey);
    } catch (e) {
      log('Error activating saved DAUComp: $e');
      return CompSaveOutcome.failed(
        'DAUComp record saved, but activation failed: $e',
        recordSaved: true,
      );
    }
    if (!needsDownload) {
      return const CompSaveOutcome.saved('DAUComp record saved');
    }
    try {
      final fixtureMessage = await _context.downloadFixtures(existingComp);
      return CompSaveOutcome.saved('DAUComp record saved. $fixtureMessage');
    } catch (e) {
      log('Error downloading fixtures after saving DAUComp: $e');
      return CompSaveOutcome.failed(
        'DAUComp record saved, but fixture download failed: '
        '${_downloadErrorDetail(e)}',
        recordSaved: true,
      );
    }
  }

  String _queueCompEdits({
    required CompDraft baseline,
    required CompDraft draft,
    required DAUComp existingComp,
    required ({DateTime? nrl, DateTime? afl}) cutoffs,
    required List<DAURound> baseRounds,
  }) {
    final compDbKey =
        existingComp.dbkey ??
        (throw StateError('An existing comp has no database key'));
    final baseCutoffs = (
      nrl: CompDraft.tryParseCutoff(baseline.nrlRegularCompEndDate),
      afl: CompDraft.tryParseCutoff(baseline.aflRegularCompEndDate),
    );
    for (final (changed, attributeName, attributeValue)
        in <(bool, String, Object?)>[
          (draft.name != baseline.name, compNameKey, draft.name),
          (
            draft.aflFixtureJsonURL != baseline.aflFixtureJsonURL,
            aflFixtureJsonURLKey,
            draft.aflFixtureJsonURL,
          ),
          (
            draft.nrlFixtureJsonURL != baseline.nrlFixtureJsonURL,
            nrlFixtureJsonURLKey,
            draft.nrlFixtureJsonURL,
          ),
          (
            !CompDraft.sameInstant(cutoffs.nrl, baseCutoffs.nrl),
            nrlRegularCompEndDateUTCKey,
            cutoffs.nrl?.toIso8601String(),
          ),
          (
            !CompDraft.sameInstant(cutoffs.afl, baseCutoffs.afl),
            aflRegularCompEndDateUTCKey,
            cutoffs.afl?.toIso8601String(),
          ),
        ]) {
      if (changed) {
        _context.storage.updateCompAttribute(
          compDbKey,
          attributeName,
          attributeValue,
        );
      }
    }
    for (final round in baseRounds) {
      final overrideStart = draft.roundStartOverrides[round.dAUroundNumber];
      final baseOverride = baseline.roundStartOverrides[round.dAUroundNumber];
      if (overrideStart != null &&
          !round
              .roundStartDateWithOverride(overrideStart)
              .isAtSameMomentAs(
                round.roundStartDateWithOverride(baseOverride),
              )) {
        _context.storage.updateRoundAttribute(
          compDbKey,
          round.dAUroundNumber,
          adminOverrideRoundStartDateKey,
          overrideStart.toUtc().toIso8601String(),
        );
      }
    }
    return compDbKey;
  }

  static String _downloadErrorDetail(Object error) =>
      error is FirebaseFunctionsException
      ? error.message ?? error.code
      : '$error';
}
