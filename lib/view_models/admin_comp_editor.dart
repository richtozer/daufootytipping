import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/services/admin_function_endpoints.dart';
import 'package:daufootytipping/services/comp_draft_validator.dart';
import 'package:daufootytipping/services/daucomp_round_linker.dart';
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/services/rounds_linking_service.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:flutter/foundation.dart';

/// Editable text fields managed by [AdminCompEditor].
enum CompField {
  /// Comp display name.
  name,

  /// AFL fixture JSON URL text.
  aflFixtureJsonURL,

  /// NRL fixture JSON URL text.
  nrlFixtureJsonURL,

  /// NRL regular season cutoff (`yyyy-MM-dd` or empty).
  nrlRegularCompEndDate,

  /// AFL regular season cutoff (`yyyy-MM-dd` or empty).
  aflRegularCompEndDate,
}

/// Repair actions an admin can choose to run for an existing comp.
class AdminUpdateStepSelection {
  /// Whether to fetch the latest fixture scores from the backend.
  final bool downloadFixtures;

  /// Whether to recalculate scoring, leaderboards, and game averages.
  final bool recalculateScoring;

  /// Creates a manual update step selection.
  const AdminUpdateStepSelection({
    required this.downloadFixtures,
    required this.recalculateScoring,
  });

  /// Whether at least one repair step was selected.
  bool get hasAnyStep => downloadFixtures || recalculateScoring;
}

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
/// validation, draft round-link preview, and the admin view model lifecycle.
class AdminCompEditor extends ChangeNotifier {
  /// Creates an [AdminCompEditor] for editing [comp] (or a new comp when null).
  AdminCompEditor({
    required DAUComp? comp,
    required ConfigViewModel configViewModel,
    required bool isSavedActive,
    DAUCompsViewModel? adminViewModel,
  }) : _existingComp = comp,
       _configViewModel = configViewModel,
       _isSavedActive = isSavedActive,
       _roundLinker = const DauCompRoundLinker(),
       _validator = const CompDraftValidator(),
       _ownsAdminViewModel = adminViewModel == null,
       _adminViewModel =
           adminViewModel ??
           createAdminDauCompsViewModel(
             compKey: comp?.dbkey,
             configViewModel: configViewModel,
           ),
       _baseline = CompDraft.fromComp(comp, isSavedActive: isSavedActive),
       _draft = CompDraft.fromComp(comp, isSavedActive: isSavedActive),
       _lastValidNrlEndDate = CompDraft.formatEndDate(
         comp?.nrlRegularCompEndDateUTC,
       ),
       _lastValidAflEndDate = CompDraft.formatEndDate(
         comp?.aflRegularCompEndDateUTC,
       ) {
    _relinkPreviewSync();
    _adminViewModel.addListener(_onAdminViewModelChanged);
    unawaited(
      _adminViewModel.otherViewModelsLoadComplete.then(
        (_) => _onAdminViewModelsLoaded(),
      ),
    );
    unawaited(_refreshLoadedGames());
  }

  final DAUComp? _existingComp;
  final ConfigViewModel _configViewModel;
  bool _isSavedActive;
  final DauCompRoundLinker _roundLinker;
  final CompDraftValidator _validator;
  final bool _ownsAdminViewModel;
  final DAUCompsViewModel _adminViewModel;

  CompDraft _baseline;
  CompDraft _draft;
  String _lastValidNrlEndDate;
  String _lastValidAflEndDate;

  List<DAURound> _draftRounds = const [];
  List<Game> _unassignedGames = const [];
  List<SplitRoundGame> _splitRoundGames = const [];
  List<Game> _loadedGames = const [];
  bool _isDisposed = false;
  bool _isSaving = false;
  bool _isRunningUpdates = false;
  bool _isLoadingGames = false;
  bool _reloadGamesPending = false;

  /// Saved comp state when editing began.
  CompDraft get baseline => _baseline;

  /// Current immutable draft of form and round edits.
  CompDraft get draft => _draft;

  /// Whether this editor is creating a brand-new competition.
  bool get isNewComp => _existingComp == null;

