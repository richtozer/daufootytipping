import 'dart:developer';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/crowdsourcedscore.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/services/live_score_history_entry.dart';
import 'package:daufootytipping/services/tipping_deadline.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:synchronized/synchronized.dart';

/// Owns cached crowd-sourced live scores, reconciles them against active
/// fixtures, and writes history entries to Realtime Database.
class LiveScoresController {
  LiveScoresController({
    required DatabaseReference database,
    required String Function() compDbKey,
    this.gamesViewModel,
    this.onNotify,
  }) : _db = database,
       _compDbKey = compDbKey;

  final DatabaseReference _db;
  final String Function() _compDbKey;
  GamesViewModel? gamesViewModel;
  VoidCallback? onNotify;
  bool _disposed = false;

  final List<Game> _gamesWithLiveScores = [];
  final Map<String, List<CrowdSourcedScore>> _liveScoresByGameDbKey = {};
  final Lock _liveScoreReconcileLock = Lock();
  final Lock _submitLock = Lock();

  /// Whether any current scores are based on crowd-sourced live scores
  /// rather than official fixture scores.
  bool get hasLiveScoresInUse => _gamesWithLiveScores.isNotEmpty;

  /// Games currently scored from crowd-sourced live data.
  List<Game> get gamesWithLiveScores =>
      List<Game>.unmodifiable(_gamesWithLiveScores);

  /// Whether any live score entries are cached or currently attached to games.
  bool get hasPendingOrActiveLiveScores =>
      _liveScoresByGameDbKey.isNotEmpty || _gamesWithLiveScores.isNotEmpty;

  /// Parses an incoming live-scores snapshot and reconciles with loaded games.
  Future<void> handleLiveScoresEvent(DatabaseEvent event) async {
    try {
      final previousLiveScoreGameDbKeys = _liveScoresByGameDbKey.keys.toSet();
      final nextLiveScoresByGameDbKey = <String, List<CrowdSourcedScore>>{};

      if (event.snapshot.exists) {
        final dbData = event.snapshot.value as Map<Object?, Object?>;
        for (final entry in dbData.entries) {
          final gameDbKey = entry.key as String;
          final liveScoreEntry = Map<String, Object?>.from(entry.value as Map);
          final currentLiveScore = liveScoreEntry['current'] is Map
              ? Map<String, Object?>.from(liveScoreEntry['current'] as Map)
              : liveScoreEntry;
          final crowdSourcedScores = Scoring.fromJson(currentLiveScore)
              .crowdSourcedScores;
          if (crowdSourcedScores != null && crowdSourcedScores.isNotEmpty) {
            nextLiveScoresByGameDbKey[gameDbKey] = crowdSourcedScores;
          }
        }
      }

      _liveScoresByGameDbKey
        ..clear()
        ..addAll(nextLiveScoresByGameDbKey);
      await reconcileWithCurrentGames(
        previousLiveScoreGameDbKeys: previousLiveScoreGameDbKeys,
      );
    } catch (e) {
      log(
        'StatsViewModel._handleEventLiveScores() Error listening to /${p.statsPathRoot}/live_scores: $e',
      );
      rethrow;
    }
  }

