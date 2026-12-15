import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:daufootytipping/constants/paths.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/league_ladder.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/daucomp_round_linker.dart';
import 'package:daufootytipping/services/daucomp_round_queries.dart'
    as round_queries;
import 'package:daufootytipping/services/daucomps_snapshot_applier.dart';
import 'package:daufootytipping/services/kickoff_refresh_scheduler.dart';
import 'package:daufootytipping/services/tipping_deadline.dart';
import 'package:daufootytipping/services/league_ladder_cache.dart';
import 'package:daufootytipping/services/startup_profiling.dart';
import 'package:daufootytipping/view_models/comp_child_view_models.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

class DAUCompsViewModel extends ChangeNotifier {
  List<DAUComp> _daucomps = [];
  List<DAUComp> get daucomps => UnmodifiableListView(_daucomps);
  StreamSubscription<DatabaseEvent>? _daucompsStream;

  /// The comp to show first and whenever none is shown: the active comp, or
  /// the first comp when null. [changeActiveComp] changes it.
  String? _activeCompKey;

  DAUComp? _activeDAUComp;
  DAUComp? get activeDAUComp => _activeDAUComp; // this is the comp flagged by admins in the daucomp list as the active comp

  DAUComp? _selectedDAUComp;
  DAUComp? get selectedDAUComp =>
      _selectedDAUComp; // this is the comp that folks are currently viewing

  final Completer<void> _initialDAUCompLoadCompleter = Completer();
  Future<void> get initialDAUCompLoadComplete =>
      _initialDAUCompLoadCompleter.future;

  final Completer<void> _otherViewModels = Completer();
  Future<void> get otherViewModelsLoadComplete => _otherViewModels.future;

  GamesViewModel? gamesViewModel;
  StatsViewModel? statsViewModel;
  TipsViewModel? selectedTipperTipsViewModel;

  final LeagueLadderCache _leagueLadderCache = LeagueLadderCache();
  ValueListenable<int> get leagueLadderRevision => _leagueLadderCache.revision;
  final round_queries.RoundGamesCache _roundGamesCache =
      round_queries.RoundGamesCache();
  final DauCompsSnapshotApplier _snapshotApplier =
      const DauCompsSnapshotApplier();
  final DauCompRoundLinker _roundLinker = const DauCompRoundLinker();
  final KickoffRefreshScheduler _kickoffRefreshScheduler;
  final CompChildViewModels _children;
  final DauCompsRepository _repo;
  final Listenable? _configChanges;

  /// Shows the comp [_activeCompKey], or the first comp when it is null.
  /// [configChanges] (the app's config) reschedules the refresh at each
  /// tipping deadline when the grace period changes. With [skipInit], loads
  /// nothing until a test drives it. Tests may pass their own [children] and
  /// [kickoffRefreshScheduler].
  DAUCompsViewModel(
    this._activeCompKey, {
    bool skipInit = false,
    DauCompsRepository? repo,
    CompChildViewModels children = const CompChildViewModels(),
    KickoffRefreshScheduler? kickoffRefreshScheduler,
    Listenable? configChanges,
  }) : _repo = repo ?? FirebaseDauCompsRepository(),
       _configChanges = configChanges,
       _children = children,
       _kickoffRefreshScheduler =
           kickoffRefreshScheduler ?? KickoffRefreshScheduler() {
    log('DAUCompsViewModel() created with comp: $_activeCompKey');
    _configChanges?.addListener(_otherViewModelUpdated);
    _initDone.complete(skipInit ? null : _init());
  }

  /// Completes when the comp this view model started with is shown.
  final Completer<void> _initDone = Completer();

  @visibleForTesting
  void setSelectedCompForTest(DAUComp comp) {
    _selectedDAUComp = comp;
    _roundGamesCache.clear();
    clearLeagueLadderCache();
  }

  @visibleForTesting
  void completeInitialDAUCompLoadForTest() {
    if (!_initialDAUCompLoadCompleter.isCompleted) {
      _initialDAUCompLoadCompleter.complete();
    }
  }

