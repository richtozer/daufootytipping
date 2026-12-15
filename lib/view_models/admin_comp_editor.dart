import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/services/admin_function_endpoints.dart';
import 'package:daufootytipping/services/comp_draft.dart';
import 'package:daufootytipping/services/comp_draft_validator.dart';
import 'package:daufootytipping/services/rounds_linking_service.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:flutter/foundation.dart';

export 'package:daufootytipping/services/comp_draft.dart'
    show AdminUpdateStepSelection, CompField;

/// Creates an admin-scoped [DAUCompsViewModel] wired to [configViewModel].
@visibleForTesting
DAUCompsViewModel createAdminDauCompsViewModel({
  required String? compKey,
  required ConfigViewModel configViewModel,
  bool skipInit = false,
  String? cloudFunctionsBaseURLOverride,
}) {
  return DAUCompsViewModel(
    compKey,
    true,
    skipInit: skipInit,
    endpoints: AdminFunctionEndpoints(
      baseURLOverride: cloudFunctionsBaseURLOverride,
      baseURLProvider: () => configViewModel.cloudFunctionsBaseURL,
      rescoreURLProvider: () => configViewModel.adminScoringRescoreURL,
      rescoreURLLoader: configViewModel.loadAdminScoringRescoreURL,
      checkFixtureUrlURLProvider: () => configViewModel.adminCheckFixtureUrlURL,
      checkFixtureUrlURLLoader: configViewModel.loadAdminCheckFixtureUrlURL,
    ),
  );
}

/// Owns the admin comp edit state: immutable baseline and draft, single-pass
/// validation, draft round-link preview, save/retry orchestration, and updates.
class AdminCompEditor extends ChangeNotifier {
  /// Creates an [AdminCompEditor] for editing [comp] (or a new comp when null).
  AdminCompEditor({
    required DAUComp? comp,
    required ConfigViewModel configViewModel,
    required bool Function() isSavedActive,
    DAUCompsViewModel? adminViewModel,
  }) : _existingComp = comp,
       _persistedComp = comp,
       _configViewModel = configViewModel,
       _isSavedActiveProvider = isSavedActive,
       _validator = const CompDraftValidator(),
       _ownsAdminViewModel = adminViewModel == null,
       _adminViewModel =
           adminViewModel ??
           createAdminDauCompsViewModel(
             compKey: comp?.dbkey,
             configViewModel: configViewModel,
           ),
       _baseline = CompDraft.fromComp(comp, isSavedActive: isSavedActive()),
       _draft = CompDraft.fromComp(comp, isSavedActive: isSavedActive()),
       _baselineRounds = CompDraft.copyRoundBoundaries(
         comp?.daurounds ?? const [],
       ),
       _lastValidCutoffs = (
         nrl: CompDraft.formatEndDate(comp?.nrlRegularCompEndDateUTC),
         afl: CompDraft.formatEndDate(comp?.aflRegularCompEndDateUTC),
       ) {
    _relinkPreviewSync();
    _adminViewModel.addListener(_onAdminViewModelUpdated);
    unawaited(
      _adminViewModel.otherViewModelsLoadComplete.then(
        (_) => _onAdminViewModelUpdated(),
      ),
    );
    unawaited(_refreshLoadedGames());
  }

  final DAUComp? _existingComp;
  DAUComp? _persistedComp;
  final ConfigViewModel _configViewModel;
  final bool Function() _isSavedActiveProvider;
  bool _activatedBySave = false;
  final CompDraftValidator _validator;
  final bool _ownsAdminViewModel;
  final DAUCompsViewModel _adminViewModel;

  CompDraft _baseline;
  CompDraft _draft;
  List<DAURound> _baselineRounds;
  ({String nrl, String afl}) _lastValidCutoffs;

  List<DAURound> _draftRounds = const [];
  List<Game> _unassignedGames = const [];
  List<SplitRoundGame> _splitRoundGames = const [];
  List<Game> _loadedGames = const [];
  bool _isDisposed = false;
  bool _isSaving = false;
  bool _isRunningUpdates = false;
  bool _pendingFixtureDownload = false;
  bool _isLoadingGames = false;
  bool _reloadGamesPending = false;

