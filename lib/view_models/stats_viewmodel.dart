import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/scoring_gamestats.dart';
import 'package:daufootytipping/models/scoring_leaderboard.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/scoring_roundwinners.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/services/auth_aware_stream.dart';
import 'package:daufootytipping/services/configured_realtime_database.dart';
import 'package:daufootytipping/services/game_stats_read_retry.dart';
import 'package:daufootytipping/services/game_stats_store.dart';
import 'package:daufootytipping/services/live_scores_controller.dart';
import 'package:daufootytipping/services/round_stats_snapshot_parser.dart';
import 'package:daufootytipping/services/stats_standings_calculator.dart'
    as standings;
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:synchronized/synchronized.dart';
import 'package:watch_it/watch_it.dart';

export 'package:daufootytipping/services/game_stats_store.dart'
    show GameStatsLoadState;

// Use shared root; keep versioned leaves local to file for clarity
const String statsPathRootLocal = p.statsPathRoot;

class StatsViewModel extends ChangeNotifier {
  final Map<int, Map<String, RoundStats>> _roundStatsByTipperDbKey = {};
  final Map<int, Map<Tipper, RoundStats>> _allTipperRoundStats = {};
  Map<int, Map<Tipper, RoundStats>> get allTipperRoundStats =>
      _allTipperRoundStats;

  final LiveScoresController _liveScores;
  final GameStatsStore _gameStatsStore;

  /// Whether any current scores are based on crowd-sourced live scores
  /// rather than official fixture scores.
  bool get hasLiveScoresInUse => _liveScores.hasLiveScoresInUse;

  /// Games currently scored from crowd-sourced live data.
  List<Game> get gamesWithLiveScores => _liveScores.gamesWithLiveScores;

  final DatabaseReference _db;
  final Lock _gameStatsListenerLock = Lock();
  StreamSubscription<DatabaseEvent>? _liveScoresStream;
  StreamSubscription<DatabaseEvent>? _allRoundPointsStream;
  StreamSubscription<DatabaseEvent>? _gameStatsStream;
  bool _hasGamesListener = false;
  String? _gameStatsListenerSubKey;
  bool _disposed = false;

  final DAUComp selectedDAUComp;

  String get _roundStatsReadRoot => p.roundStatsBackendRoot;
  String get _liveScoresReadRoot => p.liveScoresBackendRoot;
  String get _gameStatsReadRoot => p.gameStatsBackendRoot;

  /// The selected comp's database key, under which all its stats live.
  String get _compDbKey =>
      selectedDAUComp.dbkey ??
      (throw StateError('StatsViewModel needs a comp with a database key'));

  final Completer<void> _initialRoundPointsLoadCompleted = Completer();

  List<LeaderboardEntry> _compLeaderboard = [];
  List<LeaderboardEntry> get compLeaderboard => _compLeaderboard;

  Map<int, List<RoundWinnerEntry>> _roundWinners = {};
  Map<int, List<RoundWinnerEntry>> get roundWinners => _roundWinners;
  int _roundWinnersSortColumnIndex = 0;
  bool _roundWinnersSortAscending = false;

  GamesViewModel? get gamesViewModel => _liveScores.gamesViewModel;
  set gamesViewModel(GamesViewModel? value) =>
      _liveScores.gamesViewModel = value;

  bool? _isSelectedTipperPaidUpMember;
  final Stream<bool> Function() _signedIn;
  Completer<void>? _updateLock;

  factory StatsViewModel(
    DAUComp selectedDAUComp,
    GamesViewModel? gamesViewModel, {
    DatabaseReference? database,
    bool autoInitialize = true,
    Stream<bool> Function()? signedIn,
    GameStatsReadRetry gameStatsRetry = const GameStatsReadRetry(),
  }) {
    final db = database ?? configuredDatabaseRef();
    return StatsViewModel._internal(
      selectedDAUComp,
      gamesViewModel,
      database: db,
      autoInitialize: autoInitialize,
      signedIn: signedIn ?? firebaseSignedInStream,
      gameStatsRetry: gameStatsRetry,
    );
  }

