import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/services/configured_realtime_database.dart';
import 'package:daufootytipping/services/auth_aware_stream.dart';
import 'package:daufootytipping/services/crashlytics_error_classifier.dart';
import 'package:daufootytipping/services/startup_profiling.dart';
import 'package:daufootytipping/models/team_game_history_item.dart';
import 'package:dau_shared/services/season_teams.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/teams_viewmodel.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';
import 'package:daufootytipping/constants/paths.dart' as p;

class GamesViewModel extends ChangeNotifier {
  // Properties
  List<Game> _games = [];
  final DatabaseReference _db;
  final Stream<bool> Function() _signedIn;
  StreamSubscription<DatabaseEvent>? _gamesStream;
  Future<void> _gamesSnapshotProcessing = Future.value();

  final Completer<void> _initialLoadCompleter = Completer();
  Future<void> get initialLoadComplete => _initialLoadCompleter.future;

  Object? _lastLoadError;

  /// The most recent games listener or snapshot-processing error, cleared on
  /// the next successful snapshot load.
  Object? get lastLoadError => _lastLoadError;

  DAUComp selectedDAUComp;
  final TeamsViewModel _teamsViewModel;

  /// Set by [dispose], so a start-up still waiting does not open a listener.
  bool _disposed = false;
  final bool _ownsTeamsViewModel;
  TeamsViewModel get teamsViewModel => _teamsViewModel;

  final DAUCompsViewModel _dauCompsViewModel;

  // Constructor
  GamesViewModel(
    this.selectedDAUComp,
    this._dauCompsViewModel, {
    TeamsViewModel? teamsViewModel,
    DatabaseReference? database,
    bool autoInitialize = true,
    Stream<bool> Function()? signedIn,
  }) : _ownsTeamsViewModel =
           teamsViewModel == null && !di.isRegistered<TeamsViewModel>(),
       _db = database ?? configuredDatabaseRef(),
       _signedIn = signedIn ?? firebaseSignedInStream,
       _teamsViewModel =
           teamsViewModel ??
           (di.isRegistered<TeamsViewModel>()
               ? di<TeamsViewModel>()
               : TeamsViewModel()) {
    if (autoInitialize) {
      _initialize();
    }
  }

  // Initialize the view model
  void _initialize() async {
    // await teams load to complete
    await _teamsViewModel.initialLoadComplete;
    // await dauComps load to complete
    await _dauCompsViewModel.initialDAUCompLoadComplete;
    if (_disposed) {
      return;
    }
    // Listen to the games in the selected DAUComp
    _listenToGames();
  }

  /// A refusal of the games listener while a user is signed in is a real fault (the
  /// rules or the data), so a release build reports it to Crashlytics, without
  /// ending the session. Signing out closes the listener before the server can
  /// refuse it (see [authAwareStream]), and a dropped connection is not a fault,
  /// so neither is reported.
  void _reportSignedInListenerFailure(Object error, StackTrace stackTrace) {
    if (kDebugMode ||
        FirebaseAuth.instance.currentUser == null ||
        CrashlyticsErrorClassifier.isTransientRealtimeDatabaseDisconnect(
          error,
        )) {
      return;
    }
    unawaited(
      FirebaseCrashlytics.instance.recordError(
        error,
        stackTrace,
        fatal: false,
        reason: 'Games listener failed while signed in',
      ),
    );
  }

  // Database listeners
  void _listenToGames() {
    final DatabaseReference gamesReference = _db.child(_gamesPath);
    _gamesStream =
        authAwareStream<DatabaseEvent>(
          signedIn: _signedIn,
          open: () => gamesReference.onValue,
          onSourceError: (Object error, StackTrace stackTrace) {
            _lastLoadError = error;
            log(
              'GamesViewModel: games listener failed',
              error: error,
              stackTrace: stackTrace,
            );
            _reportSignedInListenerFailure(error, stackTrace);
          },
        ).listen((event) {
          _queueGamesSnapshotProcessing(event.snapshot);
        });
  }

  String get _gamesPath => '${p.gamesPathRoot}/${selectedDAUComp.dbkey}';

  void _queueGamesSnapshotProcessing(DataSnapshot snapshot) {
    _gamesSnapshotProcessing = _gamesSnapshotProcessing
        .then((_) => _applyGamesSnapshot(snapshot))
        .catchError((Object error, StackTrace stackTrace) {
          log('GamesViewModel_handleEvent: recovering after error: $error');
        });
  }

