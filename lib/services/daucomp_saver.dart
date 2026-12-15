import 'dart:developer';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:daufootytipping/constants/paths.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
import 'package:flutter/foundation.dart' show immutable, mapEquals;
import 'package:intl/intl.dart';

/// How saving a comp from its edit page ended.
enum CompSaveStatus {
  /// Comp saved (and fixtures downloaded if needed).
  saved,

  /// Validation, URL health check, save, or post-save fixture download failed.
  failed,

  /// An unexpected exception aborted the save.
  unexpectedError,
}

/// Outcome returned by [AdminCompEditor.save] and [DauCompSaver.processAndSave].
@immutable
class CompSaveOutcome {
  /// A save that worked; [newComp] is the comp it created, if it made one.
  const CompSaveOutcome.saved(this.message, {this.newComp})
    : status = CompSaveStatus.saved;

  /// A save that failed validation, URL check, write, or fixture download.
  const CompSaveOutcome.failed(this.message)
    : status = CompSaveStatus.failed,
      newComp = null;

  /// An unexpected exception while saving.
  const CompSaveOutcome.unexpectedError()
    : status = CompSaveStatus.unexpectedError,
      message = 'Failed to update the DAU Comp record',
      newComp = null;

  /// Result status.
  final CompSaveStatus status;

  /// What to tell the administrator.
  final String message;

  /// The comp the save created, when it created one.
  final DAUComp? newComp;

  /// Whether the save succeeded.
  bool get success => status == CompSaveStatus.saved;
}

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

  /// Whether cutoffs or round starts moved relative to [other].
  bool fixtureDatesChangedFrom(CompDraft other, List<DAURound> baseRounds) =>
      nrlRegularCompEndDate.trim() != other.nrlRegularCompEndDate.trim() ||
      aflRegularCompEndDate.trim() != other.aflRegularCompEndDate.trim() ||
      roundStartsChangedFrom(other, baseRounds);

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
    log('Saving batch of ${updates.length} DAUComp database updates');
    await _repo.update(updates);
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

  /// Saves [draft] against [baseline] on [existingComp], or creates a new comp
  /// when [existingComp] is null.
  Future<CompSaveOutcome> processAndSave({
    required CompDraft baseline,
    required CompDraft draft,
    required DAUComp? existingComp,
    List<DAURound> baseRounds = const [],
    Future<void> Function(String compDbKey)? onCompSaved,
  }) async {
    try {
      final cutoffs = draft.parseCutoffs();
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
        cutoffs: cutoffs,
        baseRounds: baseRounds,
        onCompSaved: onCompSaved,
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
    if (comp.dbkey case final compKey?) {
      await onCompSaved?.call(compKey);
    }
    return CompSaveOutcome.saved(
      await _context.downloadFixtures(comp),
      newComp: comp,
    );
  }

  Future<CompSaveOutcome> _saveCompEdits({
    required CompDraft baseline,
    required CompDraft draft,
    required DAUComp existingComp,
    required ({DateTime? nrl, DateTime? afl}) cutoffs,
    required List<DAURound> baseRounds,
    Future<void> Function(String compDbKey)? onCompSaved,
  }) async {
    final rounds = baseRounds.isNotEmpty ? baseRounds : existingComp.daurounds;
    final compDbKey = _queueCompEdits(
      draft: draft,
      existingComp: existingComp,
      cutoffs: cutoffs,
      baseRounds: rounds,
    );
    await _context.storage.saveBatch();
    await onCompSaved?.call(compDbKey);
    if (!draft.fixtureDatesChangedFrom(baseline, rounds)) {
      return const CompSaveOutcome.saved('DAUComp record saved');
    }
    try {
      final fixtureMessage = await _context.downloadFixtures(existingComp);
      return CompSaveOutcome.saved('DAUComp record saved. $fixtureMessage');
    } catch (e) {
      log('Error downloading fixtures after saving DAUComp: $e');
      return CompSaveOutcome.failed(
        'DAUComp record saved, but fixture download failed: '
        '${e is FirebaseFunctionsException ? e.message ?? e.code : e}',
      );
    }
  }

  String _queueCompEdits({
    required CompDraft draft,
    required DAUComp existingComp,
    required ({DateTime? nrl, DateTime? afl}) cutoffs,
    required List<DAURound> baseRounds,
  }) {
    final compDbKey =
        existingComp.dbkey ??
        (throw StateError('An existing comp has no database key'));
    for (final (attributeName, attributeValue) in <(String, Object?)>[
      (compNameKey, draft.name),
      (aflFixtureJsonURLKey, draft.aflFixtureJsonURL),
      (nrlFixtureJsonURLKey, draft.nrlFixtureJsonURL),
      (nrlRegularCompEndDateUTCKey, cutoffs.nrl?.toIso8601String()),
      (aflRegularCompEndDateUTCKey, cutoffs.afl?.toIso8601String()),
    ]) {
      _context.storage.updateCompAttribute(
        compDbKey,
        attributeName,
        attributeValue,
      );
    }
    final roundNumbers = baseRounds.isNotEmpty
        ? [for (final round in baseRounds) round.dAUroundNumber]
        : (draft.roundStartOverrides.keys.toList()..sort());
    for (final roundNumber in roundNumbers) {
      if (draft.roundStartOverrides[roundNumber] case final overrideStart?) {
        _context.storage.updateRoundAttribute(
          compDbKey,
          roundNumber,
          adminOverrideRoundStartDateKey,
          overrideStart.toUtc().toIso8601String(),
        );
      }
    }
    return compDbKey;
  }
}