  /// Whether [draft] differs from [baseline].
  bool get unsaved =>
      _draft.name != _baseline.name ||
      _draft.aflFixtureJsonURL != _baseline.aflFixtureJsonURL ||
      _draft.nrlFixtureJsonURL != _baseline.nrlFixtureJsonURL ||
      _draft.nrlRegularCompEndDate != _baseline.nrlRegularCompEndDate ||
      _draft.aflRegularCompEndDate != _baseline.aflRegularCompEndDate ||
      _draft.isMarkedActive != _baseline.isMarkedActive ||
      _draft.roundStartsChangedFrom(_baseline, _baseRounds);

  /// Whether a save action is allowed for the current draft.
  bool get canSave {
    if (busy || !unsaved) {
      return false;
    }
    if (isNewComp) {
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

  List<DAURound> get _baseRounds {
    final rounds =
        _adminViewModel.selectedDAUComp?.daurounds ??
        _existingComp?.daurounds ??
        const <DAURound>[];
    return [...rounds]
      ..sort((a, b) => a.dAUroundNumber.compareTo(b.dAUroundNumber));
  }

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
    if (trimmed.isEmpty) {
      _setLastValidCutoff(field, '');
      _draft = _withField(field, '');
      _relinkPreviewSync();
      notifyListeners();
      return null;
    }

    try {
      CompDraft.parseCutoffStrict(trimmed);
    } on FormatException {
      return _storeUnparsedCutoff(field, value);
    } on ArgumentError {
      return _storeUnparsedCutoff(field, value);
    }

    final candidate = _withField(field, value);
    final error = validate(candidate, _collectAllGamesSync());
    if (error != null) {
      _draft = _withField(field, _lastValidCutoff(field));
      _relinkPreviewSync();
      notifyListeners();
      return error;
    }

    _setLastValidCutoff(field, value);
    _draft = candidate;
    _relinkPreviewSync();
    notifyListeners();
    return null;
  }

  /// Validates, checks fixture links, saves, marks active if selected, and
  /// downloads fixtures when dates moved.
  Future<CompSaveOutcome> save() async {
    _isSaving = true;
    notifyListeners();
    var markedActive = false;
    Future<void> markActiveIfNeeded(String compDbKey) async {
      markedActive = true;
      if (!_draft.isMarkedActive || _isSavedActive) {
        return;
      }
      await _configViewModel.setConfigCurrentDAUComp(compDbKey);
      _isSavedActive = true;
    }

    try {
      final validationError = validate(
        _draft,
        await _loadAllGamesForValidation(),
      );
      if (validationError != null) {
        return CompSaveOutcome.failed(validationError);
      }

      final outcome = await _adminViewModel.processAndSaveDauComp(
        baseline: _baseline,
        draft: _draft,
        existingComp: _existingComp,
        baseRounds: _baseRounds,
        onCompSaved: markActiveIfNeeded,
      );
      if (outcome.success) {
        if (!markedActive) {
          final targetKey = _existingComp?.dbkey ?? outcome.newComp?.dbkey;
          if (targetKey != null) {
            await markActiveIfNeeded(targetKey);
          }
        }
        _baseline = _draft;
        _isSavedActive = _draft.isMarkedActive;
      }
      return outcome;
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
      onStatus?.call('Updating scores...');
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

  Future<List<Game>> _loadAllGamesForValidation() async {
    if (_existingComp == null) {
      return const [];
    }
    final gamesVm = _adminViewModel.gamesViewModel;
    if (gamesVm != null) {
      try {
        _loadedGames = await gamesVm.getGames();
      } catch (error, stackTrace) {
        log(
          'AdminCompEditor._loadAllGamesForValidation() skipping games read: $error',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    return _collectAllGamesSync();
  }

  String? _storeUnparsedCutoff(CompField field, String value) {
    final next = _withField(field, value);
    if (next != _draft) {
      _draft = next;
      notifyListeners();
    }
    return null;
  }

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

  String _lastValidCutoff(CompField field) =>
      field == CompField.nrlRegularCompEndDate
      ? _lastValidNrlEndDate
      : _lastValidAflEndDate;

  void _setLastValidCutoff(CompField field, String value) {
    if (field == CompField.nrlRegularCompEndDate) {
      _lastValidNrlEndDate = value;
    } else {
      _lastValidAflEndDate = value;
    }
  }

  /// Toggles whether this comp is marked active, refusing to turn off the
  /// currently active saved comp.
  String? setActive(bool isActive) {
    if (!isActive && _isSavedActive) {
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
    final error = validate(candidate, _collectAllGamesSync());
    if (error != null) {
      return error;
    }
    _draft = candidate;
    _relinkPreviewSync();
    notifyListeners();
    return null;
  }

  /// Single validation pass over [candidate] cutoffs and round starts against
  /// [allGames]. Returns a user-facing error message or `null`.
  String? validate(CompDraft candidate, List<Game> allGames) =>
      _validator.validate(
        baseline: _baseline,
        candidate: candidate,
        existingComp: _existingComp,
        baseRounds: _baseRounds,
        allGames: allGames,
      );

  void _onAdminViewModelChanged() {
    if (_isDisposed) {
      return;
    }
    _relinkPreviewSync();
    notifyListeners();
    unawaited(_refreshLoadedGames());
  }

  void _onAdminViewModelsLoaded() {
    if (_isDisposed) {
      return;
    }
    _relinkPreviewSync();
    notifyListeners();
    unawaited(_refreshLoadedGames());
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
          _loadedGames = const [];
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
    final rounds = [
      for (final round in _baseRounds)
        DAURound(
          dAUroundNumber: round.dAUroundNumber,
          firstGameKickOffUTC: round.firstGameKickOffUTC,
          lastGameKickOffUTC: round.lastGameKickOffUTC,
          adminOverrideRoundStartDate:
              _draft.roundStartOverrides.containsKey(round.dAUroundNumber)
              ? _draft.roundStartOverrides[round.dAUroundNumber]
              : round.adminOverrideRoundStartDate,
        ),
    ];
    if (rounds.isEmpty) {
      _draftRounds = const [];
      _unassignedGames = const [];
      _splitRoundGames = const [];
      return;
    }

    final cutoffs = _safePreviewCutoffs();
    final previewComp = _validator.buildDraftComp(
      draft: _draft,
      existingComp: _existingComp,
      rounds: rounds,
      cutoffs: cutoffs,
    );
    final result = _roundLinker.linkGames(
      allRounds: rounds,
      comp: previewComp,
      allGames: _collectAllGamesSync(),
    );
    _draftRounds = rounds;
    _unassignedGames = result.unassignedGames;
    _splitRoundGames = result.splitRoundGames;
  }

  ({DateTime? nrl, DateTime? afl}) _safePreviewCutoffs() {
    return (
      nrl: _tryParseCutoff(
        _draft.nrlRegularCompEndDate,
        fallback: _lastValidNrlEndDate,
      ),
      afl: _tryParseCutoff(
        _draft.aflRegularCompEndDate,
        fallback: _lastValidAflEndDate,
      ),
    );
  }

  static DateTime? _tryParseCutoff(String text, {required String fallback}) {
    try {
      return CompDraft.parseCutoffStrict(text);
    } on FormatException {
      return CompDraft.parseCutoffStrict(fallback);
    } on ArgumentError {
      return CompDraft.parseCutoffStrict(fallback);
    }
  }

  List<Game> _collectAllGamesSync() {
    final rounds =
        _adminViewModel.selectedDAUComp?.daurounds ??
        _existingComp?.daurounds ??
        const <DAURound>[];
    final byKey = <String, Game>{};
    for (final game in [
      ..._loadedGames,
      for (final round in rounds) ...round.games,
      ...?_existingComp?.daurounds.expand((round) => round.games),
      ..._adminViewModel.unassignedGames,
    ]) {
      byKey.putIfAbsent(game.dbkey, () => game);
    }
    return byKey.values.toList();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _adminViewModel.removeListener(_onAdminViewModelChanged);
    if (_ownsAdminViewModel) {
      _adminViewModel.dispose();
    }
    super.dispose();
  }
}