  StatsViewModel._internal(
    this.selectedDAUComp,
    GamesViewModel? gamesViewModel, {
    required DatabaseReference database,
    required bool autoInitialize,
    required Stream<bool> Function() signedIn,
    required GameStatsReadRetry gameStatsRetry,
  }) : _db = database,
       _signedIn = signedIn,
       _liveScores = LiveScoresController(
         database: database,
         compDbKey: () =>
             selectedDAUComp.dbkey ??
             (throw StateError(
               'StatsViewModel needs a comp with a database key',
             )),
         gamesViewModel: gamesViewModel,
       ),
       _gameStatsStore = GameStatsStore(
         database: database,
         compDbKey: () =>
             selectedDAUComp.dbkey ??
             (throw StateError(
               'StatsViewModel needs a comp with a database key',
             )),
         retry: gameStatsRetry,
       ) {
    _liveScores.onNotify = _notifyIfNotDisposed;
    _gameStatsStore.onNotify = _notifyIfNotDisposed;
    _gameStatsStore.resolveSubKey = _resolveCohortSubKey;
    log('StatsViewModel(ALL TIPPERS) for comp: ${selectedDAUComp.dbkey}');
    log(
      'StatsViewModel scoring reads: backend=true '
      'round=$_roundStatsReadRoot game=$_gameStatsReadRoot '
      'live=$_liveScoresReadRoot',
    );
    if (autoInitialize) {
      _initialize();
    }
  }

  void _notifyIfNotDisposed() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _initialize() async {
    // Make sure the tippers viewmodel is initialized before attaching listeners.
    await di<TippersViewModel>().initialLoadComplete;
    if (_disposed) {
      return;
    }

    di<TippersViewModel>().addListener(_handleTippersUpdated);
    gamesViewModel?.addListener(_handleGamesUpdated);
    _hasGamesListener = gamesViewModel != null;

    unawaited(_listenToScores());
  }

  Future<void> _listenToScores() async {
    _allRoundPointsStream =
        authAwareStream<DatabaseEvent>(
          signedIn: _signedIn,
          open: () => _db
              .child(
                '$statsPathRootLocal/${selectedDAUComp.dbkey}/$_roundStatsReadRoot',
              )
              .onValue,
        ).listen(
          _handleEventRoundPoints,
          onError: (error) {
            log('StatsViewModel() Error listening to round points: $error');
          },
        );

    _liveScoresStream =
        authAwareStream<DatabaseEvent>(
          signedIn: _signedIn,
          open: () => _db
              .child(
                '$statsPathRootLocal/${selectedDAUComp.dbkey}/$_liveScoresReadRoot',
              )
              .onValue,
        ).listen(
          _liveScores.handleLiveScoresEvent,
          onError: (error) {
            log('StatsViewModel() Error listening to live scores: $error');
          },
        );

    await _listenToGameStats();
  }

  Future<bool> _resolveViewerPaidStatus() async {
    await di<TippersViewModel>().isUserLinked;
    final isPaid = di<TippersViewModel>().selectedTipper.paidForComp(
      selectedDAUComp,
    );
    if (!_disposed) {
      _isSelectedTipperPaidUpMember = isPaid;
    }
    return isPaid;
  }

  Future<String> _resolveCohortSubKey() async {
    final isPaid = await _resolveViewerPaidStatus();
    return isPaid ? 'paid' : 'free';
  }

  Future<void> _listenToGameStats() {
    return _gameStatsListenerLock.synchronized(() async {
      final isPaid = await _resolveViewerPaidStatus();
      if (_disposed) {
        return;
      }

      final subKey = isPaid ? 'paid' : 'free';
      if (_gameStatsStream != null && _gameStatsListenerSubKey == subKey) {
        return;
      }

      final cohortChanged =
          _gameStatsListenerSubKey != null &&
          _gameStatsListenerSubKey != subKey;
      final previousGameStatsStream = _gameStatsStream;
      if (previousGameStatsStream != null) {
        await previousGameStatsStream.cancel();
        _gameStatsStream = null;
      }
      if (_disposed) {
        return;
      }

      if (cohortChanged) {
        _gameStatsStore.clear();
        notifyListeners();
      }

      _gameStatsListenerSubKey = subKey;
      _gameStatsStream =
          authAwareStream<DatabaseEvent>(
            signedIn: _signedIn,
            open: () => _db
                .child(statsPathRootLocal)
                .child(_compDbKey)
                .child(_gameStatsReadRoot)
                .child(subKey)
                .onValue,
          ).listen(
            (event) {
              if (_disposed) {
                return;
              }
              unawaited(_gameStatsStore.handleEvent(event));
            },
            onError: (Object error, StackTrace stackTrace) {
              log(
                'StatsViewModel() Error listening to game stats: $error',
                error: error,
                stackTrace: stackTrace,
              );
            },
          );
    });
  }

