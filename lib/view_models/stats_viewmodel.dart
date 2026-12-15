import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/scoring_gamestats.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/services/auth_aware_stream.dart';
import 'package:daufootytipping/services/configured_realtime_database.dart';
import 'package:daufootytipping/services/game_stats_read_retry.dart';
import 'package:daufootytipping/services/game_stats_store.dart';
import 'package:daufootytipping/services/live_scores_controller.dart';
import 'package:daufootytipping/services/round_stats_snapshot_parser.dart';
import 'package:daufootytipping/services/stats_standings_calculator.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

class StatsViewModel extends ChangeNotifier {
  final Map<int, Map<String, RoundStats>> _roundStatsByTipperDbKey = {};
  Standings _standings = .empty;

  /// Current immutable standings snapshot for the viewer's cohort.
  Standings get standings => _standings;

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

  final TippersViewModel _tippersViewModel;
  bool _hasTippersListener = false;
  final Stream<bool> Function() _signedIn;
  final GameStatsReadRetry _gameStatsRetry;

  /// Creates a [StatsViewModel] for [selectedDAUComp] using [tippersViewModel]
  /// and optional [gamesViewModel].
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

    _listenToScores();
  }

  void _listenToScores() {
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

    _gameStatsStore.setCohort(_viewerCohort);
  }

  StatsCohort get _viewerCohort =>
      _tippersViewModel.selectedTipper.paidForComp(selectedDAUComp)
      ? StatsCohort.paid
      : StatsCohort.free;

  void _handleEventRoundPoints(DatabaseEvent event) {
    if (_disposed) {
      return;
    }
    try {
      if (event.snapshot.exists) {
        final parsedRounds = parseRoundStatsByTipperDbKey(event.snapshot.value);
        // Replace on full-node snapshots so deleted backend rounds disappear.
        _roundStatsByTipperDbKey
          ..clear()
          ..addAll(parsedRounds);
        log(
          'StatsViewModel._handleEventRoundPoints() Loaded round points for ${_roundStatsByTipperDbKey.length} rounds',
        );
      } else {
        _roundStatsByTipperDbKey.clear();
        log(
          'StatsViewModel._handleEventRoundPoints() Snapshot ${event.snapshot.ref.path} does not exist in _handleEventRoundPoints',
        );
      }

      _recalculateStandings();
    } catch (e, stackTrace) {
      log(
        'Error listening to /${p.statsPathRoot}/${p.roundStatsBackendRoot}: $e',
        error: e,
        stackTrace: stackTrace,
      );
      _roundStatsByTipperDbKey.clear();
      _standings = .empty;
      notifyListeners();
    }
  }

  void _handleTippersUpdated() {
    if (_disposed) {
      return;
    }
    _updateStandingsSnapshot();
    final cohort = _viewerCohort;
    final cohortWillChange = _gameStatsStore.cohort != cohort;
    _gameStatsStore.setCohort(cohort);
    if (!cohortWillChange) {
      notifyListeners();
    }
  }

  /// Recomputes the standings after the comp's rounds were added or removed,
  /// since they only count rounds the comp has.
  void roundsChanged() {
    if (!_hasTippersListener) {
      return;
    }
    _recalculateStandings();
  }

  void _recalculateStandings() {
    if (_disposed) {
      return;
    }
    _updateStandingsSnapshot();
    notifyListeners();
  }

  void _updateStandingsSnapshot() {
    final relinkedStats = relinkRoundStatsToCurrentTippers(
      roundStatsByTipperDbKey: _roundStatsByTipperDbKey,
      tippers: _tippersViewModel.tippers,
    );
    final viewerIsPaid = _tippersViewModel.selectedTipper.paidForComp(
      selectedDAUComp,
    );
    log(
      'StatsViewModel._recalculateStandings() Tipper ${_tippersViewModel.selectedTipper.name} paid status is $viewerIsPaid',
    );
    _standings = computeStandings(
      roundStats: relinkedStats,
      maxRound: selectedDAUComp.daurounds.length,
      isInViewersCohort: (tipper) =>
          tipper.paidForComp(selectedDAUComp) == viewerIsPaid,
    );
  }

  GameStatsEntry? gameStatsEntryFor(Game game) =>
      _gameStatsStore.entryFor(game);

  GameStatsLoadState gameStatsLoadStateFor(Game game) =>
      _gameStatsStore.loadStateFor(game);

  void getGamesStatsEntry(Game game, bool forceUpdate) =>
      _gameStatsStore.requestEntry(game, forceUpdate);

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
    _standings = .empty;
    _liveScores.dispose();
    _gameStatsStore.dispose();
    super.dispose();
  }
}
