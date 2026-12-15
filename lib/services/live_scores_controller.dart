import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/crowdsourcedscore.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/services/auth_aware_stream.dart';
import 'package:daufootytipping/services/live_score_history_entry.dart';
import 'package:daufootytipping/services/tipping_deadline.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:synchronized/synchronized.dart';

/// Owns cached crowd-sourced live scores, its Realtime Database stream and path,
/// its [GamesViewModel] listener for reconciling, and history writes.
class LiveScoresController {
  /// Creates a [LiveScoresController] for [compDbKey] bound to [gamesViewModel].
  LiveScoresController({
    required DatabaseReference database,
    required String compDbKey,
    required Stream<bool> Function() signedIn,
    required GamesViewModel? gamesViewModel,
    required VoidCallback onChanged,
  }) : _db = database,
       _compDbKey = compDbKey,
       _signedIn = signedIn,
       _gamesViewModel = gamesViewModel,
       _onChanged = onChanged;

  final DatabaseReference _db;
  final String _compDbKey;
  final Stream<bool> Function() _signedIn;
  final GamesViewModel? _gamesViewModel;
  final VoidCallback _onChanged;
  StreamSubscription<DatabaseEvent>? _subscription;
  bool _started = false;
  bool _disposed = false;

  final List<Game> _gamesWithLiveScores = [];
  final Map<String, List<CrowdSourcedScore>> _liveScoresByGameDbKey = {};
  final Lock _liveScoreReconcileLock = Lock();
  final Lock _submitLock = Lock();

  DatabaseReference get _liveScoresRef => _db
      .child(p.statsPathRoot)
      .child(_compDbKey)
      .child(p.liveScoresBackendRoot);

  /// Whether any current scores are based on crowd-sourced live scores
  /// rather than official fixture scores.
  bool get hasLiveScoresInUse => _gamesWithLiveScores.isNotEmpty;

  /// Games currently scored from crowd-sourced live data.
  List<Game> get gamesWithLiveScores => List.unmodifiable(_gamesWithLiveScores);

  /// Whether any live score entries are cached or currently attached to games.
  bool get hasPendingOrActiveLiveScores =>
      _liveScoresByGameDbKey.isNotEmpty || _gamesWithLiveScores.isNotEmpty;

  /// Attaches the games listener and starts streaming live scores.
  void start() {
    if (_disposed || _started) {
      return;
    }
    _started = true;
    _gamesViewModel?.addListener(_handleGamesUpdated);
    _subscription =
        authAwareStream<DatabaseEvent>(
          signedIn: _signedIn,
          open: () => _liveScoresRef.onValue,
        ).listen(
          (event) {
            if (_disposed) {
              return;
            }
            unawaited(_handleLiveScoresEvent(event));
          },
          onError: (Object error, StackTrace stackTrace) {
            log(
              'LiveScoresController Error listening to live scores: $error',
              error: error,
              stackTrace: stackTrace,
            );
          },
        );
  }

  void _handleGamesUpdated() {
    if (!hasPendingOrActiveLiveScores) {
      return;
    }
    unawaited(reconcileWithCurrentGames());
  }

  Future<void> _handleLiveScoresEvent(DatabaseEvent event) async {
    try {
      final previousLiveScoreGameDbKeys = _liveScoresByGameDbKey.keys.toSet();
      final nextLiveScoresByGameDbKey = _parseLiveScoresSnapshot(
        event.snapshot,
      );

      _liveScoresByGameDbKey
        ..clear()
        ..addAll(nextLiveScoresByGameDbKey);
      await _reconcile(
        previousLiveScoreGameDbKeys: previousLiveScoreGameDbKeys,
      );
    } catch (e, stackTrace) {
      log(
        'LiveScoresController._handleLiveScoresEvent() Error listening to /${p.statsPathRoot}/${p.liveScoresBackendRoot}: $e',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  Map<String, List<CrowdSourcedScore>> _parseLiveScoresSnapshot(
    DataSnapshot snapshot,
  ) {
    final parsed = <String, List<CrowdSourcedScore>>{};
    if (!snapshot.exists) {
      return parsed;
    }
    final dbData = snapshot.value as Map<Object?, Object?>;
    for (final entry in dbData.entries) {
      final gameDbKey = entry.key as String;
      final liveScoreEntry = Map<String, Object?>.from(entry.value as Map);
      final currentLiveScore = liveScoreEntry['current'] is Map
          ? Map<String, Object?>.from(liveScoreEntry['current'] as Map)
          : liveScoreEntry;
      final crowdSourcedScores = Scoring.fromJson(currentLiveScore)
          .crowdSourcedScores;
      if (crowdSourcedScores != null && crowdSourcedScores.isNotEmpty) {
        parsed[gameDbKey] = crowdSourcedScores;
      }
    }
    return parsed;
  }

  /// Reapplies cached live scores onto the current [GamesViewModel] instances
  /// and removes stale live scores when official scores exist or entries vanish.
  Future<void> reconcileWithCurrentGames() => _reconcile();

  Future<void> _reconcile({
    Set<String> previousLiveScoreGameDbKeys = const {},
  }) {
    return _liveScoreReconcileLock.synchronized(() async {
      if (_disposed) {
        return;
      }

      final gamesWithLiveScores = <Game>[];
      var gameScoringChanged = false;
      final gameDbKeys = <String>{
        ...previousLiveScoreGameDbKeys,
        ..._liveScoresByGameDbKey.keys,
      };

      for (final gameDbKey in gameDbKeys) {
        final game = await _gamesViewModel?.findGame(gameDbKey);
        if (_disposed) {
          return;
        }
        if (game == null) {
          log(
            'LiveScoresController._reconcile() Game $gameDbKey not found locally. Skipping live score entry.',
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
        _gamesViewModel?.liveScoresUpdated();
      }
      if (gameScoringChanged || gamesWithLiveScoresChanged) {
        _onChanged();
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
        'LiveScoresController._reconcile() Ignoring stale live score for game $gameDbKey because official fixture scores exist.',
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
      'LiveScoresController._reconcile() Loaded live score for game ${game.dbkey}',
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

    await _liveScoresRef.update(updates);
    log(
      'LiveScoresController._writeLiveScoreToDb() Wrote ${submittedScores.length} live score entries for game ${game.dbkey}',
    );
  }

  /// Clears cached live score maps and tracked games.
  void clear() {
    _liveScoresByGameDbKey.clear();
    _gamesWithLiveScores.clear();
  }

  /// Marks this controller disposed, detaches listeners, cancels its stream,
  /// and clears its cached live score state.
  void dispose() {
    _disposed = true;
    if (_started) {
      _gamesViewModel?.removeListener(_handleGamesUpdated);
      _started = false;
    }
    unawaited(_subscription?.cancel());
    _subscription = null;
    clear();
  }
}