  Future<void> _handleEventRoundPoints(DatabaseEvent event) async {
    try {
      if (event.snapshot.exists) {
        // Retain rows by database key so they survive tipper snapshot ordering.
        _roundStatsByTipperDbKey.addAll(
          parseRoundStatsByTipperDbKey(event.snapshot.value),
        );
        _relinkRoundStatsToCurrentTippers();

        log(
          'StatsViewModel._handleEventRoundPoints() Loaded round points for ${_allTipperRoundStats.length} rounds',
        );
      } else {
        log(
          'StatsViewModel._handleEventRoundPoints() Snapshot ${event.snapshot.ref.path} does not exist in _handleEventRoundPoints',
        );
      }

      if (!_initialRoundPointsLoadCompleted.isCompleted) {
        _initialRoundPointsLoadCompleted.complete();
      }

      await _updateLeaderAndRoundAndRank();
    } catch (e, stackTrace) {
      log('Error listening to /$statsPathRootLocal/$_roundStatsReadRoot: $e');
      _roundStatsByTipperDbKey.clear();
      _allTipperRoundStats.clear(); // Rollback partial updates
      if (!_initialRoundPointsLoadCompleted.isCompleted) {
        _initialRoundPointsLoadCompleted.completeError(e, stackTrace);
      }
      rethrow;
    }
  }

  @visibleForTesting
  Future<void> handleRoundPointsEventForTest(DatabaseEvent event) {
    return _handleEventRoundPoints(event);
  }

  void _handleTippersUpdated() {
    _relinkRoundStatsToCurrentTippers();
    unawaited(_listenToGameStats());
    unawaited(_updateLeaderAndRoundAndRank());
  }

  void _handleGamesUpdated() {
    if (!_liveScores.hasPendingOrActiveLiveScores) {
      return;
    }
    unawaited(_liveScores.reconcileWithCurrentGames());
  }

  void _relinkRoundStatsToCurrentTippers() {
    final relinkedStats = relinkRoundStatsToCurrentTippers(
      roundStatsByTipperDbKey: _roundStatsByTipperDbKey,
      tippers: di<TippersViewModel>().tippers,
    );
    _allTipperRoundStats
      ..clear()
      ..addAll(relinkedStats);
  }

  Future<void> _updateLeaderAndRoundAndRank() async {
    if (_updateLock != null) {
      log(
        'StatsViewModel()._updateLeaderAndRoundAndRank() Update already in progress, skipping',
      );
      return;
    }

    _updateLock = Completer<void>();

    try {
      await _resolveViewerPaidStatus();

      log(
        'StatsViewModel()._updateLeaderAndRoundAndRank() Updating leaderboard and round winners',
      );
      log(
        'StatsViewModel()._updateLeaderAndRoundAndRank() Tipper ${di<TippersViewModel>().selectedTipper.name} paid status is $_isSelectedTipperPaidUpMember',
      );

      final maxRoundNumber = selectedDAUComp.daurounds.length;
      _compLeaderboard = standings.calculateCompLeaderboard(
        allTipperRoundStats: _allTipperRoundStats,
        maxRoundNumber: maxRoundNumber,
        isInViewersCohort: _isInViewersCohort,
      );
      _roundWinners = standings.sortRoundWinners(
        standings.calculateRoundWinners(
          allTipperRoundStats: _allTipperRoundStats,
          maxRoundNumber: maxRoundNumber,
          isInViewersCohort: _isInViewersCohort,
        ),
        sortColumnIndex: _roundWinnersSortColumnIndex,
        ascending: _roundWinnersSortAscending,
      );
      standings.applyRoundWinsToLeaderboard(_compLeaderboard, _roundWinners);
      standings.rankTippersPerRound(
        allTipperRoundStats: _allTipperRoundStats,
        maxRoundNumber: maxRoundNumber,
        isInViewersCohort: _isInViewersCohort,
      );
      notifyListeners();
    } catch (e) {
      log('Error: $e');
      rethrow;
    } finally {
      _updateLock?.complete();
      _updateLock = null;
    }
  }

  @visibleForTesting
  Future<void> handleGameStatsEventForTest(DatabaseEvent event) {
    return _gameStatsStore.handleEvent(event);
  }