  /// Reapplies cached live scores onto the current [GamesViewModel] instances
  /// and removes stale live scores when official scores exist or entries vanish.
  Future<void> reconcileWithCurrentGames({
    Set<String> previousLiveScoreGameDbKeys = const <String>{},
  }) {
    return _liveScoreReconcileLock.synchronized(() async {
      if (_disposed) {
        return;
      }

      final currentGamesViewModel = gamesViewModel;
      final gamesWithLiveScores = <Game>[];
      var gameScoringChanged = false;
      final gameDbKeys = <String>{
        ...previousLiveScoreGameDbKeys,
        ..._liveScoresByGameDbKey.keys,
      };

      for (final gameDbKey in gameDbKeys) {
        final game = await currentGamesViewModel?.findGame(gameDbKey);
        if (_disposed) {
          return;
        }
        if (game == null) {
          log(
            'StatsViewModel._reconcileLiveScoresWithCurrentGames() Game $gameDbKey not found locally. Skipping live score entry.',
          );
          continue;
        }

        final applied = _applyCachedLiveScore(gameDbKey, game);
        gameScoringChanged = gameScoringChanged || applied.scoringChanged;
        if (applied.showsLiveScore) {
          gamesWithLiveScores.add(game);
        }
      }

      final gamesWithLiveScoresChanged = !listEquals(
        _gamesWithLiveScores,
        gamesWithLiveScores,
      );
      if (gamesWithLiveScoresChanged) {
        _gamesWithLiveScores
          ..clear()
          ..addAll(gamesWithLiveScores);
      }

      if (gameScoringChanged) {
        currentGamesViewModel?.liveScoresUpdated();
      }
      if (gameScoringChanged || gamesWithLiveScoresChanged) {
        onNotify?.call();
      }
    });
  }

  /// Puts the cached live score for [gameDbKey] on [game], or takes away one
  /// no longer cached. A game with an official score keeps it and shows no
  /// live score.
  ({bool showsLiveScore, bool scoringChanged}) _applyCachedLiveScore(
    String gameDbKey,
    Game game,
  ) {
    final crowdSourcedScores = _liveScoresByGameDbKey[gameDbKey];
    if (crowdSourcedScores == null) {
      final hadLiveScore = game.scoring?.crowdSourcedScores != null;
      if (hadLiveScore) {
        game.scoring?.crowdSourcedScores = null;
      }
      return (showsLiveScore: false, scoringChanged: hadLiveScore);
    }

    if (_hasOfficialFixtureScores(game)) {
      log(
        'StatsViewModel._reconcileLiveScoresWithCurrentGames() Ignoring stale live score for game $gameDbKey because official fixture scores exist.',
      );
      return (showsLiveScore: false, scoringChanged: false);
    }

    var scoringChanged = false;
    if (game.scoring == null) {
      game.scoring = Scoring(crowdSourcedScores: crowdSourcedScores);
      scoringChanged = true;
    } else if (!identical(
      game.scoring?.crowdSourcedScores,
      crowdSourcedScores,
    )) {
      game.scoring?.crowdSourcedScores = crowdSourcedScores;
      scoringChanged = true;
    }
    log(
      'StatsViewModel._reconcileLiveScoresWithCurrentGames() Loaded live score for game ${game.dbkey}',
    );
    return (showsLiveScore: true, scoringChanged: scoringChanged);
  }

  bool _hasOfficialFixtureScores(Game game) {
    return game.scoring != null &&
        game.scoring!.homeTeamScore != null &&
        game.scoring!.awayTeamScore != null;
  }

  /// Validates tipping cutoff and records updated live scores atomically.
  Future<void> submitLiveScores({
    required Tip tip,
    required String homeScore,
    required String awayScore,
    required String originalHomeScore,
    required String originalAwayScore,
  }) async {
    await _submitLock.synchronized(() async {
      if (tippingIsOpen(tip.game.startTimeUTC)) {
        throw StateError(
          'Live scoring is not open yet. Please try again in a moment.',
        );
      }
      final scoresToAdd = _buildScoresToSubmit(
        tip: tip,
        homeScore: homeScore,
        awayScore: awayScore,
        originalHomeScore: originalHomeScore,
        originalAwayScore: originalAwayScore,
      );

      // Add all scores atomically; backend triggers recalculate scoring.
      await _addMultipleLiveScores(tip.game, scoresToAdd);
    });
  }

