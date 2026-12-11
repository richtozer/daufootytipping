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
import 'package:daufootytipping/services/admin_comp_functions.dart';
import 'package:daufootytipping/services/admin_function_endpoints.dart';
import 'package:daufootytipping/services/comp_edit_check.dart';
import 'package:daufootytipping/services/daucomp_round_linker.dart';
import 'package:daufootytipping/services/daucomp_round_queries.dart'
    as round_queries;
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/services/daucomp_user_vm_initializer.dart';
import 'package:daufootytipping/services/daucomps_snapshot_handler.dart';
import 'package:daufootytipping/services/kickoff_refresh_scheduler.dart';
import 'package:daufootytipping/services/league_ladder_cache.dart';
import 'package:daufootytipping/services/rounds_linking_service.dart';
import 'package:daufootytipping/services/selection_init_coordinator.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
import 'package:daufootytipping/view_models/daucomps_collaborators.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:watch_it/watch_it.dart';

export 'package:daufootytipping/services/league_ladder_cache.dart'
    show LeagueLadderAvailability;

class DAUCompsViewModel extends ChangeNotifier {
  List<DAUComp> _daucomps = [];
  List<DAUComp> get daucomps => _daucomps;
  StreamSubscription<DatabaseEvent>? _daucompsStream;

  final String? _initDAUCompDbKey; // this is the comp to init with. typically the active comp, but can be any comp when in admin mode

  DAUComp? _activeDAUComp;
  DAUComp? get activeDAUComp => _activeDAUComp; // this is the comp flagged by admins in the daucomp list as the active comp

  DAUComp? _selectedDAUComp;
  DAUComp? get selectedDAUComp =>
      _selectedDAUComp; // this is the comp that folks are currently viewing

  final Completer<void> _initialDAUCompLoadCompleter = Completer<void>();
  Future<void> get initialDAUCompLoadComplete =>
      _initialDAUCompLoadCompleter.future;

  final Completer<void> _otherViewModels = Completer<void>();
  Future<void> get otherViewModelsLoadComplete => _otherViewModels.future;

  bool _isDownloading = false;
  bool get isDownloading => _isDownloading;
  bool _lastFixtureDownloadRanViaCloudFunction = false;
  bool get lastFixtureDownloadRanViaCloudFunction =>
      _lastFixtureDownloadRanViaCloudFunction;

  GamesViewModel? gamesViewModel;
  StatsViewModel? statsViewModel;
  TipsViewModel? selectedTipperTipsViewModel;

  Map<String, dynamic> get updates => _attributeStore.updates;
  final bool _adminMode;
  bool get adminMode => _adminMode;

  List<Game> unassignedGames = []; // List to store unassigned games
  List<SplitRoundGame> splitRoundGames = [];
  final LeagueLadderCache _leagueLadderCache = LeagueLadderCache();
  ValueListenable<int> get leagueLadderRevision => _leagueLadderCache.revision;
  final round_queries.RoundGamesCache _roundGamesCache =
      round_queries.RoundGamesCache();
  final DauCompsSnapshotHandler _snapshotHandler =
      const DauCompsSnapshotHandler();
  final DauCompRoundLinker _roundLinker = const DauCompRoundLinker();
  final DauCompsCollaborators _collaborators;
  late final DauCompAttributeStore _attributeStore = DauCompAttributeStore(
    _repo,
  );
  late final AdminCompFunctions _adminFunctions = AdminCompFunctions(
    _endpoints,
  );
  late final UrlHealthChecker _urlHealthChecker =
      _collaborators.urlHealthChecker ??
      UrlHealthChecker(
        remoteChecker: _adminFunctions.checkFixtureUrlActive,
        // On web, a direct fallback would just recreate the browser CORS
        // failure this backend proxy exists to avoid, and misreport a
        // proxy/config outage as "URL not active". Non-web platforms can
        // still fall back to a direct request.
        allowDirectFallback: !kIsWeb,
      );
  late final DauCompSaver _compSaver = DauCompSaver(
    DauCompSaveContext(
      urlHealthChecker: _urlHealthChecker,
      storage: DauCompSaveStorage(
        createNewComp: newDAUComp,
        saveBatch: saveBatchOfCompAttributes,
        updateCompAttribute: updateCompAttribute,
        updateRoundAttribute: updateRoundAttribute,
      ),
      downloadFixtures: getNetworkFixtureData,
      gamesViewModel: () => gamesViewModel,
      unassignedGames: () => unassignedGames,
    ),
  );
  final KickoffRefreshScheduler _kickoffRefreshScheduler;
  final SelectionInitCoordinator _selectionInit;
  late final DauCompUserVmInitializer _userVmInitializer =
      DauCompUserVmInitializer(_selectionInit);
  final AdminFunctionEndpoints _endpoints;

