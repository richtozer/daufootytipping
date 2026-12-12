import 'package:collection/collection.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/services/rounds_linking_service.dart';

/// What an administrator entered for a comp on its edit page.
class DAUCompEdits {
  /// The edits as the form holds them. The end dates are calendar days such
  /// as `2026-08-31`, or null when left empty.
  const DAUCompEdits({
    required this.name,
    required this.aflFixtureJsonURL,
    required this.nrlFixtureJsonURL,
    this.nrlRegularCompEndDate,
    this.aflRegularCompEndDate,
  });

  /// The comp's name.
  final String name;

  /// The AFL fixture's address.
  final String aflFixtureJsonURL;

  /// The NRL fixture's address.
  final String nrlFixtureJsonURL;

  /// The last day of the NRL regular season, as a calendar day.
  final String? nrlRegularCompEndDate;

  /// The last day of the AFL regular season, as a calendar day.
  final String? aflRegularCompEndDate;

  /// The end dates as 0:00 UTC on their days, as the backend saves them.
  /// Throws [FormatException] when one is not a date.
  ({DateTime? nrl, DateTime? afl}) parseCutoffs() => (
    nrl: _cutoffFrom(nrlRegularCompEndDate),
    afl: _cutoffFrom(aflRegularCompEndDate),
  );

  static DateTime? _cutoffFrom(String? day) =>
      day == null || day.isEmpty ? null : DateTime.parse('${day}T00:00:00Z');
}

/// How saving a comp from its edit page ended.
class DAUCompSaveResult {
  /// A save that worked; [newComp] is the comp it created, if it made one.
  const DAUCompSaveResult.saved(this.message, {this.newComp}) : success = true;

  /// A save that failed, or saved but could not download the fixture.
  const DAUCompSaveResult.failed(this.message)
    : success = false,
      newComp = null;

  /// Whether the save worked.
  final bool success;

  /// What to tell the administrator.
  final String message;

  /// The comp the save created, when it created one.
  final DAUComp? newComp;
}

/// An existing comp's edited cutoffs and round starts, checked against the
/// games already scored right before they are saved, so a result that landed
/// after the edit began cannot be bypassed.
class CompEditCheck {
  /// The edits to [existingComp]: its end dates as [cutoffs], and its rounds
  /// as [currentRounds] with their start overrides. [baselineOverrides] are
  /// each round's override when the edit began.
  ///
  /// What changed is settled here, before the save awaits anything, so an
  /// update the comps listener applies to [existingComp] meanwhile cannot hide
  /// it.
  CompEditCheck({
    required this.existingComp,
    required this.edits,
    required this.cutoffs,
    required this.currentRounds,
    required this.baselineOverrides,
  }) : nrlCutoffChanged = !_sameInstant(
         cutoffs.nrl,
         existingComp.nrlRegularCompEndDateUTC,
       ),
       aflCutoffChanged = !_sameInstant(
         cutoffs.afl,
         existingComp.aflRegularCompEndDateUTC,
       ),
       roundStartsChanged = currentRounds.any(
         (round) => _startChanged(round, baselineOverrides),
       );

  /// The comp as saved before the edit.
  final DAUComp existingComp;

  /// What the administrator entered.
  final DAUCompEdits edits;

  /// The edited end dates.
  final ({DateTime? nrl, DateTime? afl}) cutoffs;

  /// The rounds as edited.
  final List<DAURound> currentRounds;

  /// Each round's start override when the edit began, by round number.
  final Map<int, DateTime?> baselineOverrides;

  static const RoundsLinkingService _roundsLinking = RoundsLinkingService();

  /// Whether the NRL end date changed.
  final bool nrlCutoffChanged;

  /// Whether the AFL end date changed.
  final bool aflCutoffChanged;

  /// Whether any round's start changed.
  final bool roundStartsChanged;