  /// Saved comp state when editing (or last committed save) began.
  CompDraft get baseline => _baseline;

  /// Current immutable draft of form and round edits.
  CompDraft get draft => _draft;

  /// Whether this session started as a brand-new competition.
  bool get isNewComp => _existingComp == null;

  bool get _isCurrentlySavedActive =>
      _activatedBySave || _isSavedActiveProvider();

  /// Whether [draft] differs from [baseline] or a saved record still awaits
  /// initial fixture download.
  bool get unsaved =>
      _pendingFixtureDownload ||
      _draft.hasChangesFrom(_baseline, _baselineRounds);

  /// Whether a save action is allowed for the current draft.
  bool get canSave {
    if (busy || !unsaved) {
      return false;
    }
    if (isNewComp && _persistedComp == null) {
      return _draft.name.isNotEmpty &&
          _draft.aflFixtureJsonURL.isNotEmpty &&
          _draft.nrlFixtureJsonURL.isNotEmpty;
    }
    return true;
  }

  /// Whether navigation back can proceed immediately without warning or waiting.
  bool get canPop => !busy && !unsaved;

  /// Whether save, manual updates, or background fixture work is active.
  bool get busy => _isSaving || _isRunningUpdates || isDownloading;

  /// Whether manual admin repair updates are currently running.
  bool get isRunningUpdates => _isRunningUpdates;

  /// Whether the backing admin view models have finished initial loading for an
  /// existing comp.
  bool get ready =>
      _existingComp != null && _adminViewModel.gamesViewModel != null;

  /// Whether a fixture download is currently running.
  bool get isDownloading => _adminViewModel.isDownloading;

  /// Copied comp rounds with draft start overrides and linked games applied.
  List<DAURound> get draftRounds => List.unmodifiable(_draftRounds);

  /// Games outside all draft rounds and before their league cutoff.
  List<Game> get unassignedGames => List.unmodifiable(_unassignedGames);

  /// Unstarted games whose home fixture round lies in a different DAU round.
  List<SplitRoundGame> get splitRoundGames =>
      List.unmodifiable(_splitRoundGames);

  List<DAURound> get _liveRounds => CompDraft.copyRoundBoundaries(
    _adminViewModel.selectedDAUComp?.daurounds ??
        _persistedComp?.daurounds ??
        const [],
  );

  /// Updates [field] in [draft], returning an error reason if a cutoff edit is
  /// rejected and restoring the cutoff field to its last valid value.
  String? updateField(CompField field, String value) {
    if (field == CompField.nrlRegularCompEndDate ||
        field == CompField.aflRegularCompEndDate) {
      return _updateCutoffField(field, value);
    }
    final next = _withField(field, value);
    if (next == _draft) {
      return null;
    }
    _draft = next;
    notifyListeners();
    return null;
  }