  Future<void> _init() async {
    _listenToDAUComps();
    await initialDAUCompLoadComplete;
    await _showActiveComp();
  }

  /// Makes the comp [_activeCompKey] names the active comp and shows it, unless
  /// it is already active and a comp is shown. Each comps snapshot after the
  /// first calls this, so a comp missing from the comps is shown once it
  /// arrives, and a comp the user chose to view is left alone.
  Future<void> _showActiveComp() async {
    final String? compKey = _activeCompKey;
    final bool activeIsCurrent = compKey == null
        ? _activeDAUComp != null
        : _activeDAUComp?.dbkey == compKey;
    if (activeIsCurrent && _selectedDAUComp != null) return;
    final DAUComp? comp = compKey == null
        ? _daucomps.firstOrNull
        : _daucomps.firstWhereOrNull((daucomp) => daucomp.dbkey == compKey);
    if (comp == null) {
      log(
        'DAUComp ${compKey ?? '(first)'} not found. Check AppCheck and the database.',
      );
      return;
    }
    await changeDisplayedDAUComp(comp, true);
  }

  Future<void> changeDisplayedDAUComp(
    DAUComp changeToDAUComp,
    bool changingActiveComp,
  ) async {
    if (_disposed) return;
    _selectedDAUComp = changeToDAUComp;
    _roundGamesCache.clear();
    clearLeagueLadderCache();

    if (changingActiveComp) {
      _activeDAUComp = _selectedDAUComp;
    }

    await _initializeUserViewModels();
  }

  /// Makes [compDbKey] the active comp and shows it, after the comp this view
  /// model started with, so screens holding this view model follow the change.
  Future<void> changeActiveComp(String compDbKey) async {
    await _initDone.future;
    log('DAUCompsViewModel.changeActiveComp: $compDbKey');
    _activeCompKey = compDbKey;
    await _showActiveComp();
  }

  Future<void> selectedTipperChanged() async {
    await _initializeUserViewModels();
  }

  Future<void> refreshFixtureDataFromServer() async {
    await gamesViewModel?.refreshFromServer();
  }

  bool isSelectedCompActiveComp() {
    return _selectedDAUComp == _activeDAUComp;
  }

  /// Counts the starts of the child view models, so only the newest attaches.
  int _childStarts = 0;

  /// Builds games, stats and tips for the selected comp, once the user is
  /// linked to a tipper. A start that a newer one overtook during a wait
  /// disposes what it built instead of attaching it.
  Future<void> _initializeUserViewModels() async {
    final int start = ++_childStarts;
    bool overtaken() => start != _childStarts;
    _disposeChildViewModels();
    await initialDAUCompLoadComplete;
    final DAUComp? comp = _selectedDAUComp;
    if (overtaken()) return;
    if (comp == null) {
      log(
        'Cannot determine current DAUComp. Check 1) AppCheck, 2) database is empty or 3) database is corrupt. No fixture update will be triggered.',
      );
      return;
    }
    final Map<String, Object?> compArgs = {'compDbKey': comp.dbkey};
    await StartupProfiling.trackAsync(
      'startup.initialize_user_view_models',
      () async {
        final GamesViewModel games = StartupProfiling.trackSync(
          'startup.create_games_view_model',
          () => _children.games(comp, this),
        );
        // Do not block startup on loading the full tippers list.
        await StartupProfiling.trackAsync(
          'startup.await_user_linked',
          () => _children.tippers().isUserLinked,
        );
        if (overtaken()) {
          games.dispose();
          return;
        }
        final TippersViewModel tippers = _children.tippers();
        final StatsViewModel stats = StartupProfiling.trackSync(
          'startup.create_stats_view_model',
          () => _children.stats(comp, games, tippers),
        );
        final TipsViewModel tips = StartupProfiling.trackSync(
          'startup.create_tips_view_model',
          () => _children.tips(comp, games, tippers),
        );
        _attachUserViewModels(games, stats, tips);
        StartupProfiling.instant(
          'startup.user_view_models_ready',
          arguments: compArgs,
        );
      },
      arguments: compArgs,
    );
  }