  Future<void> _applyGamesSnapshot(DataSnapshot snapshot) async {
    try {
      final bool isFirstLoad = !_initialLoadCompleter.isCompleted;
      final Object? rawValue = snapshot.value;
      final int entryCount = rawValue is Map ? rawValue.length : 0;
      final int? payloadBytes = StartupProfiling.estimatePayloadBytes(rawValue);
      StartupProfiling.instant(
        'startup.games_snapshot_received',
        arguments: <String, Object?>{
          'exists': snapshot.exists,
          'entryCount': entryCount,
          'payloadBytes': payloadBytes ?? -1,
          'firstLoad': isFirstLoad,
          'compDbKey': selectedDAUComp.dbkey ?? 'unknown',
        },
      );
      _parseSnapshotGames(snapshot);
      _lastLoadError = null;
      if (!_initialLoadCompleter.isCompleted) {
        _initialLoadCompleter.complete();
        StartupProfiling.instant(
          'startup.games_initial_load_complete',
          arguments: <String, Object?>{
            'gameCount': _seasonGames.length,
            'compDbKey': selectedDAUComp.dbkey ?? 'unknown',
          },
        );
      }
    } catch (e) {
      _lastLoadError = e;
      log('Error in GamesViewModel_handleEvent: $e');
      if (!_initialLoadCompleter.isCompleted) _initialLoadCompleter.complete();
      rethrow;
    } finally {
      notifyListeners();
      log('GamesViewModel_handleEvent: notifyListeners()');
    }
  }

  void _parseSnapshotGames(DataSnapshot snapshot) {
    if (!snapshot.exists) {
      // A deleted games node leaves no games, not the last ones seen.
      log('No games found for DAUComp ${selectedDAUComp.name}');
      _games = [];
      return;
    }
    final allGames = snapshot.value as Map<Object?, Object?>;
    final gamesList = [
      for (final MapEntry(key: dbKey, value: rawGame) in allGames.entries)
        _gameFromJson(dbKey as String, rawGame) ??
            (throw Exception(
              'Error in GamesViewModel_handleEvent: homeTeam or awayTeam is null',
            )),
    ];
    gamesList.sort();
    _games = gamesList;
    final droppedGamesCount = gamesList.length - _seasonGames.length;
    if (droppedGamesCount > 0) {
      log(
        'GamesViewModel: ignored $droppedGamesCount out-of-season games for ${selectedDAUComp.name}.',
      );
    }
    log(
      'GamesViewModel_handleEvent: received ${_games.length} fixture rows for ${selectedDAUComp.name}',
    );
  }

  Future<List<Game>> getGames() async {
    await initialLoadComplete;
    return _seasonGames.toList();
  }

  /// The season's games once a snapshot has loaded without error, otherwise
  /// null, for callers that cannot wait.
  List<Game>? get loadedGames =>
      _initialLoadCompleter.isCompleted && _lastLoadError == null
      ? _seasonGames.toList()
      : null;

  Future<void> refreshFromServer() async {
    await _teamsViewModel.initialLoadComplete;
    await _dauCompsViewModel.initialDAUCompLoadComplete;
    final DataSnapshot snapshot = await _db.child(_gamesPath).get();
    await _applyGamesSnapshot(snapshot);
  }

  void liveScoresUpdated() {
    notifyListeners();
  }

  Future<Game?> findGame(String gameDbKey) async {
    await initialLoadComplete;
    return _seasonGames.firstWhereOrNull((game) => game.dbkey == gameDbKey);
  }

  Future<List<Game>> getGamesForRound(DAURound dauRound) async {
    await initialLoadComplete;

    List<Game> gamesForRound = _seasonGames
        .where(
          (game) =>
              game.getDAURound(selectedDAUComp)?.dAUroundNumber ==
              dauRound.dAUroundNumber,
        )
        .toList();

    return gamesForRound;
  }

  // Round dates can change independently of the games snapshot. Historical
  // competitions retain the year filter used to exclude other seasons' data.
  Iterable<Game> get _seasonGames {
    final year = selectedDAUComp.configuredSeasonYear();
    if (year == null) return _games;
    final activeKey = _dauCompsViewModel.activeDAUComp?.dbkey;
    final active = activeKey != null && selectedDAUComp.dbkey == activeKey;
    return _games.where(
      (game) =>
          game.startTimeUTC.year == year ||
          (active && _fallsWithinScheduledRounds(game)),
    );
  }

  // The active schedule can cross New Year. Keep its published final kickoff
  // as the upper bound so a stray game from a later season is still excluded.
  bool _fallsWithinScheduledRounds(Game game) =>
      Game.roundForKickoff(
        kickoffUTC: game.startTimeUTC,
        league: game.league,
        rounds: selectedDAUComp.daurounds,
        aflCutoffUTC: selectedDAUComp.aflRegularCompEndDateUTC,
        nrlCutoffUTC: selectedDAUComp.nrlRegularCompEndDateUTC,
        boundFinalRoundByEndDate: true,
      ) !=
      null;