  String? _updateCutoffField(CompField field, String value) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty && !CompDraft.isValidCutoffText(trimmed)) {
      final next = _withField(field, value);
      if (next != _draft) {
        _draft = next;
        notifyListeners();
      }
      return null;
    }

    final candidate = _withField(field, trimmed.isEmpty ? '' : value);
    final error = trimmed.isEmpty
        ? null
        : validate(_withValidCutoffs(candidate), _collectAllGamesSync());
    if (error != null) {
      final lastValid = field == CompField.nrlRegularCompEndDate
          ? _lastValidCutoffs.nrl
          : _lastValidCutoffs.afl;
      _applyDraftWithPreview(_withField(field, lastValid));
      return error;
    }

    _lastValidCutoffs = field == CompField.nrlRegularCompEndDate
        ? (nrl: candidate.nrlRegularCompEndDate, afl: _lastValidCutoffs.afl)
        : (nrl: _lastValidCutoffs.nrl, afl: candidate.aflRegularCompEndDate);
    _applyDraftWithPreview(candidate);
    return null;
  }

  /// Validates, checks fixture links, saves, marks active if selected, and
  /// downloads fixtures when dates moved.
  Future<CompSaveOutcome> save() async {
    if (busy) {
      return const CompSaveOutcome.failed(
        'Another operation is already in progress.',
      );
    }
    final savingDraft = _draft;
    final savingBaseline = _baseline;
    final savingBaseRounds = _liveRounds;
    final targetComp = _persistedComp;
    final wasPendingDownload = _pendingFixtureDownload;

    _isSaving = true;
    notifyListeners();
    try {
      return await _executeSave(
        savingDraft: savingDraft,
        savingBaseline: savingBaseline,
        savingBaseRounds: savingBaseRounds,
        targetComp: targetComp,
        wasPendingDownload: wasPendingDownload,
      );
    } on Exception catch (e) {
      log('AdminCompEditor.save() failed unexpectedly: $e');
      return const CompSaveOutcome.unexpectedError();
    } finally {
      _isSaving = false;
      if (!_isDisposed) {
        notifyListeners();
      }
    }
  }

  Future<CompSaveOutcome> _executeSave({
    required CompDraft savingDraft,
    required CompDraft savingBaseline,
    required List<DAURound> savingBaseRounds,
    required DAUComp? targetComp,
    required bool wasPendingDownload,
  }) async {
    final validationError = await _validateBeforeSave(
      draft: savingDraft,
      baseline: savingBaseline,
      baseRounds: savingBaseRounds,
      targetComp: targetComp,
    );
    if (validationError != null) {
      return CompSaveOutcome.failed(validationError);
    }
    if (_isDisposed) {
      return const CompSaveOutcome.failed('Save cancelled.');
    }
    var markedActive = false;
    Future<void> markActiveIfNeeded(String compDbKey) async {
      markedActive = true;
      if (!savingDraft.isMarkedActive || _isCurrentlySavedActive) {
        return;
      }
      await _configViewModel.setConfigCurrentDAUComp(compDbKey);
      _activatedBySave = true;
    }

    final outcome = await _adminViewModel.processAndSaveDauComp(
      baseline: savingBaseline,
      draft: savingDraft,
      existingComp: targetComp,
      baseRounds: savingBaseRounds,
      onCompSaved: markActiveIfNeeded,
      forceDownload: wasPendingDownload,
    );
    if (outcome.success && !markedActive) {
      final targetKey = targetComp?.dbkey ?? outcome.newComp?.dbkey;
      if (targetKey != null) {
        await markActiveIfNeeded(targetKey);
      }
    }
    final needsDownloadAfterSave =
        wasPendingDownload ||
        targetComp == null ||
        savingDraft.fixtureDatesChangedFrom(savingBaseline, savingBaseRounds);
    _applySaveOutcome(
      outcome: outcome,
      savingDraft: savingDraft,
      savingBaseRounds: savingBaseRounds,
      needsDownloadAfterSave: needsDownloadAfterSave,
    );
    return outcome;
  }

  void _applySaveOutcome({
    required CompSaveOutcome outcome,
    required CompDraft savingDraft,
    required List<DAURound> savingBaseRounds,
    required bool needsDownloadAfterSave,
  }) {
    if (outcome.success) {
      _persistedComp ??= outcome.newComp;
      _pendingFixtureDownload = false;
      _baseline = savingDraft;
      _baselineRounds = CompDraft.copyRoundBoundaries(savingBaseRounds);
      return;
    }
    if (!outcome.recordSaved) {
      return;
    }
    _persistedComp ??= outcome.newComp;
    _baseline = savingDraft.copyWith(isMarkedActive: _isCurrentlySavedActive);
    _baselineRounds = CompDraft.copyRoundBoundaries(savingBaseRounds);
    if (needsDownloadAfterSave) {
      _pendingFixtureDownload = true;
    }
  }

  /// Runs selected manual repair [steps] on the existing comp, reporting step
  /// labels to [onStatus].
  Future<String?> runUpdates(
    AdminUpdateStepSelection steps, {
    ValueChanged<String>? onStatus,
  }) async {
    final comp = _existingComp;
    if (comp == null) {
      throw StateError('No existing comp to run updates on.');
    }
    if (busy) {
      throw StateError('An update or save is already in progress.');
    }
    if (!ready) {
      throw StateError('Admin view models are still loading.');
    }
    _isRunningUpdates = true;
    notifyListeners();
    try {
      String? fixtureResult;
      if (steps.downloadFixtures) {
        log('runAdminUpdates: starting fixture download step.');
        onStatus?.call('Downloading fixtures...');
        fixtureResult = await _adminViewModel.getNetworkFixtureData(comp);
        log('runAdminUpdates: fixture download step completed: $fixtureResult');
      }
      if (!steps.recalculateScoring) {
        return fixtureResult;
      }
      // A backend fixture download rescores as it goes.
      if (steps.downloadFixtures) {
        log(
          'runAdminUpdates: skipping UI scoring step because backend fixture download already triggered scoring.',
        );
        return fixtureResult;
      }
      log('runAdminUpdates: starting backend scoring update step.');
      if (!_isDisposed) {
        onStatus?.call('Updating scores...');
      }
      final scoringResult = await _adminViewModel.rescoreWithBackend(comp);
      log('runAdminUpdates: backend scoring update step completed.');
      return scoringResult;
    } finally {
      _isRunningUpdates = false;
      if (!_isDisposed) {
        notifyListeners();
      }
    }
  }

  Future<String?> _validateBeforeSave({
    required CompDraft draft,
    required CompDraft baseline,
    required List<DAURound> baseRounds,
    required DAUComp? targetComp,
  }) async {
    if (!CompDraft.isValidCutoffText(draft.nrlRegularCompEndDate) ||
        !CompDraft.isValidCutoffText(draft.aflRegularCompEndDate)) {
      return 'Invalid date format';
    }
    final needsDateValidation =
        targetComp != null &&
        draft.fixtureDatesChangedFrom(baseline, baseRounds);
    if (!needsDateValidation) {
      return null;
    }
    final gamesVm = _adminViewModel.gamesViewModel;
    if (gamesVm == null) {
      return 'Games are still loading. Please try saving again.';
    }
    try {
      _loadedGames = await gamesVm.getGames();
    } catch (error, stackTrace) {
      log(
        'AdminCompEditor._validateBeforeSave() games read failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return 'Could not load games to validate date changes. Please try again.';
    }
    return _validator.validate(
      baseline: baseline,
      candidate: draft,
      baseRounds: baseRounds,
      allGames: _collectAllGamesSync(),
    );
  }

  CompDraft _withValidCutoffs(CompDraft candidate) => candidate.copyWith(
    regularCompEndDates: (
      nrl: CompDraft.isValidCutoffText(candidate.nrlRegularCompEndDate)
          ? candidate.nrlRegularCompEndDate
          : _lastValidCutoffs.nrl,
      afl: CompDraft.isValidCutoffText(candidate.aflRegularCompEndDate)
          ? candidate.aflRegularCompEndDate
          : _lastValidCutoffs.afl,
    ),
  );

  CompDraft _withField(CompField field, String value) {
    return switch (field) {
      CompField.name => _draft.copyWith(name: value),
      CompField.aflFixtureJsonURL => _draft.copyWith(aflFixtureJsonURL: value),
      CompField.nrlFixtureJsonURL => _draft.copyWith(nrlFixtureJsonURL: value),
      CompField.nrlRegularCompEndDate => _draft.copyWith(
        regularCompEndDates: (nrl: value, afl: _draft.aflRegularCompEndDate),
      ),
      CompField.aflRegularCompEndDate => _draft.copyWith(
        regularCompEndDates: (nrl: _draft.nrlRegularCompEndDate, afl: value),
      ),
    };
  }

  void _applyDraftWithPreview(CompDraft next) {
    _draft = next;
    _relinkPreviewSync();
    notifyListeners();
  }

  /// Toggles whether this comp is marked active, refusing to turn off the
  /// currently active saved comp.
  String? setActive(bool isActive) {
    if (!isActive && _isCurrentlySavedActive) {
      return 'You cannot turn off the active comp. Instead, edit another comp to be active.';
    }
    if (_draft.isMarkedActive == isActive) {
      return null;
    }
    _draft = _draft.copyWith(isMarkedActive: isActive);
    notifyListeners();
    return null;
  }

  /// Applies a draft start override for [roundNumber], returning an error reason
  /// without changing the draft when invalid.
  String? setRoundStart(int roundNumber, DateTime newDate) {
    final overrides = Map<int, DateTime?>.of(_draft.roundStartOverrides);
    overrides[roundNumber] = newDate.toUtc();
    final candidate = _draft.copyWith(roundStartOverrides: overrides);
    final error = validate(
      _withValidCutoffs(candidate),
      _collectAllGamesSync(),
    );
    if (error != null) {
      return error;
    }
    _applyDraftWithPreview(candidate);
    return null;
  }

  /// Single validation pass over [candidate] cutoffs and round starts against
  /// [allGames]. Returns a user-facing error message or `null`.
  String? validate(CompDraft candidate, List<Game> allGames) =>
      _validator.validate(
        baseline: _baseline,
        candidate: candidate,
        baseRounds: _liveRounds,
        allGames: allGames,
      );

  void _onAdminViewModelUpdated() {
    if (_isDisposed) {
      return;
    }
    _syncInitialBaselineRounds(_liveRounds);
    _relinkPreviewSync();
    notifyListeners();
    unawaited(_refreshLoadedGames());
  }

  void _syncInitialBaselineRounds(List<DAURound> liveRounds) {
    if (_baselineRounds.isNotEmpty ||
        _persistedComp == null ||
        liveRounds.isEmpty) {
      return;
    }
    _baselineRounds = CompDraft.copyRoundBoundaries(liveRounds);
    _baseline = _baseline.withMissingRoundOverrides(_baselineRounds);
    _draft = _draft.withMissingRoundOverrides(_baselineRounds);
  }

  Future<void> _refreshLoadedGames() async {
    if (_isLoadingGames) {
      _reloadGamesPending = true;
      return;
    }
    _isLoadingGames = true;
    try {
      do {
        _reloadGamesPending = false;
        final gamesVm = _adminViewModel.gamesViewModel;
        if (gamesVm == null) {
          continue;
        }
        try {
          _loadedGames = await gamesVm.getGames();
        } catch (error, stackTrace) {
          log(
            'AdminCompEditor._refreshLoadedGames() skipping games read: $error',
            error: error,
            stackTrace: stackTrace,
          );
        }
        if (_isDisposed) {
          return;
        }
        _relinkPreviewSync();
        notifyListeners();
      } while (_reloadGamesPending && !_isDisposed);
    } finally {
      _isLoadingGames = false;
    }
  }

  void _relinkPreviewSync() {
    final preview = _validator.linkPreview(
      rounds: CompDraft.previewRounds(
        liveRounds: _liveRounds,
        baselineRounds: _baselineRounds,
        baseline: _baseline,
        draft: _draft,
      ),
      draft: _draft,
      existingComp: _persistedComp,
      cutoffs: _withValidCutoffs(_draft).parseCutoffs(),
      allGames: _collectAllGamesSync(),
    );
    _draftRounds = preview.draftRounds;
    _unassignedGames = preview.unassignedGames;
    _splitRoundGames = preview.splitRoundGames;
  }

  List<Game> _collectAllGamesSync() {
    final rounds =
        _adminViewModel.selectedDAUComp?.daurounds ??
        _persistedComp?.daurounds ??
        const <DAURound>[];
    return CompDraftValidator.uniqueGames([
      _loadedGames,
      for (final round in rounds) round.games,
      ...?_persistedComp?.daurounds.map((round) => round.games),
      _adminViewModel.unassignedGames,
    ]);
  }

  @override
  void dispose() {
    _isDisposed = true;
    _adminViewModel.removeListener(_onAdminViewModelUpdated);
    if (_ownsAdminViewModel) {
      _adminViewModel.dispose();
    }
    super.dispose();
  }
}
