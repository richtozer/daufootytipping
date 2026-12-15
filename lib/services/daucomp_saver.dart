import 'dart:developer';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:daufootytipping/constants/paths.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/comp_edit_check.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:flutter/foundation.dart' show immutable, mapEquals;
import 'package:intl/intl.dart';

/// Immutable snapshot of all editable fields on the admin comp edit form.
@immutable
class CompDraft {
  /// Creates an immutable [CompDraft].
  factory CompDraft({
    String name = '',
    String aflFixtureJsonURL = '',
    String nrlFixtureJsonURL = '',
    ({String nrl, String afl}) regularCompEndDates = (nrl: '', afl: ''),
    bool isMarkedActive = false,
    Map<int, DateTime?> roundStartOverrides = const {},
  }) => CompDraft._(
    name: name,
    aflFixtureJsonURL: aflFixtureJsonURL,
    nrlFixtureJsonURL: nrlFixtureJsonURL,
    regularCompEndDates: regularCompEndDates,
    isMarkedActive: isMarkedActive,
    roundStartOverrides: Map.unmodifiable(roundStartOverrides),
  );

  const CompDraft._({
    required this.name,
    required this.aflFixtureJsonURL,
    required this.nrlFixtureJsonURL,
    required ({String nrl, String afl}) regularCompEndDates,
    required this.isMarkedActive,
    required this.roundStartOverrides,
  }) : _regularCompEndDates = regularCompEndDates;

  /// Captures a baseline or initial draft from [comp] and [isSavedActive].
  factory CompDraft.fromComp(DAUComp? comp, {required bool isSavedActive}) {
    if (comp == null) {
      return CompDraft(isMarkedActive: isSavedActive);
    }
    return CompDraft(
      name: comp.name,
      aflFixtureJsonURL: comp.aflFixtureJsonURL.toString(),
      nrlFixtureJsonURL: comp.nrlFixtureJsonURL.toString(),
      regularCompEndDates: (
        nrl: formatEndDate(comp.nrlRegularCompEndDateUTC),
        afl: formatEndDate(comp.aflRegularCompEndDateUTC),
      ),
      isMarkedActive: isSavedActive,
      roundStartOverrides: {
        for (final round in comp.daurounds)
          round.dAUroundNumber: round.adminOverrideRoundStartDate,
      },
    );
  }

  /// Formats [endDateUTC] as `yyyy-MM-dd`, or empty string when unset.
  static String formatEndDate(DateTime? endDateUTC) =>
      endDateUTC == null ? '' : DateFormat('yyyy-MM-dd').format(endDateUTC);

  static final RegExp _isoDayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// Parses [text] strictly as 0:00 UTC on `yyyy-MM-dd`, or `null` if blank.
  static DateTime? parseCutoffStrict(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    if (!_isoDayPattern.hasMatch(trimmed)) {
      throw const FormatException('Invalid cutoff date');
    }
    return DateFormat('yyyy-MM-dd').parseStrict(trimmed, true).toUtc();
  }

  /// Comp's editable display name.
  final String name;

  /// AFL fixture JSON URL text.
  final String aflFixtureJsonURL;

  /// NRL fixture JSON URL text.
  final String nrlFixtureJsonURL;

  final ({String nrl, String afl}) _regularCompEndDates;

  /// NRL regular season cutoff (`yyyy-MM-dd` or empty).
  String get nrlRegularCompEndDate => _regularCompEndDates.nrl;

  /// AFL regular season cutoff (`yyyy-MM-dd` or empty).
  String get aflRegularCompEndDate => _regularCompEndDates.afl;

  /// Whether the comp is marked to become the active comp when saved.
  final bool isMarkedActive;

  /// Round start overrides keyed by 1-based `dAUroundNumber`.
  final Map<int, DateTime?> roundStartOverrides;

  /// Returns a copy with any supplied values replaced.
  CompDraft copyWith({
    String? name,
    String? aflFixtureJsonURL,
    String? nrlFixtureJsonURL,
    ({String nrl, String afl})? regularCompEndDates,
    bool? isMarkedActive,
    Map<int, DateTime?>? roundStartOverrides,
  }) => CompDraft(
    name: name ?? this.name,
    aflFixtureJsonURL: aflFixtureJsonURL ?? this.aflFixtureJsonURL,
    nrlFixtureJsonURL: nrlFixtureJsonURL ?? this.nrlFixtureJsonURL,
    regularCompEndDates: regularCompEndDates ?? _regularCompEndDates,
    isMarkedActive: isMarkedActive ?? this.isMarkedActive,
    roundStartOverrides: roundStartOverrides ?? this.roundStartOverrides,
  );