  /// Where the admin functions this view model calls live.
  @visibleForTesting
  AdminFunctionEndpoints get endpoints => _endpoints;

  final DauCompsRepository _repo;
  final TippersViewModel Function() _tippers;

  /// Shows the comp [_initDAUCompDbKey], or the first comp when it is null.
  /// With [skipInit], loads nothing until a test drives it.
  DAUCompsViewModel(
    this._initDAUCompDbKey,
    this._adminMode, {
    bool skipInit = false,
    DauCompsRepository? repo,
    AdminFunctionEndpoints? endpoints,
    DauCompsCollaborators collaborators = const DauCompsCollaborators(),
  }) : _repo = repo ?? FirebaseDauCompsRepository(),
       _tippers = (() => di<TippersViewModel>()),
       _collaborators = collaborators,
       _selectionInit =
           collaborators.selectionInit ?? const SelectionInitCoordinator(),
       _kickoffRefreshScheduler =
           collaborators.kickoffRefreshScheduler ?? KickoffRefreshScheduler(),
       _endpoints = endpoints ?? AdminFunctionEndpoints() {
    log(
      'DAUCompsViewModel() created with comp: $_initDAUCompDbKey, adminMode: $_adminMode',
    );
    _initDone.complete(skipInit ? null : _init());
  }

  /// Completes when the comp this view model started with is shown.
  final Completer<void> _initDone = Completer<void>();

  @visibleForTesting
  void setSelectedCompForTest(DAUComp comp) {
    _selectedDAUComp = comp;
    _roundGamesCache.clear();
    clearLeagueLadderCache();
  }

  @visibleForTesting
  void completeOtherViewModelsForTest() {
    if (!_otherViewModels.isCompleted) {
      _otherViewModels.complete();
    }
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
    final String? compKey = _initDAUCompDbKey;
    if (compKey == null && adminMode) {
      return;
    }
    // With no comp key, show the first comp in the list.
    final DAUComp? comp = compKey == null
        ? _daucomps.firstOrNull
        : await findComp(compKey);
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
    _selectedDAUComp = changeToDAUComp;
    _roundGamesCache.clear();
    clearLeagueLadderCache();

    if (changingActiveComp) {
      _activeDAUComp = _selectedDAUComp;
    }

    await _initializeAndResetViewModels(_adminMode);
    _scheduleNextKickoffRefresh();
    notifyListeners();
  }

  /// Makes [compDbKey] the active comp and shows it, after the comp this view
  /// model started with, so screens holding this view model follow the change.
  Future<void> changeActiveComp(String compDbKey) async {
    await _initDone.future;
    final DAUComp? comp = await findComp(compDbKey);
    log(
      'DAUCompsViewModel.changeActiveComp: $compDbKey found: ${comp != null}',
    );
    if (comp != null) await changeDisplayedDAUComp(comp, true);
  }

  Future<void> selectedTipperChanged() async {
    await _initializeAndResetViewModels(false);
    _scheduleNextKickoffRefresh();
    notifyListeners();
  }

  Future<void> refreshFixtureDataFromServer() async {
    await gamesViewModel?.refreshFromServer();
  }

  bool isSelectedCompActiveComp() {
    return _selectedDAUComp == _activeDAUComp;
  }

  Future<void> _initializeAndResetViewModels(bool adminDAUCompMode) async {
    if (_selectedDAUComp == null) {
      log(
        'Cannot determine current DAUComp. Check 1) AppCheck, 2) database is empty or 3) database is corrupt. No fixture update will be triggered.',
      );
      return;
    }

    if (!adminDAUCompMode) {
      await _initializeUserViewModels();
    } else {
      await _initializeAdminViewModels();
    }
    if (!_otherViewModels.isCompleted) {
      _otherViewModels.complete();
    }
  }