  void _attachUserViewModels(
    GamesViewModel games,
    StatsViewModel stats,
    TipsViewModel tips,
  ) {
    gamesViewModel = games..addListener(_gamesViewModelUpdated);
    statsViewModel = stats..addListener(_otherViewModelUpdated);
    selectedTipperTipsViewModel = tips..addListener(_otherViewModelUpdated);
    // Games that loaded before the listener was attached are linked now.
    _linkRounds();
    _scheduleNextKickoffRefresh();
    if (!_otherViewModels.isCompleted) {
      _otherViewModels.complete();
    }
    notifyListeners();
  }

  void _listenToDAUComps() {
    _daucompsStream = _repo.streamDauComps(daucompsPath).listen(_handleEvent);
  }

  void _handleEvent(DatabaseEvent event) {
    log('DAUCompsViewModel_handleEvent()');
    final bool firstLoad = !_initialDAUCompLoadCompleter.isCompleted;
    final DAUComp? previousSelected = _selectedDAUComp;
    final outcome = _snapshotApplier.apply(
      event.snapshot.value,
      _daucomps,
      _activeDAUComp,
      _selectedDAUComp,
      firstLoad: firstLoad,
    );
    if (outcome.comps.isEmpty) {
      log('No DAUComps found at database location: $daucompsPath');
    }
    _daucomps = outcome.comps;
    _activeDAUComp = outcome.activeComp;
    _selectedDAUComp = outcome.selectedComp;
    _roundGamesCache.clear();
    final DAUComp? selected = outcome.selectedComp;
    if (previousSelected != null &&
        selected != null &&
        !identical(previousSelected, selected)) {
      // A new name or fixture URL replaces the comp object, and the child view
      // models hold the one they were built with, so they are built again.
      unawaited(_initializeUserViewModels());
    } else if (previousSelected != null && selected == null) {
      _stopChildViewModels();
    } else if (outcome.compToRelink != null) {
      _linkRounds();
      _scheduleNextKickoffRefresh();
      statsViewModel?.roundsChanged();
    }
    if (!_initialDAUCompLoadCompleter.isCompleted) {
      _initialDAUCompLoadCompleter.complete();
    }
    notifyListeners();
    // The first snapshot is left to _init. A later one may bring back a comp
    // that was missing or deleted, such as after the comps are restored.
    if (!firstLoad) unawaited(_showActiveComp());
  }

  bool _gamesLinked = false;

  /// Whether the selected comp's rounds hold their games; before, all are empty.
  bool get gamesLinked => _gamesLinked;

  /// Puts the loaded games into the selected comp's rounds. Does nothing until
  /// the games view model for that comp has loaded its games.
  void _linkRounds() {
    final comp = _selectedDAUComp;
    final games = gamesViewModel;
    if (comp == null ||
        games == null ||
        games.selectedDAUComp.dbkey != comp.dbkey) {
      return;
    }
    final loadedGames = games.loadedGames;
    if (loadedGames == null) {
      return;
    }
    _roundGamesCache.clear();
    _roundLinker.link(
      allRounds: comp.daurounds,
      comp: comp,
      allGames: loadedGames,
    );
    _gamesLinked = true;
  }

  Future<DAUComp?> findComp(String compDbKey) async {
    await initialDAUCompLoadComplete;
    return _daucomps.firstWhereOrNull((daucomp) => daucomp.dbkey == compDbKey);
  }

  Future<List<DAUComp>> resolveCompsList(List compDbKeys) async {
    await initialDAUCompLoadComplete;
    final List<DAUComp> daucompList = [];
    for (var compDbKey in compDbKeys) {
      final DAUComp? daucomp = await findComp(compDbKey);
      if (daucomp == null) {
        log(
          'DAUCompsViewModel.resolveCompsList: compDbKey not found: $compDbKey',
        );
      } else if (daucomp.dbkey == compDbKey) {
        daucompList.add(daucomp);
      }
    }
    return daucompList;
  }

