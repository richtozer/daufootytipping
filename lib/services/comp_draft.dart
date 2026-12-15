import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:flutter/foundation.dart' show immutable, mapEquals;
import 'package:intl/intl.dart';

/// Editable text fields managed by the admin comp editor.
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

/// How saving a comp from its edit page ended.
enum CompSaveStatus {
  /// Comp saved (and fixtures downloaded if needed).
  saved,

  /// Validation, URL health check, save, activation, or download failed.
  failed,

  /// An unexpected exception aborted the save.
  unexpectedError,
}

/// Outcome returned when saving or retrying a competition edit.
@immutable
class CompSaveOutcome {
  /// A save that completed completely; [newComp] is set when a new comp was
  /// created.
  const CompSaveOutcome.saved(this.message, {this.newComp})
    : status = CompSaveStatus.saved,
      recordSaved = true;

  /// A save that failed; [recordSaved] and [newComp] record when the DB write
  /// had already committed before activation or fixture download failed.
  const CompSaveOutcome.failed(
    this.message, {
    this.newComp,
    this.recordSaved = false,
  }) : status = CompSaveStatus.failed;

  /// An unexpected exception while saving.
  const CompSaveOutcome.unexpectedError()
    : status = CompSaveStatus.unexpectedError,
      message = 'Failed to update the DAU Comp record',
      newComp = null,
      recordSaved = false;

  /// Result status.
  final CompSaveStatus status;

  /// What to tell the administrator.
  final String message;

  /// The comp created during this save, if one was created.
  final DAUComp? newComp;

  /// Whether the database write itself succeeded (even if post-save steps failed).
  final bool recordSaved;

  /// Whether the entire save (including any activation and download) succeeded.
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

  /// Whether [text] is blank or strictly matches `yyyy-MM-dd`.
  static bool isValidCutoffText(String text) {
    try {
      parseCutoffStrict(text);
      return true;
    } on FormatException {
      return false;
    } on ArgumentError {
      return false;
    }
  }