  /// Builds a game from its database JSON, or null when either team is unknown.
  Game? _gameFromJson(String gameDbKey, Object? rawGame) {
    final gameAsJSON = Map<String, Object?>.from(rawGame as Map);
    final league = gameDbKey.split('-').first;
    final homeTeam = _teamsViewModel.findTeam(
      '$league-${gameAsJSON['HomeTeam']}',
    );
    final awayTeam = _teamsViewModel.findTeam(
      '$league-${gameAsJSON['AwayTeam']}',
    );
    if (homeTeam == null || awayTeam == null) return null;

    return Game.fromJson(gameDbKey, gameAsJSON, homeTeam, awayTeam)
      ..scoring = Scoring(
        homeTeamScore: gameAsJSON['HomeTeamScore'] as int?,
        awayTeamScore: gameAsJSON['AwayTeamScore'] as int?,
      );
  }

  /// [targetTeam]'s and its opponent's scores in [game], or null until both
  /// teams have a score.
  ({int team, int opponent})? _scoresFor(Game game, Team targetTeam) {
    final homeScore = game.scoring?.homeTeamScore;
    final awayScore = game.scoring?.awayTeamScore;
    if (homeScore == null || awayScore == null) return null;
    return game.homeTeam.dbkey == targetTeam.dbkey
        ? (team: homeScore, opponent: awayScore)
        : (team: awayScore, opponent: homeScore);
  }

  // Helper method to calculate ladder points for a game
  int _calculateLadderPoints(({int team, int opponent}) scores, League league) {
    if (scores.team > scores.opponent) {
      // Target team won
      return league == League.afl ? 4 : 2;
    } else if (scores.team < scores.opponent) {
      // Target team lost
      return 0;
    } else {
      // Draw
      return league == League.afl ? 2 : 1;
    }
  }

  // Helper method to determine the result string (W, L, D)
  String _determineResult(({int team, int opponent}) scores) {
    if (scores.team > scores.opponent) return "Won";
    if (scores.team < scores.opponent) return "Lost";
    return "Draw";
  }

  Future<List<TeamGameHistoryItem>> getCompleteTeamGameHistory(
    Team targetTeam,
    League league,
  ) async {
    await initialLoadComplete;
    await _teamsViewModel.initialLoadComplete;

    List<TeamGameHistoryItem> historyItems = [];
    List<DAUComp> allDAUComps = _dauCompsViewModel.daucomps;

    for (DAUComp dauComp in allDAUComps) {
      final compDbKey = dauComp.dbkey;
      if (compDbKey == null) continue;

      for (final game in await _fetchGamesForDAUCompKey(compDbKey)) {
        final isTargetTeamInvolved =
            game.homeTeam.dbkey == targetTeam.dbkey ||
            game.awayTeam.dbkey == targetTeam.dbkey;
        if (!isTargetTeamInvolved || game.league != league) continue;
        final scores = _scoresFor(game, targetTeam);
        if (scores == null) continue;

        final isHomeGame = game.homeTeam.dbkey == targetTeam.dbkey;
        final opponentTeam = isHomeGame ? game.awayTeam : game.homeTeam;

        historyItems.add(
          TeamGameHistoryItem(
            opponentName: opponentTeam.name,
            opponentDbKey: opponentTeam.dbkey,
            teamScore: scores.team,
            opponentScore: scores.opponent,
            result: _determineResult(scores),
            ladderPoints: _calculateLadderPoints(scores, league),
            gameDate: game.startTimeUTC,
            roundNumber: game.fixtureRoundNumber,
            competitionName:
                dauComp.name, // Add competition name for year grouping
            isHomeGame: isHomeGame,
          ),
        );
      }
    }

    // Sort results by gameDate in descending order
    historyItems.sort((a, b) => b.gameDate.compareTo(a.gameDate));

    return historyItems;
  }

  List<Game> _filterGamesForMatchup(
    List<Game> games,
    Team teamA,
    Team teamB,
    League league,
  ) {
    return games.where((game) {
      bool isCorrectLeague = game.league == league;
      bool hasScores =
          game.scoring?.homeTeamScore != null &&
          game.scoring?.awayTeamScore != null;
      bool teamsInvolved =
          (game.homeTeam.dbkey == teamA.dbkey &&
              game.awayTeam.dbkey == teamB.dbkey) ||
          (game.homeTeam.dbkey == teamB.dbkey &&
              game.awayTeam.dbkey == teamA.dbkey);
      return isCorrectLeague && hasScores && teamsInvolved;
    }).toList();
  }

  final Map<String, List<Game>> _gamesByDAUCompKeyCache = {};