  /// Whether the edit moves a date the fixture download works from, so the
  /// fixture must be downloaded again.
  bool get changesFixtureDates =>
      roundStartsChanged || nrlCutoffChanged || aflCutoffChanged;

  /// Why the edit cannot be saved given [allGames], or null when it can.
  String? firstError(List<Game> allGames) =>
      _cutoffError(
        League.nrl,
        changed: nrlCutoffChanged,
        oldCutoff: existingComp.nrlRegularCompEndDateUTC,
        newCutoff: cutoffs.nrl,
        allGames: allGames,
      ) ??
      _cutoffError(
        League.afl,
        changed: aflCutoffChanged,
        oldCutoff: existingComp.aflRegularCompEndDateUTC,
        newCutoff: cutoffs.afl,
        allGames: allGames,
      ) ??
      (roundStartsChanged ? _roundStartError(allGames) : null);

  String? _cutoffError(
    League league, {
    required bool changed,
    required DateTime? oldCutoff,
    required DateTime? newCutoff,
    required List<Game> allGames,
  }) {
    if (!changed || newCutoff == null) {
      return null;
    }
    return _roundsLinking.validateLeagueCutoffEdit(
      league: league,
      oldCutoffUTC: oldCutoff?.toUtc(),
      newCutoffUTC: newCutoff.toUtc(),
      allGames: allGames,
    );
  }

  /// Checks each edited start in round order, against the rounds with the
  /// starts before it already applied.
  String? _roundStartError(List<Game> allGames) {
    final workingRounds = [
      for (final round in currentRounds)
        DAURound(
          dAUroundNumber: round.dAUroundNumber,
          firstGameKickOffUTC: round.firstGameKickOffUTC,
          lastGameKickOffUTC: round.lastGameKickOffUTC,
          adminOverrideRoundStartDate: baselineOverrides[round.dAUroundNumber],
        ),
    ]..sort(_byRoundNumber);
    final validationComp = DAUComp(
      dbkey: existingComp.dbkey,
      name: edits.name,
      aflFixtureJsonURL: Uri.parse(edits.aflFixtureJsonURL),
      nrlFixtureJsonURL: Uri.parse(edits.nrlFixtureJsonURL),
      daurounds: workingRounds,
      aflRegularCompEndDateUTC: cutoffs.afl?.toUtc(),
      nrlRegularCompEndDateUTC: cutoffs.nrl?.toUtc(),
    );
    final editedRounds = [
      ...currentRounds.where(
        (round) => _startChanged(round, baselineOverrides),
      ),
    ]..sort(_byRoundNumber);
    for (final round in editedRounds) {
      final startError = _roundsLinking.validateRoundStartDateEdit(
        comp: validationComp,
        rounds: workingRounds,
        editedRoundNumber: round.dAUroundNumber,
        newStartDateUTC: round.getRoundStartDate().toUtc(),
        allGames: allGames,
      );
      if (startError != null) {
        return startError;
      }
      // workingRounds was built from currentRounds, so the round is there.
      workingRounds
              .firstWhereOrNull((r) => r.dAUroundNumber == round.dAUroundNumber)
              ?.adminOverrideRoundStartDate =
          round.adminOverrideRoundStartDate;
    }
    return null;
  }

  /// Compares effective starts: a timed override and 0:00 UTC on the same
  /// date are the same start.
  static bool _startChanged(
    DAURound round,
    Map<int, DateTime?> baselineOverrides,
  ) => !round.getRoundStartDate().isAtSameMomentAs(
    round.roundStartDateWithOverride(baselineOverrides[round.dAUroundNumber]),
  );

  static int _byRoundNumber(DAURound a, DAURound b) =>
      a.dAUroundNumber.compareTo(b.dAUroundNumber);

  static bool _sameInstant(DateTime? a, DateTime? b) {
    if (a == null || b == null) {
      return a == b;
    }
    return a.isAtSameMomentAs(b);
  }
}