  /// Parses [text] strictly, returning `null` if blank or invalid.
  static DateTime? tryParseCutoff(String text) {
    try {
      return parseCutoffStrict(text);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  /// Whether two nullable instants represent the same point in time.
  static bool sameInstant(DateTime? a, DateTime? b) {
    if (a == null || b == null) {
      return a == b;
    }
    return a.isAtSameMomentAs(b);
  }

  /// Returns sorted detached [DAURound] copies carrying round boundaries and
  /// saved admin overrides without mutable game lists.
  static List<DAURound> copyRoundBoundaries(List<DAURound> rounds) {
    final sorted = [...rounds]
      ..sort((a, b) => a.dAUroundNumber.compareTo(b.dAUroundNumber));
    return [
      for (final round in sorted)
        DAURound(
          dAUroundNumber: round.dAUroundNumber,
          firstGameKickOffUTC: round.firstGameKickOffUTC,
          lastGameKickOffUTC: round.lastGameKickOffUTC,
          adminOverrideRoundStartDate: round.adminOverrideRoundStartDate,
        ),
    ];
  }

  /// Builds preview rounds from [liveRounds], keeping edited overrides from
  /// [draft] vs [baseline] (against [baselineRounds]) and live overrides on
  /// untouched rounds.
  static List<DAURound> previewRounds({
    required List<DAURound> liveRounds,
    required List<DAURound> baselineRounds,
    required CompDraft baseline,
    required CompDraft draft,
  }) {
    final baseByNumber = {
      for (final round in baselineRounds) round.dAUroundNumber: round,
    };
    return [
      for (final live in liveRounds)
        DAURound(
          dAUroundNumber: live.dAUroundNumber,
          firstGameKickOffUTC: live.firstGameKickOffUTC,
          lastGameKickOffUTC: live.lastGameKickOffUTC,
          adminOverrideRoundStartDate: _previewOverride(
            live: live,
            base: baseByNumber[live.dAUroundNumber] ?? live,
            baseline: baseline,
            draft: draft,
          ),
        ),
    ];
  }

  static DateTime? _previewOverride({
    required DAURound live,
    required DAURound base,
    required CompDraft baseline,
    required CompDraft draft,
  }) {
    final number = live.dAUroundNumber;
    final edited = !base
        .roundStartDateWithOverride(draft.roundStartOverrides[number])
        .isAtSameMomentAs(
          base.roundStartDateWithOverride(baseline.roundStartOverrides[number]),
        );
    return edited
        ? draft.roundStartOverrides[number]
        : live.adminOverrideRoundStartDate;
  }

  /// Reconciles [baseline], [draft], and [baselineRounds] with [liveRounds]:
  /// present live rounds refresh baseline boundaries and untouched draft
  /// overrides, while edited draft overrides and vanished rounds stay intact.
  static ({List<DAURound> baselineRounds, CompDraft baseline, CompDraft draft})
  syncLiveRounds({
    required List<DAURound> liveRounds,
    required List<DAURound> baselineRounds,
    required CompDraft baseline,
    required CompDraft draft,
  }) {
    final baseByNumber = {
      for (final round in baselineRounds) round.dAUroundNumber: round,
    };
    final nextBaseOverrides = Map<int, DateTime?>.of(
      baseline.roundStartOverrides,
    );
    final nextDraftOverrides = Map<int, DateTime?>.of(
      draft.roundStartOverrides,
    );
    for (final live in liveRounds) {
      final number = live.dAUroundNumber;
      final prevBase = baseByNumber[number];
      final edited =
          prevBase != null &&
          !prevBase
              .roundStartDateWithOverride(nextDraftOverrides[number])
              .isAtSameMomentAs(
                prevBase.roundStartDateWithOverride(nextBaseOverrides[number]),
              );
      baseByNumber[number] = DAURound(
        dAUroundNumber: live.dAUroundNumber,
        firstGameKickOffUTC: live.firstGameKickOffUTC,
        lastGameKickOffUTC: live.lastGameKickOffUTC,
        adminOverrideRoundStartDate: live.adminOverrideRoundStartDate,
      );
      nextBaseOverrides[number] = live.adminOverrideRoundStartDate;
      if (!edited) {
        nextDraftOverrides[number] = live.adminOverrideRoundStartDate;
      }
    }
    final syncedRounds = baseByNumber.values.toList()
      ..sort((a, b) => a.dAUroundNumber.compareTo(b.dAUroundNumber));
    return (
      baselineRounds: syncedRounds,
      baseline: baseline.copyWith(roundStartOverrides: nextBaseOverrides),
      draft: draft.copyWith(roundStartOverrides: nextDraftOverrides),
    );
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

  /// Returns a copy with [field] updated to [value].
  CompDraft withField(CompField field, String value) => switch (field) {
    CompField.name => copyWith(name: value),
    CompField.aflFixtureJsonURL => copyWith(aflFixtureJsonURL: value),
    CompField.nrlFixtureJsonURL => copyWith(nrlFixtureJsonURL: value),
    CompField.nrlRegularCompEndDate => copyWith(
      regularCompEndDates: (nrl: value, afl: aflRegularCompEndDate),
    ),
    CompField.aflRegularCompEndDate => copyWith(
      regularCompEndDates: (nrl: nrlRegularCompEndDate, afl: value),
    ),
  };

  /// Returns a copy where any invalid cutoff text is replaced by [fallback].
  CompDraft withFallbackCutoffs(({String nrl, String afl}) fallback) =>
      copyWith(
        regularCompEndDates: (
          nrl: isValidCutoffText(nrlRegularCompEndDate)
              ? nrlRegularCompEndDate
              : fallback.nrl,
          afl: isValidCutoffText(aflRegularCompEndDate)
              ? aflRegularCompEndDate
              : fallback.afl,
        ),
      );

  /// Parses both regular-season cutoffs as UTC midnight instants.
  ({DateTime? nrl, DateTime? afl}) parseCutoffs() => (
    nrl: parseCutoffStrict(nrlRegularCompEndDate),
    afl: parseCutoffStrict(aflRegularCompEndDate),
  );

  /// Whether any round start in [baseRounds] (or any override key missing from
  /// [baseRounds]) effectively differs from [other].
  bool roundStartsChangedFrom(CompDraft other, List<DAURound> baseRounds) {
    final baseChanged = baseRounds.any(
      (round) => !round
          .roundStartDateWithOverride(roundStartOverrides[round.dAUroundNumber])
          .isAtSameMomentAs(
            round.roundStartDateWithOverride(
              other.roundStartOverrides[round.dAUroundNumber],
            ),
          ),
    );
    if (baseChanged) {
      return true;
    }
    final knownNumbers = {for (final round in baseRounds) round.dAUroundNumber};
    final extraNumbers = {
      ...roundStartOverrides.keys,
      ...other.roundStartOverrides.keys,
    }.where((number) => !knownNumbers.contains(number));
    return extraNumbers.any(
      (number) => !sameInstant(
        roundStartOverrides[number],
        other.roundStartOverrides[number],
      ),
    );
  }

  /// Whether any editable field, active flag, or round start differs from
  /// [other].
  bool hasChangesFrom(CompDraft other, List<DAURound> baseRounds) =>
      name != other.name ||
      aflFixtureJsonURL != other.aflFixtureJsonURL ||
      nrlFixtureJsonURL != other.nrlFixtureJsonURL ||
      nrlRegularCompEndDate != other.nrlRegularCompEndDate ||
      aflRegularCompEndDate != other.aflRegularCompEndDate ||
      isMarkedActive != other.isMarkedActive ||
      roundStartsChangedFrom(other, baseRounds);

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
