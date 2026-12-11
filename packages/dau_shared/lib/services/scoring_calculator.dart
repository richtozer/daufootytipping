import '../models/game.dart';
import '../models/tipper.dart';
import '../models/tip.dart';
import '../models/scoring_roundstats.dart';
import '../models/scoring_gamestats.dart';
import '../models/league.dart';
import '../models/scoring.dart';

class ScoringCalculator {
  /// Pure deterministic mathematical calculator for round stats of a tipper.
  static RoundStats calculateRoundStatsForTipper({
    required int roundNumber,
    required List<Game> games,
    required Map<String, Tip> tipsByGameKey,
    required DateTime now,
  }) {
    final stats = RoundStats(
      roundNumber: roundNumber,
      aflPoints: 0,
      nrlPoints: 0,
      aflMaxPoints: 0,
      nrlMaxPoints: 0,
      aflMarginTips: 0,
      nrlMarginTips: 0,
      aflMarginUPS: 0,
      nrlMarginUPS: 0,
      aflTipsOutstanding: 0,
      nrlTipsOutstanding: 0,
      rank: 0,
      rankChange: 0,
    );

    for (var game in games) {
      _accumulateGameRoundStats(stats, game, tipsByGameKey[game.dbkey], now);
    }

    return stats;
  }

  static void _accumulateGameRoundStats(
    RoundStats stats,
    Game game,
    Tip? tip,
    DateTime now,
  ) {
    if (tip == null) {
      if (game.league == League.afl) {
        stats.aflTipsOutstanding++;
      } else {
        stats.nrlTipsOutstanding++;
      }
      return;
    }

    int marginTip = (tip.tip == GameResult.a || tip.tip == GameResult.e)
        ? 1
        : 0;
    if (game.league == League.afl) {
      stats.aflMarginTips += marginTip;
    } else {
      stats.nrlMarginTips += marginTip;
    }

    // Using the time-injected game state evaluator
    final gameStatus = game.getGameState(now);
    if (gameStatus != GameState.notStarted &&
        gameStatus != GameState.startingSoon) {
      _accumulateStartedGameStats(stats, game, tip);
    }
  }

  static void _accumulateStartedGameStats(
    RoundStats stats,
    Game game,
    Tip tip,
  ) {
    final result = game.calculatedResult;
    int points = Scoring.getTipPointsCalculated(game.league, result, tip.tip);
    int maxPoints = Scoring.getTipPointsCalculated(game.league, result, result);

    if (game.league == League.afl) {
      stats.aflPoints += points;
      stats.aflMaxPoints += maxPoints;
    } else {
      stats.nrlPoints += points;
      stats.nrlMaxPoints += maxPoints;
    }

    final marginUPS =
        (result == GameResult.a && tip.tip == GameResult.a) ||
            (result == GameResult.e && tip.tip == GameResult.e)
        ? 1
        : 0;
    if (game.league == League.afl) {
      stats.aflMarginUPS += marginUPS;
    } else {
      stats.nrlMarginUPS += marginUPS;
    }
  }

  /// Pure deterministic mathematical calculator for game tipped statistics.
  /// Preserves the historical behavior where:
  /// 1. Denominator for average points is the total count of the cohort (tipsForCohort.length), including null/untipped slots.
  /// 2. `averagePointsTipCount` is the count of non-null tips.
  static GameStatsEntry calculateGameStatsEntry({
    required List<Tipper> cohortTippers,
    required List<Tip?> tipsForCohort,
  }) {
    if (cohortTippers.length != tipsForCohort.length) {
      throw ArgumentError(
        'cohortTippers (length ${cohortTippers.length}) and tipsForCohort (length ${tipsForCohort.length}) '
        'lists must have the same length and be aligned.',
      );
    }

    double runningAveragePointsTotal = 0.0;
    int runningAveragePointsCountTips = 0;
    for (final Tip? tip in tipsForCohort) {
      runningAveragePointsCountTips++;
      runningAveragePointsTotal += tip?.getTipPointsCalculated() ?? 0;
    }

    final gameStatsEntry = GameStatsEntry(
      percentages: const TipPercentages(
        homeMargin: 0.0,
        home: 0.0,
        draw: 0.0,
        away: 0.0,
        awayMargin: 0.0,
      ),
    );

    _applyTipPercentages(gameStatsEntry, tipsForCohort);

    if (runningAveragePointsCountTips > 0) {
      gameStatsEntry.averagePoints = gameStatsEntry.reducePrecision(
        runningAveragePointsTotal / runningAveragePointsCountTips,
      );
    } else {
      gameStatsEntry.averagePoints = 0.0;
    }
    gameStatsEntry.averagePointsTipCount = tipsForCohort
        .where((tip) => tip != null)
        .length;

    return gameStatsEntry;
  }

  static void _applyTipPercentages(
    GameStatsEntry entry,
    List<Tip?> tipsForCohort,
  ) {
    final totalTippers = tipsForCohort.length;
    if (totalTippers == 0) {
      return;
    }

    for (GameResult gameResult in GameResult.values) {
      int totalTippersTipped = 0;
      for (final Tip? tip in tipsForCohort) {
        if (tip?.tip == gameResult) {
          totalTippersTipped++;
        }
      }

      double val = totalTippersTipped / totalTippers;
      switch (gameResult) {
        case GameResult.a:
          entry.percentageTippedHomeMargin = entry.reducePrecision(val);
          break;
        case GameResult.b:
          entry.percentageTippedHome = entry.reducePrecision(val);
          break;
        case GameResult.c:
          entry.percentageTippedDraw = entry.reducePrecision(val);
          break;
        case GameResult.d:
          entry.percentageTippedAway = entry.reducePrecision(val);
          break;
        case GameResult.e:
          entry.percentageTippedAwayMargin = entry.reducePrecision(val);
          break;
        case GameResult.z:
          break;
      }
    }
  }
}