  Future<void> _initializeUserViewModels() async {
    _disposeChildViewModels();
    await _userVmInitializer.initialize(
      selectedComp: _requireSelectedComp(),
      initialLoadComplete: initialDAUCompLoadComplete,
      builders: DauCompUserVmBuilders(
        createGamesViewModel: (comp) => GamesViewModel(comp, this),
        tippers: _tippers,
        createStatsViewModel: (comp, gamesVm) => StatsViewModel(comp, gamesVm),
        createTipsViewModel: (comp, gamesVm, tippersVm) =>
            TipsViewModel.forTipper(comp, gamesVm, tippersVm.selectedTipper),
      ),
      onInitialized: _attachUserViewModels,
    );
  }

  Future<void> _attachUserViewModels(SelectionInitResult res) async {
    if (di.isRegistered<StatsViewModel>()) {
      // Not awaited: it unregisters at once, and re-registering must follow.
      // ignore: unawaited_futures
      di.unregister<StatsViewModel>();
    }
    di.registerSingleton<StatsViewModel>(res.statsViewModel);
    gamesViewModel = res.gamesViewModel..addListener(_gamesViewModelUpdated);
    statsViewModel = res.statsViewModel..addListener(_otherViewModelUpdated);
    selectedTipperTipsViewModel = res.tipsViewModel
      ?..addListener(_otherViewModelUpdated);
  }

  Future<void> _initializeAdminViewModels() async {
    _disposeChildViewModels();
    final selectedComp = _requireSelectedComp();
    final res = await _selectionInit.initializeAdmin(
      selectedComp: selectedComp,
      createGamesViewModel: () => GamesViewModel(selectedComp, this),
      createStatsViewModel: (comp, gamesVm) => StatsViewModel(comp, gamesVm),
    );

    gamesViewModel = res.gamesViewModel..addListener(_gamesViewModelUpdated);
    statsViewModel = res.statsViewModel..addListener(_otherViewModelUpdated);
  }

  /// The selected comp, which child view models are only built once there is.
  DAUComp _requireSelectedComp() =>
      _selectedDAUComp ??
      (throw StateError('No comp is selected to build view models for'));

  void _listenToDAUComps() {
    _daucompsStream = _repo.streamDauComps(daucompsPath).listen(_handleEvent);
  }

  Future<void> _handleEvent(DatabaseEvent event) async {
    log('DAUCompsViewModel_handleEvent()');
    final bool isFirstLoad = !_initialDAUCompLoadCompleter.isCompleted;
    await _snapshotHandler.runWithProfiling(
      exists: event.snapshot.exists,
      rawValue: event.snapshot.value,
      isFirstLoad: isFirstLoad,
      process: () async {
        if (event.snapshot.exists) {
          final outcome = _snapshotHandler.applySnapshot(
            rawValue: event.snapshot.value,
            currentComps: _daucomps,
            activeComp: _activeDAUComp,
            selectedComp: _selectedDAUComp,
          );
          _daucomps = outcome.comps;
          _activeDAUComp = outcome.activeComp;
          _selectedDAUComp = outcome.selectedComp;
          _roundGamesCache.clear();
          if (outcome.compToRelink case final compToRelink?) {
            await linkGamesWithRounds(compToRelink.daurounds);
          }
        } else {
          log('No DAUComps found at database location: $daucompsPath');
          _daucomps = [];
        }

        if (!_initialDAUCompLoadCompleter.isCompleted) {
          _initialDAUCompLoadCompleter.complete();
        }
        return _daucomps.length;
      },
    );
    notifyListeners();
  }

  @visibleForTesting
  static String deployedAdminCallableURL(String configuredURL) =>
      AdminCompFunctions.deployedAdminCallableURL(configuredURL);

  Future<String> rescoreWithBackend(DAUComp daucompToUpdate) =>
      _adminFunctions.rescore(daucompToUpdate.dbkey);