  @visibleForTesting
  Future<void> handleLiveScoresEventForTest(DatabaseEvent event) {
    return _liveScores.handleLiveScoresEvent(event);
  }

  @visibleForTesting
  Future<void> reconcileLiveScoresWithCurrentGamesForTest() {
    return _liveScores.reconcileWithCurrentGames();
  }

  /// Whether [tipper] is in the viewer's cohort: paid members are ranked
  /// against paid members, and everyone else against everyone else.
  bool _isInViewersCohort(Tipper tipper) =>
      _isSelectedTipperPaidUpMember == tipper.paidForComp(selectedDAUComp);

  Map<Tipper, RoundStats> getRoundLeaderBoard(int roundNumber) {
    return standings.getRoundLeaderBoard(
      allTipperRoundStats: _allTipperRoundStats,
      roundNumber: roundNumber,
      isInViewersCohort: _isInViewersCohort,
    );
  }

  Map<String, GameStatsEntry> get gamesStatsEntry => _gameStatsStore.entries;

  GameStatsEntry? gameStatsEntryFor(Game game) =>
      _gameStatsStore.entryFor(game);

  GameStatsLoadState gameStatsLoadStateFor(Game game) =>
      _gameStatsStore.loadStateFor(game);

  void getGamesStatsEntry(Game game, bool forceUpdate) =>
      _gameStatsStore.requestEntry(game, forceUpdate);

  void _setRoundWinnersSort(int columnIndex, bool ascending) {
    _roundWinnersSortColumnIndex = columnIndex;
    _roundWinnersSortAscending = ascending;
    _roundWinners = standings.sortRoundWinners(
      _roundWinners,
      sortColumnIndex: _roundWinnersSortColumnIndex,
      ascending: _roundWinnersSortAscending,
    );
  }

  void sortRoundWinnersByRoundNumber(bool ascending) =>
      _setRoundWinnersSort(0, ascending);

  void sortRoundWinnersByWinner(bool ascending) =>
      _setRoundWinnersSort(1, ascending);

  void sortRoundWinnersByTotal(bool ascending) =>
      _setRoundWinnersSort(2, ascending);

  void sortRoundWinnersByNRL(bool ascending) =>
      _setRoundWinnersSort(3, ascending);

  void sortRoundWinnersByAFL(bool ascending) =>
      _setRoundWinnersSort(4, ascending);

  void sortRoundWinnersByMargins(bool ascending) =>
      _setRoundWinnersSort(5, ascending);

  void sortRoundWinnersByUPS(bool ascending) =>
      _setRoundWinnersSort(6, ascending);

  List<RoundStats> getTipperRoundPointsForComp(Tipper tipper) {
    if (!_initialRoundPointsLoadCompleted.isCompleted) {
      return [];
    }
    return standings.getTipperRoundPointsForComp(
      allTipperRoundStats: _allTipperRoundStats,
      tipper: tipper,
      maxRoundNumber: selectedDAUComp.daurounds.length,
    );
  }

  Future<void> submitLiveScores({
    required Tip tip,
    required String homeScore,
    required String awayScore,
    required String originalHomeScore,
    required String originalAwayScore,
  }) {
    return _liveScores.submitLiveScores(
      tip: tip,
      homeScore: homeScore,
      awayScore: awayScore,
      originalHomeScore: originalHomeScore,
      originalAwayScore: originalAwayScore,
    );
  }

  RoundStats getScoringRoundStats(DAURound dauRound, Tipper selectedTipper) {
    return standings.getScoringRoundStats(
      allTipperRoundStats: _allTipperRoundStats,
      dauRound: dauRound,
      selectedTipper: selectedTipper,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    if (di.isRegistered<TippersViewModel>()) {
      di<TippersViewModel>().removeListener(_handleTippersUpdated);
    }
    if (_hasGamesListener) {
      gamesViewModel?.removeListener(_handleGamesUpdated);
      _hasGamesListener = false;
    }
    unawaited(_allRoundPointsStream?.cancel());
    _allRoundPointsStream = null;
    unawaited(_liveScoresStream?.cancel());
    _liveScoresStream = null;
    unawaited(_gameStatsStream?.cancel());
    _gameStatsStream = null;
    _roundStatsByTipperDbKey.clear();
    _allTipperRoundStats.clear();
    _liveScores.dispose();
    _gameStatsStore.dispose();
    super.dispose();
  }
}
