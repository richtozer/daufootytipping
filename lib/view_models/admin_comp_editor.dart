import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/services/admin_function_endpoints.dart';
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
       _isSavedActive = isSavedActive,
       _roundLinker = const DauCompRoundLinker(),
       _roundsLinking = const RoundsLinkingService(),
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
  final bool _isSavedActive;
  final DauCompRoundLinker _roundLinker;
  final RoundsLinkingService _roundsLinking;
  final bool _ownsAdminViewModel;
  final DAUCompsViewModel _adminViewModel;

  /// Exposes the owned admin view model during migration of save/updates.
  DAUCompsViewModel get adminViewModel => _adminViewModel;

  final CompDraft _baseline;
  CompDraft _draft;
  String _lastValidNrlEndDate;
  String _lastValidAflEndDate;

  List<DAURound> _draftRounds = const [];
  List<Game> _unassignedGames = const [];
  List<SplitRoundGame> _splitRoundGames = const [];
  List<Game> _loadedGames = const [];
  bool _isDisposed = false;
  bool _isLoadingGames = false;
  bool _reloadGamesPending = false;

  /// Saved comp state when editing began.
  CompDraft get baseline => _baseline;

  /// Current immutable draft of form and round edits.
  CompDraft get draft => _draft;

  /// Whether this editor is creating a brand-new competition.
  bool get isNewComp => _existingComp == null;

  /// Whether [draft] differs from [baseline].
  bool get unsaved {
    if (isNewComp) {
      return _draft.isMarkedActive ||
          _draft.name.isNotEmpty ||
          _draft.aflFixtureJsonURL.isNotEmpty ||
          _draft.nrlFixtureJsonURL.isNotEmpty ||
          _draft.nrlRegularCompEndDate.isNotEmpty ||
          _draft.aflRegularCompEndDate.isNotEmpty;
    }
    return _draft.name != _baseline.name ||
        _draft.aflFixtureJsonURL != _baseline.aflFixtureJsonURL ||
        _draft.nrlFixtureJsonURL != _baseline.nrlFixtureJsonURL ||
        _draft.nrlRegularCompEndDate != _baseline.nrlRegularCompEndDate ||
        _draft.aflRegularCompEndDate != _baseline.aflRegularCompEndDate ||
        _draft.isMarkedActive != _baseline.isMarkedActive ||
        _draft.roundStartsChangedFrom(_baseline, _baseRounds);
  }

  /// Whether a save action is allowed for the current draft.
  bool get canSave {
    if (busy) {
      return false;
    }
    if (isNewComp) {
      return _draft.name.isNotEmpty &&
          _draft.aflFixtureJsonURL.isNotEmpty &&
          _draft.nrlFixtureJsonURL.isNotEmpty;
    }
    return unsaved;
  }

  /// Whether navigation back can proceed immediately without warning or waiting.
  bool get canPop => !busy && !unsaved;

  /// Whether background fixture work is currently active.
  bool get busy => isDownloading;

  /// Whether the backing admin view models have finished initial loading.
  bool get ready => _adminViewModel.gamesViewModel != null;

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
  String? validate(CompDraft candidate, List<Game> allGames) {
    final ({DateTime? nrl, DateTime? afl}) cutoffs;
    try {
      cutoffs = candidate.parseCutoffs();
    } on FormatException {
      return 'Invalid date format';
    } on ArgumentError {
      return 'Invalid date format';
    }

    return _cutoffError(League.nrl, cutoffs.nrl, allGames) ??
        _cutoffError(League.afl, cutoffs.afl, allGames) ??
        _roundStartError(candidate, cutoffs, allGames);
  }

  String? _cutoffError(
    League league,
    DateTime? newCutoff,
    List<Game> allGames,
  ) {
    final baseCutoff = league == League.nrl
        ? _parseBaselineCutoff(_baseline.nrlRegularCompEndDate)
        : _parseBaselineCutoff(_baseline.aflRegularCompEndDate);
    if (_sameInstant(newCutoff, baseCutoff) || newCutoff == null) {
      return null;
    }
    return _roundsLinking.validateLeagueCutoffEdit(
      league: league,
      oldCutoffUTC: baseCutoff,
      newCutoffUTC: newCutoff,
      allGames: allGames,
    );
  }

  String? _roundStartError(
    CompDraft candidate,
    ({DateTime? nrl, DateTime? afl}) cutoffs,
    List<Game> allGames,
  ) {
    final rounds = _baseRounds;
    final workingRounds = [
      for (final round in rounds)
        DAURound(
          dAUroundNumber: round.dAUroundNumber,
          firstGameKickOffUTC: round.firstGameKickOffUTC,
          lastGameKickOffUTC: round.lastGameKickOffUTC,
          adminOverrideRoundStartDate:
              _baseline.roundStartOverrides[round.dAUroundNumber],
        ),
    ];
    final knownNumbers = {
      for (final round in workingRounds) round.dAUroundNumber,
    };
    final changedNumbers = <int>[
      for (final entry in candidate.roundStartOverrides.entries)
        if (!_sameStart(entry.key, entry.value, rounds)) entry.key,
    ]..sort();
    if (changedNumbers.isEmpty) {
      return null;
    }

    final validationComp = _compForValidation(workingRounds, cutoffs);
    for (final roundNumber in changedNumbers) {
      if (!knownNumbers.contains(roundNumber)) {
        return 'Round $roundNumber was not found.';
      }
      final newStart = _effectiveStart(
        roundNumber,
        candidate.roundStartOverrides[roundNumber],
        rounds,
      );
      final error = _roundsLinking.validateRoundStartDateEdit(
        comp: validationComp,
        rounds: workingRounds,
        editedRoundNumber: roundNumber,
        newStartDateUTC: newStart,
        allGames: allGames,
      );
      if (error != null) {
        return error;
      }
      workingRounds
              .firstWhereOrNull((r) => r.dAUroundNumber == roundNumber)
              ?.adminOverrideRoundStartDate =
          candidate.roundStartOverrides[roundNumber];
    }
    return null;
  }

  bool _sameStart(int roundNumber, DateTime? candidate, List<DAURound> rounds) {
    final round = rounds.firstWhereOrNull(
      (r) => r.dAUroundNumber == roundNumber,
    );
    if (round == null) {
      return candidate == null;
    }
    return round
        .roundStartDateWithOverride(candidate)
        .isAtSameMomentAs(
          round.roundStartDateWithOverride(
            _baseline.roundStartOverrides[roundNumber],
          ),
        );
  }

  DateTime _effectiveStart(
    int roundNumber,
    DateTime? overrideDate,
    List<DAURound> rounds,
  ) {
    final round = rounds.firstWhereOrNull(
      (r) => r.dAUroundNumber == roundNumber,
    );
    if (round == null) {
      return DateTime.utc(0);
    }
    return round.roundStartDateWithOverride(overrideDate);
  }

  DAUComp _compForValidation(
    List<DAURound> workingRounds,
    ({DateTime? nrl, DateTime? afl}) cutoffs,
  ) {
    return DAUComp(
      dbkey: _existingComp?.dbkey,
      name: _draft.name,
      aflFixtureJsonURL:
          Uri.tryParse(_draft.aflFixtureJsonURL) ??
          _existingComp?.aflFixtureJsonURL ??
          Uri(),
      nrlFixtureJsonURL:
          Uri.tryParse(_draft.nrlFixtureJsonURL) ??
          _existingComp?.nrlFixtureJsonURL ??
          Uri(),
      daurounds: workingRounds,
      nrlRegularCompEndDateUTC: cutoffs.nrl,
      aflRegularCompEndDateUTC: cutoffs.afl,
    );
  }

  static DateTime? _parseBaselineCutoff(String text) {
    if (text.trim().isEmpty) {
      return null;
    }
    return CompDraft.parseCutoffStrict(text);
  }

  static bool _sameInstant(DateTime? a, DateTime? b) {
    if (a == null || b == null) {
      return a == b;
    }
    return a.isAtSameMomentAs(b);
  }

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
    final previewComp = _compForValidation(rounds, cutoffs);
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