  Future<List<Game>> _fetchGamesForDAUCompKey(String dauCompDbKey) async {
    log(
      'GamesViewModel_fetchGamesForDAUCompKey: Fetching games for DAUComp key $dauCompDbKey',
    );

    final cachedGames = _gamesByDAUCompKeyCache[dauCompDbKey];
    if (cachedGames != null) return cachedGames;
    // A copy of the games a test supplies for this comp, if any.
    final testGames = testGamesByCompKey?[dauCompDbKey];
    if (testGames != null) return List<Game>.of(testGames);

    List<Game> fetchedGames = [];
    try {
      await _teamsViewModel.initialLoadComplete; // teams to build games with

      final event = await _db.child('${p.gamesPathRoot}/$dauCompDbKey').once();
      if (event.snapshot.exists) {
        final allGamesData = event.snapshot.value as Map<Object?, Object?>;
        final games = <Game>[];
        for (final MapEntry(key: gameDbKey, value: rawGame)
            in allGamesData.entries) {
          final game = _gameFromJson(gameDbKey as String, rawGame);
          if (game == null) {
            log(
              'GamesViewModel_fetchGamesForDAUCompKey: Warning - homeTeam or awayTeam is null for game $gameDbKey in DAUComp $dauCompDbKey. Skipping game.',
            );
            continue;
          }
          games.add(game);
        }
        fetchedGames = games;
      }
      log(
        'GamesViewModel_fetchGamesForDAUCompKey: Found ${fetchedGames.length} games for DAUComp $dauCompDbKey from Firebase',
      );
    } catch (e) {
      log(
        'GamesViewModel_fetchGamesForDAUCompKey: Error fetching games for DAUComp $dauCompDbKey: $e',
      );
    }
    _gamesByDAUCompKeyCache[dauCompDbKey] = fetchedGames;
    return fetchedGames;
  }

  /// Keys of the teams that play in more than one round of at least one
  /// comp's stored games, each comp counted on its own. Finals placeholders
  /// such as "1st" play in one round of a comp, or in none.
  Future<Set<String>> teamKeysInSeveralRoundsOfAnyComp() async {
    await initialLoadComplete;
    return {
      for (final compKey in _dauCompsViewModel.daucomps.map((c) => c.dbkey))
        if (compKey != null)
          ...teamKeysInSeveralRounds(await _fetchGamesForDAUCompKey(compKey)),
    };
  }

  Future<List<Game>> getCompleteMatchupHistory(
    Team teamA,
    Team teamB,
    League league,
  ) async {
    log(
      'GamesViewModel_getCompleteMatchupHistory: Called for ${teamA.name} vs ${teamB.name}, league ${league.name}',
    );

    await initialLoadComplete;
    await _teamsViewModel.initialLoadComplete;

    List<Game> allMatchupGames = [];

    List<DAUComp> allDAUComps = _dauCompsViewModel.daucomps;

    log(
      'GamesViewModel_getCompleteMatchupHistory: Found ${allDAUComps.length} DAUComps to check.',
    );

    for (DAUComp dauComp in allDAUComps) {
      final compDbKey = dauComp.dbkey;
      if (compDbKey == null) {
        log(
          'GamesViewModel_getCompleteMatchupHistory: Skipping a DAUComp with null dbkey.',
        );
        continue;
      }
      log(
        'GamesViewModel_getCompleteMatchupHistory: Fetching games for DAUComp ${dauComp.name} ($compDbKey)',
      );
      List<Game> gamesFromThisDAUComp = await _fetchGamesForDAUCompKey(
        compDbKey,
      );
      List<Game> filteredGames = _filterGamesForMatchup(
        gamesFromThisDAUComp,
        teamA,
        teamB,
        league,
      );
      allMatchupGames.addAll(filteredGames);
      log(
        'GamesViewModel_getCompleteMatchupHistory: Added ${filteredGames.length} games from DAUComp ${dauComp.name}. Total matchups so far: ${allMatchupGames.length}',
      );
    }

    allMatchupGames.sort((a, b) => b.startTimeUTC.compareTo(a.startTimeUTC));
    log(
      'GamesViewModel_getCompleteMatchupHistory: Total ${allMatchupGames.length} matchup games found across all DAUComps.',
    );
    return allMatchupGames;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_gamesStream?.cancel());
    if (_ownsTeamsViewModel) {
      _teamsViewModel.dispose();
    }
    super.dispose();
  }

  // --- Testability additions ---
  @visibleForTesting
  void completeInitialLoadForTest() {
    if (!_initialLoadCompleter.isCompleted) {
      _initialLoadCompleter.complete();
    }
  }

  @visibleForTesting
  Map<String, List<Game>>? testGamesByCompKey;
  // --- End Testability additions ---
}
