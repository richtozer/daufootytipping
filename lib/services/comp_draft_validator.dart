import 'package:collection/collection.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/services/rounds_linking_service.dart';

/// Stateless validation and draft comp construction for [CompDraft] edits.
class CompDraftValidator {
  /// Creates a [CompDraftValidator].
  const CompDraftValidator();

  static const RoundsLinkingService _roundsLinking = RoundsLinkingService();

  /// Validates [candidate] cutoffs and round starts against [baseline],
  /// [baseRounds], and [allGames], returning a user-facing error or `null`.
  String? validate({
    required CompDraft baseline,
    required CompDraft candidate,
    required DAUComp? existingComp,
    required List<DAURound> baseRounds,
    required List<Game> allGames,
  }) {
    final ({DateTime? nrl, DateTime? afl}) cutoffs;
    try {
      cutoffs = candidate.parseCutoffs();
    } on FormatException {
      return 'Invalid date format';
    } on ArgumentError {
      return 'Invalid date format';
    }

    return _cutoffError(
          league: League.nrl,
          baseline: baseline,
          newCutoff: cutoffs.nrl,
          allGames: allGames,
        ) ??
        _cutoffError(
          league: League.afl,
          baseline: baseline,
          newCutoff: cutoffs.afl,
          allGames: allGames,
        ) ??
        _roundStartError(
          baseline: baseline,
          candidate: candidate,
          existingComp: existingComp,
          baseRounds: baseRounds,
          cutoffs: cutoffs,
          allGames: allGames,
        );
  }

  /// Builds a detached [DAUComp] carrying [draft] URLs, [rounds], and [cutoffs].
  DAUComp buildDraftComp({
    required CompDraft draft,
    required DAUComp? existingComp,
    required List<DAURound> rounds,
    required ({DateTime? nrl, DateTime? afl}) cutoffs,
  }) {
    return DAUComp(
      dbkey: existingComp?.dbkey,
      name: draft.name,
      aflFixtureJsonURL:
          Uri.tryParse(draft.aflFixtureJsonURL) ??
          existingComp?.aflFixtureJsonURL ??
          Uri(),
      nrlFixtureJsonURL:
          Uri.tryParse(draft.nrlFixtureJsonURL) ??
          existingComp?.nrlFixtureJsonURL ??
          Uri(),
      daurounds: rounds,
      nrlRegularCompEndDateUTC: cutoffs.nrl,
      aflRegularCompEndDateUTC: cutoffs.afl,
    );
  }

  String? _cutoffError({
    required League league,
    required CompDraft baseline,
    required DateTime? newCutoff,
    required List<Game> allGames,
  }) {
    final baseCutoff = league == League.nrl
        ? _parseBaselineCutoff(baseline.nrlRegularCompEndDate)
        : _parseBaselineCutoff(baseline.aflRegularCompEndDate);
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

  String? _roundStartError({
    required CompDraft baseline,
    required CompDraft candidate,
    required DAUComp? existingComp,
    required List<DAURound> baseRounds,
    required ({DateTime? nrl, DateTime? afl}) cutoffs,
    required List<Game> allGames,
  }) {
    final workingRounds = _workingRounds(baseRounds, baseline);
    final knownNumbers = {
      for (final round in workingRounds) round.dAUroundNumber,
    };
    final changedNumbers = <int>[
      for (final entry in candidate.roundStartOverrides.entries)
        if (!_sameStart(entry.key, entry.value, baseRounds, baseline))
          entry.key,
    ]..sort();
    if (changedNumbers.isEmpty) {
      return null;
    }

    final validationComp = buildDraftComp(
      draft: candidate,
      existingComp: existingComp,
      rounds: workingRounds,
      cutoffs: cutoffs,
    );
    for (final roundNumber in changedNumbers) {
      if (!knownNumbers.contains(roundNumber)) {
        return 'Round $roundNumber was not found.';
      }
      final newStart = _effectiveStart(
        roundNumber,
        candidate.roundStartOverrides[roundNumber],
        baseRounds,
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

  static List<DAURound> _workingRounds(
    List<DAURound> baseRounds,
    CompDraft baseline,
  ) => [
    for (final round in baseRounds)
      DAURound(
        dAUroundNumber: round.dAUroundNumber,
        firstGameKickOffUTC: round.firstGameKickOffUTC,
        lastGameKickOffUTC: round.lastGameKickOffUTC,
        adminOverrideRoundStartDate:
            baseline.roundStartOverrides[round.dAUroundNumber],
      ),
  ];

  static bool _sameStart(
    int roundNumber,
    DateTime? candidate,
    List<DAURound> rounds,
    CompDraft baseline,
  ) {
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
            baseline.roundStartOverrides[roundNumber],
          ),
        );
  }

  static DateTime _effectiveStart(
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
}