  List<CrowdSourcedScore> _buildScoresToSubmit({
    required Tip tip,
    required String homeScore,
    required String awayScore,
    required String originalHomeScore,
    required String originalAwayScore,
  }) {
    final currentHomeScore = tip.game.scoring?.currentScore(ScoringTeam.home);
    final currentAwayScore = tip.game.scoring?.currentScore(ScoringTeam.away);
    final homeScoreChanged = homeScore != originalHomeScore;
    final awayScoreChanged = awayScore != originalAwayScore;
    final tipperDbKey =
        tip.tipper.dbkey ??
        (throw StateError('A live score needs a saved tipper.'));

    final scoresToAdd = <CrowdSourcedScore>[];
    void addScore(ScoringTeam scoreTeam, String score) {
      scoresToAdd.add(
        CrowdSourcedScore(
          DateTime.now().toUtc(),
          scoreTeam,
          tipperDbKey,
          int.parse(score),
          false,
        ),
      );
    }

    if (homeScoreChanged) {
      addScore(ScoringTeam.home, homeScore);
    }
    if (awayScoreChanged) {
      addScore(ScoringTeam.away, awayScore);
    }
    if (scoresToAdd.isNotEmpty) {
      if (!homeScoreChanged && currentHomeScore == null) {
        addScore(ScoringTeam.home, homeScore);
      }
      if (!awayScoreChanged && currentAwayScore == null) {
        addScore(ScoringTeam.away, awayScore);
      }
    }
    return scoresToAdd;
  }

  Future<void> _addMultipleLiveScores(
    Game game,
    List<CrowdSourcedScore> crowdSourcedScores,
  ) async {
    if (crowdSourcedScores.isEmpty) {
      return;
    }

    final oldScoring = game.scoring;
    final scores = <CrowdSourcedScore>[
      ...?oldScoring?.crowdSourcedScores,
      ...crowdSourcedScores,
    ];
    game.scoring = oldScoring == null
        ? Scoring(crowdSourcedScores: scores)
        : oldScoring.copyWith(crowdSourcedScores: scores);

    _trimOldestTeamScores(scores, crowdSourcedScores);
    await _writeLiveScoreToDb(game, crowdSourcedScores);
  }

  // When an updated team has more than three scores, drop its oldest.
  void _trimOldestTeamScores(
    List<CrowdSourcedScore> scores,
    List<CrowdSourcedScore> addedScores,
  ) {
    for (final scoreTeam in {ScoringTeam.home, ScoringTeam.away}) {
      if (!addedScores.any((score) => score.scoreTeam == scoreTeam)) {
        continue;
      }
      final teamScores = scores.where((score) => score.scoreTeam == scoreTeam);
      if (teamScores.length <= 3) {
        continue;
      }
      final oldestSubmittedTime = teamScores
          .reduce(
            (oldest, score) =>
                oldest.submittedTimeUTC.isBefore(score.submittedTimeUTC)
                ? oldest
                : score,
          )
          .submittedTimeUTC;
      scores.removeWhere(
        (score) =>
            score.scoreTeam == scoreTeam &&
            score.submittedTimeUTC == oldestSubmittedTime,
      );
    }
  }

  /// Records [submittedScores] for [game], one create-only entry each under the
  /// game's `history`. That is all a client may write: the running score
  /// (`current`) is built from the history by the server and arrives through the
  /// live scores listener.
  Future<void> _writeLiveScoreToDb(
    Game game,
    List<CrowdSourcedScore> submittedScores,
  ) async {
    if (!_gamesWithLiveScores.contains(game)) {
      _gamesWithLiveScores.add(game);
    }

    final updates = <String, Object?>{
      for (final score in submittedScores)
        '${game.dbkey}/history/${liveScoreHistoryKey(score)}':
            liveScoreHistoryEntry(score),
    };

    await _db
        .child(p.statsPathRoot)
        .child(_compDbKey())
        .child(p.liveScoresBackendRoot)
        .update(updates);
    log(
      'StatsViewModel._writeLiveScoreToDb() Wrote ${submittedScores.length} live score entries for game ${game.dbkey}',
    );
  }

  /// Clears cached live score maps and tracked games.
  void clear() {
    _liveScoresByGameDbKey.clear();
    _gamesWithLiveScores.clear();
  }

  /// Marks this controller disposed and clears its cached live score state.
  void dispose() {
    _disposed = true;
    clear();
  }
}