  Future<List<DAUComp>> getDAUcomps() async {
    await initialDAUCompLoadComplete;
    return _daucomps;
  }

  Map<League, List<Game>> groupGamesIntoLeagues(DAURound combinedRound) =>
      _roundGamesCache.groupGamesIntoLeagues(combinedRound);

  int currentRoundOutstandingTipsCount() =>
      round_queries.currentRoundOutstandingTipsCount(
        comp: _selectedDAUComp,
        tipsViewModel: selectedTipperTipsViewModel,
      );

  int appBadgeOutstandingTipsCount([DateTime? now]) =>
      round_queries.appBadgeOutstandingTipsCount(
        comp: _selectedDAUComp,
        tipsViewModel: selectedTipperTipsViewModel,
        now: now,
      );

  void _otherViewModelUpdated() {
    _roundGamesCache.clear();
    _scheduleNextKickoffRefresh();
    notifyListeners();
  }

  void _scheduleNextKickoffRefresh() {
    _kickoffRefreshScheduler.schedule(
      refreshTimes: () => round_queries.refreshTimesForRounds(
        _selectedDAUComp?.daurounds,
        tippingDeadline: tippingDeadlineByDeviceClock,
      ),
      onRefresh: () {
        _roundGamesCache.clear();
        notifyListeners();
      },
    );
  }

  void _gamesViewModelUpdated() {
    _linkRounds();
    clearLeagueLadderCache();
    _leagueLadderCache.bumpRevision();
    _otherViewModelUpdated();
  }

  @visibleForTesting
  void gamesViewModelUpdatedForTest() => _gamesViewModelUpdated();

  /// Disposes the child view models, and any still being built.
  void _stopChildViewModels() {
    _childStarts++;
    _disposeChildViewModels();
  }

  /// Disposes child ViewModels (games, stats, tips) before re-initialization
  /// to prevent leaked Firebase stream subscriptions and listeners.
  void _disposeChildViewModels() {
    _gamesLinked = false;
    gamesViewModel?.removeListener(_gamesViewModelUpdated);
    gamesViewModel?.dispose();
    gamesViewModel = null;

    statsViewModel?.removeListener(_otherViewModelUpdated);
    statsViewModel?.dispose();
    statsViewModel = null;

    selectedTipperTipsViewModel?.removeListener(_otherViewModelUpdated);
    selectedTipperTipsViewModel?.dispose();
    selectedTipperTipsViewModel = null;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _configChanges?.removeListener(_otherViewModelUpdated);
    unawaited(_daucompsStream?.cancel());
    _kickoffRefreshScheduler.dispose();
    _stopChildViewModels();
    _leagueLadderCache.dispose();
    super.dispose();
  }

  void clearLeagueLadderCache({League? league}) =>
      _leagueLadderCache.clear(league: league);

  LeagueLadderAvailability getLeagueLadderAvailability(League league) =>
      _leagueLadderCache.availability(league);

  Future<LeagueLadder?> getOrCalculateLeagueLadder(
    League league, {
    bool forceRecalculate = false,
  }) => _leagueLadderCache.getOrCalculate(
    league: league,
    selectedComp: selectedDAUComp,
    gamesViewModel: gamesViewModel,
    isStillShowing: _isStillShowing,
    forceRecalculate: forceRecalculate,
  );

  /// Whether [comp] is still the selected comp and [currentGamesViewModel]
  /// still holds its games, so work started for them still applies.
  bool _isStillShowing(DAUComp comp, GamesViewModel currentGamesViewModel) =>
      (identical(_selectedDAUComp, comp) ||
          _selectedDAUComp?.dbkey == comp.dbkey) &&
      identical(gamesViewModel, currentGamesViewModel);
}
