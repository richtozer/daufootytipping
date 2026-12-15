import 'dart:async';
import 'dart:collection';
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

class StatsViewModel extends ChangeNotifier {
  final Map<int, Map<String, RoundStats>> _roundStatsByTipperDbKey = {};
  final Map<int, Map<Tipper, RoundStats>> _allTipperRoundStats = {};
  Map<int, Map<Tipper, RoundStats>> get allTipperRoundStats =>
      UnmodifiableMapView(_allTipperRoundStats);

  late final LiveScoresController _liveScores = LiveScoresController(
    database: _db,
    compDbKey: _compDbKey,
    signedIn: _signedIn,
    gamesViewModel: _gamesViewModel,
    onChanged: _notifyIfNotDisposed,
  );
  late final GameStatsStore _gameStatsStore = GameStatsStore(
    database: _db,
    compDbKey: _compDbKey,
    initialCohort: _viewerCohort,
    signedIn: _signedIn,
    retry: _gameStatsRetry,
    onChanged: _notifyIfNotDisposed,
  );

  /// Whether any current scores are based on crowd-sourced live scores
  /// rather than official fixture scores.
  bool get hasLiveScoresInUse => _liveScores.hasLiveScoresInUse;

  /// Games currently scored from crowd-sourced live data.
  List<Game> get gamesWithLiveScores => _liveScores.gamesWithLiveScores;

  final DatabaseReference _db;
  StreamSubscription<DatabaseEvent>? _allRoundPointsStream;
  bool _disposed = false;

  final DAUComp selectedDAUComp;
  final GamesViewModel? _gamesViewModel;

  /// The selected comp's database key, under which all its stats live.
  String get _compDbKey => _requireCompDbKey(selectedDAUComp);

  static String _requireCompDbKey(DAUComp comp) =>
      comp.dbkey ??
      (throw StateError('StatsViewModel needs a comp with a database key'));

  final Completer<void> _initialRoundPointsLoadCompleted = Completer();

  List<LeaderboardEntry> _compLeaderboard = [];
  List<LeaderboardEntry> get compLeaderboard =>
      UnmodifiableListView(_compLeaderboard);

  Map<int, List<RoundWinnerEntry>> _roundWinners = {};
  Map<int, List<RoundWinnerEntry>> get roundWinners =>
      UnmodifiableMapView(_roundWinners);

  final TippersViewModel _tippersViewModel;
  bool _hasTippersListener = false;
  bool? _isSelectedTipperPaidUpMember;
  final Stream<bool> Function() _signedIn;
  final GameStatsReadRetry _gameStatsRetry;
  Completer<void>? _updateLock;

  factory StatsViewModel(
    DAUComp selectedDAUComp,
    GamesViewModel? gamesViewModel,
    TippersViewModel tippersViewModel, {
    DatabaseReference? database,
    Stream<bool> Function()? signedIn,
    GameStatsReadRetry gameStatsRetry = const GameStatsReadRetry(),
  }) {
    final db = database ?? configuredDatabaseRef();
    return StatsViewModel._internal(
      selectedDAUComp,
      gamesViewModel,
      tippersViewModel,
      database: db,
      signedIn: signedIn ?? firebaseSignedInStream,
      gameStatsRetry: gameStatsRetry,
    );
  }

  StatsViewModel._internal(
    this.selectedDAUComp,
    this._gamesViewModel,
    this._tippersViewModel, {
    required DatabaseReference database,
    required Stream<bool> Function() signedIn,
    required GameStatsReadRetry gameStatsRetry,
  }) : _db = database,
       _signedIn = signedIn,
       _gameStatsRetry = gameStatsRetry {
    log('StatsViewModel(ALL TIPPERS) for comp: ${selectedDAUComp.dbkey}');
    log(
      'StatsViewModel scoring reads: backend=true '
      'round=${p.roundStatsBackendRoot} game=${p.gameStatsBackendRoot} '
      'live=${p.liveScoresBackendRoot}',
    );
    _initialize();
  }

  void _notifyIfNotDisposed() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _initialize() async {
    // Make sure the tippers viewmodel is initialized before attaching listeners.
    await _tippersViewModel.initialLoadComplete;
    if (_disposed) {
      return;
    }

    _tippersViewModel.addListener(_handleTippersUpdated);
    _hasTippersListener = true;

    unawaited(_listenToScores());
  }

  Future<void> _listenToScores() async {
    _allRoundPointsStream =
        authAwareStream<DatabaseEvent>(
          signedIn: _signedIn,
          open: () => _db
              .child(p.statsPathRoot)
              .child(_compDbKey)
              .child(p.roundStatsBackendRoot)
              .onValue,
        ).listen(
          _handleEventRoundPoints,
          onError: (error) {
            log('StatsViewModel() Error listening to round points: $error');
          },
        );

    _liveScores.start();

    await _gameStatsStore.setCohort(_viewerCohort);
  }

  StatsCohort get _viewerCohort =>
      _tippersViewModel.selectedTipper.paidForComp(selectedDAUComp)
      ? StatsCohort.paid
      : StatsCohort.free;

  Future<bool> _resolveViewerPaidStatus() async {
    final isPaid = _tippersViewModel.selectedTipper.paidForComp(
      selectedDAUComp,
    );
    if (!_disposed) {
      _isSelectedTipperPaidUpMember = isPaid;
    }
    return isPaid;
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
      log(
        'Error listening to /${p.statsPathRoot}/${p.roundStatsBackendRoot}: $e',
      );
      _roundStatsByTipperDbKey.clear();
      _allTipperRoundStats.clear(); // Rollback partial updates
      if (!_initialRoundPointsLoadCompleted.isCompleted) {
        _initialRoundPointsLoadCompleted.completeError(e, stackTrace);
      }
      rethrow;
    }
  }

  void _handleTippersUpdated() {
    _relinkRoundStatsToCurrentTippers();
    unawaited(_gameStatsStore.setCohort(_viewerCohort));
    unawaited(_updateLeaderAndRoundAndRank());
  }

  void _relinkRoundStatsToCurrentTippers() {
    final relinkedStats = relinkRoundStatsToCurrentTippers(
      roundStatsByTipperDbKey: _roundStatsByTipperDbKey,
      tippers: _tippersViewModel.tippers,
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
        'StatsViewModel()._updateLeaderAndRoundAndRank() Tipper ${_tippersViewModel.selectedTipper.name} paid status is $_isSelectedTipperPaidUpMember',
      );

      final maxRoundNumber = selectedDAUComp.daurounds.length;
      _compLeaderboard = standings.calculateCompLeaderboard(
        allTipperRoundStats: _allTipperRoundStats,
        maxRoundNumber: maxRoundNumber,
        isInViewersCohort: _isInViewersCohort,
      );
      _roundWinners = standings.calculateRoundWinners(
        allTipperRoundStats: _allTipperRoundStats,
        maxRoundNumber: maxRoundNumber,
        isInViewersCohort: _isInViewersCohort,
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
    if (_hasTippersListener) {
      _tippersViewModel.removeListener(_handleTippersUpdated);
      _hasTippersListener = false;
    }
    unawaited(_allRoundPointsStream?.cancel());
    _allRoundPointsStream = null;
    _roundStatsByTipperDbKey.clear();
    _allTipperRoundStats.clear();
    _liveScores.dispose();
    _gameStatsStore.dispose();
    super.dispose();
  }
}