  /// Parses both regular-season cutoffs as UTC midnight instants.
  ({DateTime? nrl, DateTime? afl}) parseCutoffs() => (
    nrl: parseCutoffStrict(nrlRegularCompEndDate),
    afl: parseCutoffStrict(aflRegularCompEndDate),
  );

  /// Whether any round start in [baseRounds] effectively differs from [other].
  bool roundStartsChangedFrom(CompDraft other, List<DAURound> baseRounds) =>
      baseRounds.any(
        (round) => !round
            .roundStartDateWithOverride(
              roundStartOverrides[round.dAUroundNumber],
            )
            .isAtSameMomentAs(
              round.roundStartDateWithOverride(
                other.roundStartOverrides[round.dAUroundNumber],
              ),
            ),
      );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is CompDraft &&
        other.name == name &&
        other.aflFixtureJsonURL == aflFixtureJsonURL &&
        other.nrlFixtureJsonURL == nrlFixtureJsonURL &&
        other._regularCompEndDates == _regularCompEndDates &&
        other.isMarkedActive == isMarkedActive &&
        mapEquals(other.roundStartOverrides, roundStartOverrides);
  }

  @override
  int get hashCode => Object.hash(
    name,
    aflFixtureJsonURL,
    nrlFixtureJsonURL,
    _regularCompEndDates,
    isMarkedActive,
    Object.hashAllUnordered(
      roundStartOverrides.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}

/// Stages and persists comp and round attribute updates via [DauCompsRepository].
class DauCompAttributeStore {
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
    log('Saving batch of ${updates.length} DAUComp database updates');
    await _repo.update(updates);
  }
}

/// Persistence callbacks used by [DauCompSaver] to stage and commit comp and
/// round attribute updates.
class DauCompSaveStorage {
  const DauCompSaveStorage({
    required this.createNewComp,
    required this.saveBatch,
    required this.updateCompAttribute,
    required this.updateRoundAttribute,
  });

  final Future<void> Function(DAUComp comp) createNewComp;
  final Future<void> Function() saveBatch;
  final void Function(
    String compDbKey,
    String attributeName,
    Object? attributeValue,
  )
  updateCompAttribute;
  final void Function(
    String compDbKey,
    int roundNumber,
    String attributeName,
    Object attributeValue,
  )
  updateRoundAttribute;
}

/// Collaborators and live state readers needed by [DauCompSaver].
class DauCompSaveContext {
  const DauCompSaveContext({
    required this.urlHealthChecker,
    required this.storage,
    required this.downloadFixtures,
    required this.gamesViewModel,
    required this.unassignedGames,
  });

  final UrlHealthChecker urlHealthChecker;
  final DauCompSaveStorage storage;
  final Future<String> Function(DAUComp comp) downloadFixtures;
  final GamesViewModel? Function() gamesViewModel;
  final List<Game> Function() unassignedGames;
}

/// Validates and saves comp creations and edits, then downloads fixtures when
/// creating a comp or moving a fixture-affecting date.
class DauCompSaver {
  const DauCompSaver(this._context);

  final DauCompSaveContext _context;

  /// Saves [edits] to [existingComp], or creates a comp from them when
  /// [existingComp] is null. A new comp always downloads its fixture; an edit
  /// downloads it again only when it moved a date the download works from.
  Future<DAUCompSaveResult> processAndSave(
    DAUCompEdits edits, {
    required DAUComp? existingComp,
    required List<DAURound> currentRounds,
    Map<int, DateTime?>? initialRoundStartOverrides,
  }) async {
    try {
      final cutoffs = edits.parseCutoffs();
      final aflURLActive = await _context.urlHealthChecker.isActiveIfChanged(
        Uri.parse(edits.aflFixtureJsonURL),
        previousUri: existingComp?.aflFixtureJsonURL,
      );
      final nrlURLActive = await _context.urlHealthChecker.isActiveIfChanged(
        Uri.parse(edits.nrlFixtureJsonURL),
        previousUri: existingComp?.nrlFixtureJsonURL,
      );
      log('aflURLActive = $aflURLActive, nrlURLActive = $nrlURLActive');
      if (!aflURLActive || !nrlURLActive) {
        return const DAUCompSaveResult.failed(
          "One or both of the URL's are not active",
        );
      }
      if (existingComp == null) {
        return await _saveNewComp(edits);
      }
      return await _saveCompEdits(
        CompEditCheck(
          existingComp: existingComp,
          edits: edits,
          cutoffs: cutoffs,
          currentRounds: currentRounds,
          baselineOverrides:
              initialRoundStartOverrides ??
              <int, DateTime?>{
                for (final round in existingComp.daurounds)
                  round.dAUroundNumber: round.adminOverrideRoundStartDate,
              },
        ),
      );
    } catch (e) {
      log('Error in processAndSaveDauComp: $e');
      return DAUCompSaveResult.failed('Failed to save DAUComp: $e');
    }
  }

