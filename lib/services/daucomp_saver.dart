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
