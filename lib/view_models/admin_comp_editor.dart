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

typedef _SaveContext = ({
  CompDraft draft,
  CompDraft baseline,
  List<DAURound> baseRounds,
  DAUComp? targetComp,
  bool pendingDownload,
  bool pendingActivation,
});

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
  bool _pendingActivation = false;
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

  bool get _isCurrentlySavedActive => _isSavedActiveProvider();

  /// Whether [draft] differs from [baseline] or a saved record still awaits
  /// activation or initial fixture download.
  bool get unsaved =>
      _pendingActivation ||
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
    final next = _draft.withField(field, value);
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
      final next = _draft.withField(field, value);
      if (next != _draft) {
        _draft = next;
        notifyListeners();
      }
      return null;
    }

    final candidate = _draft.withField(field, trimmed.isEmpty ? '' : value);
    final error = trimmed.isEmpty
        ? null
        : validate(
            candidate.withFallbackCutoffs(_lastValidCutoffs),
            _collectAllGamesSync(),
          );
    if (error != null) {
      final lastValid = field == CompField.nrlRegularCompEndDate
          ? _lastValidCutoffs.nrl
          : _lastValidCutoffs.afl;
      _applyDraftWithPreview(_draft.withField(field, lastValid));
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
    _isSaving = true;
    try {
      final ctx = (
        draft: _draft,
        baseline: _baseline,
        baseRounds: _liveRounds,
        targetComp: _persistedComp,
        pendingDownload: _pendingFixtureDownload,
        pendingActivation: _pendingActivation,
      );
      notifyListeners();
      final validationError = await _validateBeforeSave(ctx);
      if (validationError != null) {
        return CompSaveOutcome.failed(validationError);
      }
      if (_isDisposed) {
        return const CompSaveOutcome.failed('Save cancelled.');
      }
      return await _executeSave(ctx);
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

  Future<CompSaveOutcome> _executeSave(_SaveContext ctx) async {
    final shouldActivate =
        ctx.pendingActivation ||
        (!ctx.baseline.isMarkedActive && ctx.draft.isMarkedActive);
    var markedActive = false;
    var activationSucceeded = false;
    Future<void> markActiveIfNeeded(String compDbKey) async {
      markedActive = true;
      if (!shouldActivate) {
        return;
      }
      await _configViewModel.setConfigCurrentDAUComp(compDbKey);
      activationSucceeded = true;
    }

    final outcome = await _adminViewModel.processAndSaveDauComp(
      baseline: ctx.baseline,
      draft: ctx.draft,
      existingComp: ctx.targetComp,
      baseRounds: ctx.baseRounds,
      onCompSaved: markActiveIfNeeded,
      forceDownload: ctx.pendingDownload,
    );
    if (outcome.success && !markedActive) {
      final targetKey = ctx.targetComp?.dbkey ?? outcome.newComp?.dbkey;
      if (targetKey != null) {
        await markActiveIfNeeded(targetKey);
      }
    }
    _applySaveOutcome(
      outcome,
      ctx,
      followUp: (
        download:
            ctx.pendingDownload ||
            ctx.targetComp == null ||
            ctx.draft.fixtureDatesChangedFrom(ctx.baseline, ctx.baseRounds),
        activate: shouldActivate,
        activated: activationSucceeded,
      ),
    );
    return outcome;
  }

  void _applySaveOutcome(
    CompSaveOutcome outcome,
    _SaveContext ctx, {
    required ({bool download, bool activate, bool activated}) followUp,
  }) {
    if (followUp.activated) {
      _pendingActivation = false;
    } else if (outcome.recordSaved && followUp.activate) {
      _pendingActivation = true;
    }
    if (!outcome.success && !outcome.recordSaved) {
      return;
    }
    _persistedComp ??= outcome.newComp;
    _baselineRounds = CompDraft.previewRounds(
      liveRounds: ctx.baseRounds,
      baselineRounds: _baselineRounds,
      baseline: ctx.baseline,
      draft: ctx.draft,
    );
    if (outcome.success) {
      _pendingFixtureDownload = false;
      _baseline = ctx.draft;
      return;
    }
    _baseline = followUp.activate && !followUp.activated
        ? ctx.draft.copyWith(isMarkedActive: false)
        : ctx.draft;
    if (followUp.download) {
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

  Future<String?> _validateBeforeSave(_SaveContext ctx) async {
    if (!CompDraft.isValidCutoffText(ctx.draft.nrlRegularCompEndDate) ||
        !CompDraft.isValidCutoffText(ctx.draft.aflRegularCompEndDate)) {
      return 'Invalid date format';
    }
    final needsDateValidation =
        ctx.targetComp != null &&
        ctx.draft.fixtureDatesChangedFrom(ctx.baseline, ctx.baseRounds);
    if (!needsDateValidation) {
      return null;
    }
    final gamesVm = _adminViewModel.gamesViewModel;
    if (gamesVm == null) {
      return 'Games are still loading. Please try saving again.';
    }
    try {
      final games = await gamesVm.getGames();
      if (gamesVm.lastLoadError != null) {
        log(
          'AdminCompEditor._validateBeforeSave() games load failed: '
          '${gamesVm.lastLoadError}',
        );
        return 'Could not load games to validate date changes. Please try again.';
      }
      _loadedGames = games;
    } catch (error, stackTrace) {
      log(
        'AdminCompEditor._validateBeforeSave() games read failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return 'Could not load games to validate date changes. Please try again.';
    }
    return _validator.validate(
      baseline: ctx.baseline,
      candidate: ctx.draft,
      baseRounds: ctx.baseRounds,
      allGames: _collectAllGamesSync(),
    );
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
    _pendingActivation = isActive;
    notifyListeners();
    return null;
  }

  /// Applies a draft start override for [roundNumber], returning an error reason
  /// without changing the draft when invalid.
  String? setRoundStart(int roundNumber, DateTime newDate) {
    _syncLiveRounds([
      for (final round in _liveRounds)
        if (round.dAUroundNumber == roundNumber) round,
    ]);
    final overrides = Map<int, DateTime?>.of(_draft.roundStartOverrides);
    overrides[roundNumber] = newDate.toUtc();
    final candidate = _draft.copyWith(roundStartOverrides: overrides);
    final error = validate(
      candidate.withFallbackCutoffs(_lastValidCutoffs),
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
    _syncLiveRounds(_liveRounds);
    _relinkPreviewSync();
    notifyListeners();
    unawaited(_refreshLoadedGames());
  }

  void _syncLiveRounds(List<DAURound> liveRounds) {
    if (_isSaving || _persistedComp == null || liveRounds.isEmpty) {
      return;
    }
    final synced = CompDraft.syncLiveRounds(
      liveRounds: liveRounds,
      baselineRounds: _baselineRounds,
      baseline: _baseline,
      draft: _draft,
    );
    _baselineRounds = synced.baselineRounds;
    _baseline = synced.baseline;
    _draft = synced.draft;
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
          final games = await gamesVm.getGames();
          if (gamesVm.lastLoadError == null) {
            _loadedGames = games;
          }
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
      cutoffs: _draft.withFallbackCutoffs(_lastValidCutoffs).parseCutoffs(),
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