  /// Creates a comp from [edits] and downloads its fixture, which also sets
  /// its end dates.
  Future<DAUCompSaveResult> _saveNewComp(DAUCompEdits edits) async {
    final comp = DAUComp(
      name: edits.name,
      aflFixtureJsonURL: Uri.parse(edits.aflFixtureJsonURL),
      nrlFixtureJsonURL: Uri.parse(edits.nrlFixtureJsonURL),
      daurounds: [],
    );
    await _context.storage.createNewComp(comp);
    await _context.storage.saveBatch();
    return DAUCompSaveResult.saved(
      await _context.downloadFixtures(comp),
      newComp: comp,
    );
  }

  /// Saves the checked edits, then downloads the fixture if they moved a date
  /// it works from.
  Future<DAUCompSaveResult> _saveCompEdits(CompEditCheck check) async {
    final existingComp = check.existingComp;
    final error = check.firstError(
      await _gamesForEditCheck(existingComp, check.currentRounds),
    );
    if (error != null) {
      return DAUCompSaveResult.failed(error);
    }
    _queueCompEdits(check);
    await _context.storage.saveBatch();
    if (!check.changesFixtureDates) {
      return const DAUCompSaveResult.saved('DAUComp record saved');
    }
    try {
      final fixtureMessage = await _context.downloadFixtures(existingComp);
      return DAUCompSaveResult.saved('DAUComp record saved. $fixtureMessage');
    } catch (e) {
      log('Error downloading fixtures after saving DAUComp: $e');
      return DAUCompSaveResult.failed(
        'DAUComp record saved, but fixture download failed: '
        '${e is FirebaseFunctionsException ? e.message ?? e.code : e}',
      );
    }
  }

  /// Every game the edit is checked against, once each: the loaded games when
  /// they are [existingComp]'s, then the edited rounds' games and the games in
  /// no round.
  Future<List<Game>> _gamesForEditCheck(
    DAUComp existingComp,
    List<DAURound> currentRounds,
  ) async {
    final currentGamesViewModel = _context.gamesViewModel();
    final loadedGames =
        currentGamesViewModel != null &&
            currentGamesViewModel.selectedDAUComp.dbkey == existingComp.dbkey
        ? await currentGamesViewModel.getGames()
        : const <Game>[];
    final gamesByKey = <String, Game>{};
    for (final game in [
      ...loadedGames,
      for (final round in currentRounds) ...round.games,
      ..._context.unassignedGames(),
    ]) {
      gamesByKey.putIfAbsent(game.dbkey, () => game);
    }
    return gamesByKey.values.toList();
  }

  /// Queues the comp's edited attributes and round start overrides for saving.
  void _queueCompEdits(CompEditCheck check) {
    final compDbKey =
        check.existingComp.dbkey ??
        (throw StateError('An existing comp has no database key'));
    final edits = check.edits;
    for (final (attributeName, attributeValue) in <(String, Object?)>[
      (compNameKey, edits.name),
      (aflFixtureJsonURLKey, edits.aflFixtureJsonURL),
      (nrlFixtureJsonURLKey, edits.nrlFixtureJsonURL),
      (nrlRegularCompEndDateUTCKey, check.cutoffs.nrl?.toIso8601String()),
      (aflRegularCompEndDateUTCKey, check.cutoffs.afl?.toIso8601String()),
    ]) {
      _context.storage.updateCompAttribute(
        compDbKey,
        attributeName,
        attributeValue,
      );
    }
    for (final round in check.currentRounds) {
      if (round.adminOverrideRoundStartDate case final overrideStart?) {
        _context.storage.updateRoundAttribute(
          compDbKey,
          round.dAUroundNumber,
          adminOverrideRoundStartDateKey,
          overrideStart.toUtc().toIso8601String(),
        );
      }
    }
  }
}