  Future<String> getNetworkFixtureData(DAUComp daucompToUpdate) async {
    _lastFixtureDownloadRanViaCloudFunction = false;
    if (_isDownloading) {
      log('getNetworkFixtureData() is already downloading');
      return 'Fixture data is already downloading';
    }
    await initialDAUCompLoadComplete;
    // The backend downloads by comp key, so no games need to be loaded here.
    final downloader = _collaborators.networkFixtureDownloader;
    if (downloader != null) {
      return await downloader(daucompToUpdate);
    }

    try {
      final message = await _adminFunctions.downloadFixtures(
        daucompToUpdate.dbkey,
        onStarted: () {
          _isDownloading = true;
          notifyListeners();
        },
      );
      _lastFixtureDownloadRanViaCloudFunction = true;
      return message;
    } finally {
      if (_isDownloading) {
        _isDownloading = false;
        notifyListeners();
      }
    }
  }

  @visibleForTesting
  static String cloudFunctionFixtureDownloadMessage(Object? resultData) =>
      AdminCompFunctions.cloudFunctionFixtureDownloadMessage(resultData);

  bool _isLinkingGames = false;
  bool get isLinkingGames => _isLinkingGames;
  bool _gamesLinked = false;

  /// Whether the selected comp's rounds hold their games; before, all are empty.
  bool get gamesLinked => _gamesLinked;

  /// The games view model, read afresh after each wait: a comp change replaces it.
  GamesViewModel _requireGamesViewModel() =>
      gamesViewModel ??
      (throw StateError('No games view model to link rounds with'));

  Future<void> linkGamesWithRounds(List<DAURound> allRounds) async {
    log('In daucompsviewmodel.linkGamesWithRounds()');

    await otherViewModelsLoadComplete;

    if (_isLinkingGames) {
      log('linkGamesWithRounds() is already running. Skipping this call.');
      return;
    }
    _isLinkingGames = true;

    try {
      _roundGamesCache.clear();
      final result = await _roundLinker.link(
        allRounds: allRounds,
        selectedComp: _requireSelectedComp(),
        gamesViewModel: _requireGamesViewModel(),
      );
      unassignedGames = result.unassignedGames;
      splitRoundGames = result.splitRoundGames;
      _gamesLinked = true;
    } catch (e) {
      log('Error in linkGamesWithRounds(): $e');
    } finally {
      _isLinkingGames = false;
      _scheduleNextKickoffRefresh();
      notifyListeners();
    }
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

  void updateRoundAttribute(
    String dauCompDbKey,
    int roundNumber,
    String attributeName,
    Object attributeValue,
  ) => _attributeStore.updateRoundAttribute(
    dauCompDbKey,
    roundNumber,
    attributeName,
    attributeValue,
  );

  void updateCompAttribute(
    String dauCompDbKey,
    String attributeName,
    Object? attributeValue,
  ) => _attributeStore.updateCompAttribute(
    dauCompDbKey,
    attributeName,
    attributeValue,
  );

  Future<void> newDAUComp(DAUComp newDAUComp) =>
      _attributeStore.newDAUComp(newDAUComp);

  Future<void> saveBatchOfCompAttributes() =>
      _attributeStore.saveBatch(initialDAUCompLoadComplete);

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
      kickoffTimes: () =>
          round_queries.kickoffTimesForRounds(_selectedDAUComp?.daurounds),
      onRefresh: () {
        _roundGamesCache.clear();
        notifyListeners();
      },
    );
  }

  void _gamesViewModelUpdated() {
    clearLeagueLadderCache();
    _leagueLadderCache.bumpRevision();
    _otherViewModelUpdated();
  }

  @visibleForTesting
  void gamesViewModelUpdatedForTest() => _gamesViewModelUpdated();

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

  @override
  void dispose() {
    unawaited(_daucompsStream?.cancel());
    _kickoffRefreshScheduler.dispose();
    _disposeChildViewModels();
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

  /// Saves [edits] to [existingComp], or creates a comp from them when
  /// [existingComp] is null. A new comp always downloads its fixture; an edit
  /// downloads it again only when it moved a date the download works from.
  ///
  /// [currentRounds] are the comp's rounds as edited, and
  /// [initialRoundStartOverrides] each round's start override when the edit
  /// began; without it, the saved comp's overrides are used.
  Future<DAUCompSaveResult> processAndSaveDauComp(
    DAUCompEdits edits, {
    required DAUComp? existingComp,
    required List<DAURound> currentRounds,
    Map<int, DateTime?>? initialRoundStartOverrides,
  }) => _compSaver.processAndSave(
    edits,
    existingComp: existingComp,
    currentRounds: currentRounds,
    initialRoundStartOverrides: initialRoundStartOverrides,
  );
}
