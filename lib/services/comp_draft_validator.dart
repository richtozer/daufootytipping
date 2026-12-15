import 'package:collection/collection.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/services/comp_draft.dart';
import 'package:daufootytipping/services/daucomp_round_linker.dart';
import 'package:daufootytipping/services/rounds_linking_service.dart';

/// Stateless validation and draft comp construction for [CompDraft] edits.
class CompDraftValidator {
  /// Creates a [CompDraftValidator].
  const CompDraftValidator();

  static const DauCompRoundLinker _roundLinker = DauCompRoundLinker();
  static const RoundsLinkingService _roundsLinking = RoundsLinkingService();

  /// Returns unique games by [Game.dbkey] across [sources], preserving the
  /// first instance seen for each key.
  static List<Game> uniqueGames(Iterable<Iterable<Game>> sources) {
    final byKey = <String, Game>{};
    for (final source in sources) {
      for (final game in source) {
        byKey.putIfAbsent(game.dbkey, () => game);
      }
    }
    return byKey.values.toList();
  }

  /// Validates [candidate] cutoffs and round starts against [baseline],
  /// [baseRounds], and [allGames], returning a user-facing error or `null`.
  String? validate({
    required CompDraft baseline,
    required CompDraft candidate,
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
          baseRounds: baseRounds,
          cutoffs: cutoffs,
          allGames: allGames,
        );
  }

  /// Links [allGames] onto detached preview [rounds] using [draft] cutoffs.
  ({
    List<DAURound> draftRounds,
    List<Game> unassignedGames,
    List<SplitRoundGame> splitRoundGames,
  })
  linkPreview({
    required List<DAURound> rounds,
    required CompDraft draft,
    required DAUComp? existingComp,
    required ({DateTime? nrl, DateTime? afl}) cutoffs,
    required List<Game> allGames,
  }) {
    if (rounds.isEmpty) {
      return (
        draftRounds: const [],
        unassignedGames: const [],
        splitRoundGames: const [],
      );
    }
    final result = _roundLinker.linkGames(
      allRounds: rounds,
      comp: buildDraftComp(
        draft: draft,
        existingComp: existingComp,
        rounds: rounds,
        cutoffs: cutoffs,
      ),
      allGames: allGames,
    );
    return (
      draftRounds: rounds,
      unassignedGames: result.unassignedGames,
      splitRoundGames: result.splitRoundGames,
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
    final baseText = league == League.nrl
        ? baseline.nrlRegularCompEndDate
        : baseline.aflRegularCompEndDate;
    final baseCutoff = CompDraft.tryParseCutoff(baseText);
    if (CompDraft.sameInstant(newCutoff, baseCutoff) || newCutoff == null) {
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
    required List<DAURound> baseRounds,
    required ({DateTime? nrl, DateTime? afl}) cutoffs,
    required List<Game> allGames,
  }) {
    final baselineRounds = CompDraft.copyRoundBoundaries(baseRounds);
    final changedNumbers = <int>[
      for (final entry in candidate.roundStartOverrides.entries)
        if (!_sameStart(entry.key, entry.value, baselineRounds, baseline))
          entry.key,
    ]..sort();
    if (changedNumbers.isEmpty) {
      return null;
    }

    final knownNumbers = {
      for (final round in baselineRounds) round.dAUroundNumber,
    };
    for (final roundNumber in changedNumbers) {
      if (!knownNumbers.contains(roundNumber)) {
        return 'Round $roundNumber was not found.';
      }
    }

    final changedSet = changedNumbers.toSet();
    final candidateRounds = _candidateRounds(
      baseRounds: baseRounds,
      candidate: candidate,
      changedSet: changedSet,
    );
    return _orderingError(candidateRounds, changedSet) ??
        _scoredGameMoveError(
          baselineRounds: baselineRounds,
          candidateRounds: candidateRounds,
          cutoffs: cutoffs,
          allGames: allGames,
        );
  }

  static List<DAURound> _candidateRounds({
    required List<DAURound> baseRounds,
    required CompDraft candidate,
    required Set<int> changedSet,
  }) {
    final rounds = CompDraft.copyRoundBoundaries(baseRounds);
    for (final round in rounds) {
      final number = round.dAUroundNumber;
      if (changedSet.contains(number)) {
        round.adminOverrideRoundStartDate =
            candidate.roundStartOverrides[number];
      }
    }
    return rounds;
  }

  static String? _orderingError(
    List<DAURound> candidateRounds,
    Set<int> changedSet,
  ) {
    for (var i = 1; i < candidateRounds.length; i++) {
      final prev = candidateRounds[i - 1];
      final curr = candidateRounds[i];
      if (!curr.getRoundStartDate().isAfter(prev.getRoundStartDate())) {
        if (changedSet.contains(prev.dAUroundNumber) &&
            !changedSet.contains(curr.dAUroundNumber)) {
          return 'Round ${prev.dAUroundNumber} start must be before Round ${curr.dAUroundNumber} start.';
        }
        return 'Round ${curr.dAUroundNumber} start must be after Round ${prev.dAUroundNumber} start.';
      }
    }
    return null;
  }

  static String? _scoredGameMoveError({
    required List<DAURound> baselineRounds,
    required List<DAURound> candidateRounds,
    required ({DateTime? nrl, DateTime? afl}) cutoffs,
    required List<Game> allGames,
  }) {
    for (final game in allGames) {
      if (!game.hasOfficialScore) {
        continue;
      }
      final beforeRound = Game.roundForKickoff(
        kickoffUTC: game.startTimeUTC,
        league: game.league,
        rounds: baselineRounds,
        aflCutoffUTC: cutoffs.afl,
        nrlCutoffUTC: cutoffs.nrl,
      );
      final afterRound = Game.roundForKickoff(
        kickoffUTC: game.startTimeUTC,
        league: game.league,
        rounds: candidateRounds,
        aflCutoffUTC: cutoffs.afl,
        nrlCutoffUTC: cutoffs.nrl,
      );
      if (beforeRound?.dAUroundNumber != afterRound?.dAUroundNumber) {
        return 'Cannot move scored game ${game.dbkey} from Round ${beforeRound?.dAUroundNumber ?? 'none'} to Round ${afterRound?.dAUroundNumber ?? 'none'}.';
      }
    }
    return null;
  }

  static bool _sameStart(
    int roundNumber,
    DateTime? candidateOverride,
    List<DAURound> rounds,
    CompDraft baseline,
  ) {
    final round = rounds.firstWhereOrNull(
      (r) => r.dAUroundNumber == roundNumber,
    );
    if (round == null) {
      return CompDraft.sameInstant(
        candidateOverride,
        baseline.roundStartOverrides[roundNumber],
      );
    }
    return round
        .roundStartDateWithOverride(candidateOverride)
        .isAtSameMomentAs(
          round.roundStartDateWithOverride(
            baseline.roundStartOverrides[roundNumber],
          ),
        );
  }
}
