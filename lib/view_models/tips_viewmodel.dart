import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/services/condition_waits.dart';
import 'package:daufootytipping/services/configured_realtime_database.dart';
import 'package:daufootytipping/services/cross_comp_tip_lookup.dart';
import 'package:daufootytipping/services/auth_aware_stream.dart';
import 'package:daufootytipping/services/startup_profiling.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:dau_shared/services/outstanding_tips_calculator.dart';
import 'package:daufootytipping/constants/paths.dart' as p;

class TipsViewModel extends ChangeNotifier {
  List<Tip> _listOfTips = [];
  Map<String, Map<String, Tip>>? _tipsByGameAndTipper;
  final DatabaseReference _db;
  final Stream<bool> Function() _signedIn;
  StreamSubscription<DatabaseEvent>? _tipsStream;

  final DAUComp selectedDAUComp;
  final Completer<void> _initialLoadCompleter = Completer();

  Future<void> get initialLoadCompleted async => _initialLoadCompleter.future;

  bool get isInitialLoadComplete => _initialLoadCompleter.isCompleted;

  /// Synchronously finds the index of the first game in [games] that the
  /// [tipper] has not yet tipped. Returns -1 if tips have not loaded or if
  /// every game has a tip.
  int firstUntippedGameIndex(List<Game> games, Tipper tipper) {
    if (!_initialLoadCompleter.isCompleted) return -1;
    for (var i = 0; i < games.length; i++) {
      final hasTip = _listOfTips.any(
        (tip) =>
            _matchesGame(tip.game, games[i]) &&
            tip.tipper.dbkey == tipper.dbkey,
      );
      if (!hasTip) return i;
    }
    return -1;
  }

  /// The tipper whose tips this holds.
  final Tipper _tipper;

  final GamesViewModel _gamesViewModel;

  //constructor - this will get all tips from db for a specific tipper - less expensive and quicker db read
  TipsViewModel.forTipper(
    this.selectedDAUComp,
    this._gamesViewModel,
    this._tipper, {
    DatabaseReference? database,
    bool listenToTips = true,
    Stream<bool> Function()? signedIn,
  }) : _db = database ?? configuredDatabaseRef(),
       _signedIn = signedIn ?? firebaseSignedInStream,
       _gameReadRetryDelay = defaultGameReadRetryDelay {
    log('TipsViewModel.forTipper constructor for tipper ${_tipper.dbkey}');
    _gamesViewModel.addListener(_update);
    if (listenToTips) {
      _listenToTips();
    } else {
      _completeInitialLoadIfNeeded();
    }
  }

  /// For looking at a tipper's tips the way the R2 rules allow: one started game
  /// at a time and nothing wider (the tipper's own node and the competition's
  /// are for the tipper and administrators only). Nothing is listened to until
  /// [watchGames] says which games.
  TipsViewModel.forTipperGames(
    this.selectedDAUComp,
    this._gamesViewModel,
    this._tipper, {
    DatabaseReference? database,
    Duration gameReadRetryDelay = defaultGameReadRetryDelay,
    Stream<bool> Function()? signedIn,
  }) : _db = database ?? configuredDatabaseRef(),
       _signedIn = signedIn ?? firebaseSignedInStream,
       _gameReadRetryDelay = gameReadRetryDelay {
    _perGame = true;
    log('TipsViewModel.forTipperGames constructor for tipper ${_tipper.dbkey}');
    _gamesViewModel.addListener(_update);
  }

  /// How long to wait before trying again to read a game the server would not
  /// show: the device's clock may be a little ahead of the server's, so the game
  /// has started here but its tips are not yet readable there.
  static const Duration defaultGameReadRetryDelay = Duration(seconds: 5);

  /// How many times in a row a game is tried again without being asked to.
  static const int maxAutomaticGameReadRetries = 3;

  bool _perGame = false;
  bool _disposed = false;
  final Duration _gameReadRetryDelay;
  final Map<String, StreamSubscription<DatabaseEvent>> _gameStreams = {};
  final Map<String, Tip> _perGameTips = {};
  Map<String, Game> _wantedGames = {};
  final Map<String, int> _failedGameReads = {};
  Timer? _gameReadRetryTimer;

  /// Per-game mode only (anything else ignores the call): listens to the tips of
  /// exactly [games], opens a listener for each game not yet watched and closes
  /// the ones no longer wanted. Asking again for the same games changes nothing
  /// and notifies nobody, so a screen may call it on every refresh. Completes
  /// once every newly watched game has answered once; a game the server refuses
  /// to show (its kickoff has not passed there yet) counts as answered, with no
  /// tip. Such a game is not watched any more, so asking again tries it afresh,
  /// and it is tried again on its own a few times, a few seconds apart.
  Future<void> watchGames(Iterable<Game> games) async {
    if (!_perGame || _disposed) {
      return;
    }
    final Map<String, Game> wanted = {
      for (final game in games) game.dbkey: game,
    };
    _wantedGames = wanted;
    _failedGameReads.removeWhere(
      (String key, int _) => !wanted.containsKey(key),
    );

    bool changed = false;
    for (final String key
        in _gameStreams.keys
            .where((key) => !wanted.containsKey(key))
            .toList()) {
      await _gameStreams.remove(key)?.cancel();
      _perGameTips.remove(key);
      changed = true;
    }

    final List<Future<void>> firstAnswers = [
      for (final Game game in wanted.values)
        if (!_gameStreams.containsKey(game.dbkey)) _watchGame(game),
    ];

    if (changed) {
      _publishPerGameTips();
    }
    await Future.wait(firstAnswers);
    _completeInitialLoadIfNeeded();
  }

  /// Opens a listener for [game]'s tip. Completes when the game first
  /// answers, or the server refuses to show it.
  Future<void> _watchGame(Game game) {
    final String gameKey = game.dbkey;
    final Completer<void> firstAnswer = Completer<void>();
    // Assigned before any error can arrive: the listener opens only on a
    // signed-in event, which comes after listen returns.
    // ignore: cancel_subscriptions -- kept in _gameStreams, which watchGames and dispose cancel.
    StreamSubscription<DatabaseEvent>? subscription;
    subscription =
        authAwareStream<DatabaseEvent>(
          signedIn: _signedIn,
          open: () => _db
              .child(
                '${p.tipsPathRoot}/${selectedDAUComp.dbkey}/${_tipper.dbkey}/$gameKey',
              )
              .onValue,
          onSourceError: (Object error, StackTrace stackTrace) {
            log('TipsViewModel: cannot read game $gameKey: $error');
            if (subscription case final failed?) {
              _gameReadFailed(gameKey, failed);
            }
            if (!firstAnswer.isCompleted) firstAnswer.complete();
          },
        ).listen((DatabaseEvent event) {
          _failedGameReads.remove(gameKey);
          _applyGameSnapshot(game, event.snapshot);
          if (!firstAnswer.isCompleted) {
            firstAnswer.complete();
          }
        });
    _gameStreams[gameKey] = subscription;
    return firstAnswer.future;
  }

  /// The server would not show the tip for [gameKey], and a listener it has
  /// refused does not recover. Drops it, so that the next [watchGames] opens a
  /// fresh one, and tries once more on its own after a short wait, a few times.
  void _gameReadFailed(
    String gameKey,
    StreamSubscription<DatabaseEvent> failed,
  ) {
    unawaited(failed.cancel());
    if (identical(_gameStreams[gameKey], failed)) {
      _gameStreams.remove(gameKey);
    }
    if (_perGameTips.remove(gameKey) != null) {
      _publishPerGameTips();
    }
    final int failures = (_failedGameReads[gameKey] ?? 0) + 1;
    _failedGameReads[gameKey] = failures;
    if (failures > maxAutomaticGameReadRetries || _disposed) {
      return;
    }
    if (_gameReadRetryTimer?.isActive ?? false) {
      return;
    }
    _gameReadRetryTimer = Timer(_gameReadRetryDelay, () {
      unawaited(watchGames(_wantedGames.values));
    });
  }

  void _applyGameSnapshot(Game game, DataSnapshot snapshot) {
    final Object? value = snapshot.exists ? snapshot.value : null;
    if (value is Map) {
      _perGameTips[game.dbkey] = Tip.fromJson(
        Map<String, dynamic>.from(value),
        game.dbkey,
        _tipper,
        game,
      );
    } else {
      _perGameTips.remove(game.dbkey);
    }
    _publishPerGameTips();
  }

  void _publishPerGameTips() {
    _listOfTips = _perGameTips.values.toList();
    _tipsByGameAndTipper = null;
    _crossCompTips.clear();
    notifyListeners();
  }

  /// The games changed: matches the stored tips to them again, so a tip whose
  /// game had gone shows once its game is back, and clears the caches.
  void _update() {
    if (!_perGame) {
      if (_gamesViewModel.loadedGames case final games?) {
        _matchStoredTips(games);
      }
    }
    _tipsByGameAndTipper = null;
    _crossCompTips.clear();
    notifyListeners(); //notify our consumers that the data may have changed to gamesViewModel.games data that we have a dependency on
  }

  void _listenToTips() {
    _tipsStream =
        authAwareStream<DatabaseEvent>(
          signedIn: _signedIn,
          open: () => _db
              .child(
                '${p.tipsPathRoot}/${selectedDAUComp.dbkey}/${_tipper.dbkey}',
              )
              .onValue,
        ).listen((event) {
          unawaited(_handleEvent(event));
        });
  }

  void _completeInitialLoadIfNeeded() {
    if (!_initialLoadCompleter.isCompleted) {
      _initialLoadCompleter.complete();
    }
  }

  Future<void> _handleEvent(DatabaseEvent event) async {
    await _applyTipsSnapshot(event.snapshot);
  }

  Future<void> _applyTipsSnapshot(DataSnapshot snapshot) async {
    try {
      if (snapshot.exists) {
        await _loadTipsFrom(snapshot);
      } else {
        log('TipsViewModel._handleEvent() No tips found in realtime database');
        _storedTips = {};
        _listOfTips = [];
      }
    } finally {
      _tipsByGameAndTipper = null;
      _crossCompTips.clear();
      if (!_initialLoadCompleter.isCompleted) {
        _completeInitialLoadIfNeeded();
        StartupProfiling.instant(
          'startup.tips_initial_load_complete',
          arguments: <String, Object?>{
            'tipperScoped': true,
            'tipCount': _listOfTips.length,
          },
        );
      }
      notifyListeners();
    }
  }

  /// The tipper's tips as last read, by game key, kept so that they can be
  /// matched to the games again whenever the games change.
  Map<String, Map<Object?, Object?>> _storedTips = {};

  /// Reads the tipper's tips from [snapshot], each matched to its game.
  Future<void> _loadTipsFrom(DataSnapshot snapshot) async {
    log('_handleEvent deserializing tips for tipper ${_tipper.dbkey}');
    final stopwatch = Stopwatch()..start();
    _storedTips = {
      for (final MapEntry(:key, :value) in (snapshot.value as Map).entries)
        key as String: value as Map<Object?, Object?>,
    };
    log(
      '_handleEvent (Tipper ${_tipper.dbkey}) - number of tips to deserialize: ${_storedTips.length}',
    );
    _matchStoredTips(await _gamesViewModel.getGames());
    stopwatch.stop();
    log(
      'Single tipper tip loading completed in ${stopwatch.elapsedMilliseconds}ms for ${_listOfTips.length} tips',
    );
    StartupProfiling.instant(
      'startup.single_tipper_tips_loaded',
      arguments: <String, Object?>{
        'elapsedMs': stopwatch.elapsedMilliseconds,
        'tipCount': _listOfTips.length,
      },
    );
  }

  /// Builds the tips from [_storedTips], each matched to its game in [games].
  /// A tip whose game is not there is left out until the games hold it, as
  /// after a games node is deleted and restored.
  void _matchStoredTips(List<Game> games) {
    final Map<String, Game> gameMap = {
      for (final game in games) game.dbkey: game,
    };
    final List<Tip> tips = [];
    for (final MapEntry(key: gameKey, value: tipJson) in _storedTips.entries) {
      final Game? game = gameMap[gameKey];
      if (game == null) {
        log('TipsViewModel: no game $gameKey for a stored tip yet');
        continue;
      }
      tips.add(Tip.fromJson(tipJson, gameKey, _tipper, game));
    }
    _listOfTips = tips;
  }

  bool _matchesGame(Game cachedGame, Game lookupGame) {
    return cachedGame.dbkey == lookupGame.dbkey &&
        cachedGame.startTimeUTC == lookupGame.startTimeUTC &&
        cachedGame.homeTeam.dbkey == lookupGame.homeTeam.dbkey &&
        cachedGame.awayTeam.dbkey == lookupGame.awayTeam.dbkey;
  }

  Tip? _defaultTipIfGameStarted(Game game, Tipper tipper) {
    if (game.gameState == GameState.startedResultKnown ||
        game.gameState == GameState.startedResultNotKnown) {
      return Tip(
        tip: GameResult.d,
        // set this tipper time as epoch,
        // allows us to easily identify tips that were not submitted
        submittedTimeUTC: DateTime.fromMicrosecondsSinceEpoch(0, isUtc: true),
        game: game,
        tipper: tipper,
      );
    }

    return null;
  }

  Tip _rebindTipToCurrentGame(Tip tip, Game currentGame) {
    if (identical(tip.game, currentGame)) {
      return tip;
    }

    return Tip(
      dbkey: tip.dbkey,
      game: currentGame,
      tipper: tip.tipper,
      tip: tip.tip,
      submittedTimeUTC: tip.submittedTimeUTC,
    );
  }

  Future<Tip?> findTip(Game game, Tipper tipper) async {
    await initialLoadCompleted;
    return tipFor(game, tipper);
  }

  /// [tipper]'s tip for [game], bound to [game] as given (its scoring), or a
  /// default tip once the game has started untipped. Null until the tips have
  /// loaded, so a tipper's tip is never shown as a default while it loads.
  Tip? tipFor(Game game, Tipper tipper) {
    if (!isInitialLoadComplete) return null;
    Tip? foundTip = _tipsForGameByTipper(game)[tipper.dbkey];

    if (foundTip == null && _gameBelongsToComp(game, selectedDAUComp)) {
      foundTip = _findCurrentCompTipByGameKey(game, tipper);
    }

    if (foundTip != null) {
      foundTip = _rebindTipToCurrentGame(foundTip, game);
    }

    foundTip ??= _defaultTipIfGameStarted(game, tipper);

    return foundTip;
  }

  Tip? _findCurrentCompTipByGameKey(Game game, Tipper tipper) {
    return _listOfTips.firstWhereOrNull(
      (tip) => tip.game.dbkey == game.dbkey && tip.tipper.dbkey == tipper.dbkey,
    );
  }

  Map<String, Tip> _tipsForGameByTipper(Game game) {
    final tipsByGameAndTipper = _tipsByGameAndTipper ??=
        _buildTipsByGameAndTipper();
    return tipsByGameAndTipper[_gameTipCacheKey(game)] ?? const {};
  }

  Map<String, Map<String, Tip>> _buildTipsByGameAndTipper() {
    final index = <String, Map<String, Tip>>{};
    for (final tip in _listOfTips) {
      if (tip.tipper.dbkey == null) {
        continue;
      }
      final gameKey = _gameTipCacheKey(tip.game);
      index.putIfAbsent(gameKey, () => <String, Tip>{})[tip.tipper.dbkey!] =
          tip;
    }
    return index;
  }

  String _gameTipCacheKey(Game game) {
    return '${game.dbkey}|${game.startTimeUTC.toUtc().millisecondsSinceEpoch}|${game.homeTeam.dbkey}|${game.awayTeam.dbkey}';
  }

  bool _gameBelongsToComp(Game game, DAUComp dauComp) {
    return Game.roundForKickoff(
          kickoffUTC: game.startTimeUTC,
          league: game.league,
          rounds: dauComp.daurounds,
          aflCutoffUTC: dauComp.aflRegularCompEndDateUTC,
          nrlCutoffUTC: dauComp.nrlRegularCompEndDateUTC,
          boundFinalRoundByEndDate: true,
        ) !=
        null;
  }

  /// Tips read from other competitions, kept for a while.
  late final CrossCompTipLookup _crossCompTips = CrossCompTipLookup(_db);

  Future<Tip?> findTipAcrossCompetitions(
    Game game,
    Tipper tipper,
    Iterable<DAUComp> dauComps,
  ) async {
    await initialLoadCompleted;

    final candidateComps = dauComps
        .where((comp) => comp.dbkey != null && _gameBelongsToComp(game, comp))
        .toList();

    if (candidateComps.any((comp) => comp.dbkey == selectedDAUComp.dbkey)) {
      final currentCompTip = await findTip(game, tipper);
      if (currentCompTip != null && !currentCompTip.isDefaultTip()) {
        return currentCompTip;
      }
    }

    final otherCompTip = await _crossCompTips.find(
      game,
      tipper,
      candidateComps.where((comp) => comp.dbkey != selectedDAUComp.dbkey),
    );
    if (otherCompTip != null) {
      return otherCompTip;
    }

    return _defaultTipIfGameStarted(game, tipper);
  }

  /// How long [waitForTipUpdate] waits by default.
  static const Duration tipUpdateWaitLimit = Duration(seconds: 10);

  /// Waits until the cache holds [expectedTip] (same game, tipper, choice and
  /// second of submission), so stats are worked out from it. Returns false if
  /// it has not arrived within [limit], or this view model is disposed first.
  Future<bool> waitForTipUpdate(
    Tip expectedTip, {
    Duration limit = tipUpdateWaitLimit,
  }) => _disposed
      ? Future.value(false)
      : _tipWaits.waitFor(
          () => isInitialLoadComplete && _hasTip(expectedTip),
          limit,
        );

  final ConditionWaits _tipWaits = ConditionWaits();

  @override
  void notifyListeners() {
    super.notifyListeners();
    // Every change to the cache is announced here, so the waits check it here.
    _tipWaits.check();
  }

  bool _hasTip(Tip expected) => _listOfTips.any(
    (tip) =>
        // By game key: the fixture may move the kickoff while the tip saves.
        tip.game.dbkey == expected.game.dbkey &&
        tip.tipper.dbkey == expected.tipper.dbkey &&
        tip.tip == expected.tip &&
        // Second precision: the database keeps epoch seconds.
        tip.submittedTimeUTC.millisecondsSinceEpoch ~/ 1000 ==
            expected.submittedTimeUTC.millisecondsSinceEpoch ~/ 1000,
  );

  // returns true if the supplied tipper has submitted at least one tip for the comp
  // Outstanding tips for games that have not started yet (includes startingSoon).
  int numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
    DAURound round,
    League league,
  ) {
    return OutstandingTipsCalculator.countUpcomingUntippedGames(
      games: round.getGamesForLeague(league),
      submittedGameKeys: _listOfTips.map((tip) => tip.game.dbkey).toSet(),
      now: DateTime.now().toUtc(),
    );
  }

  // method to return the number of margin tips for the supplied round and league
  int numberOfMarginTipsSubmittedForRoundAndLeague(
    DAURound round,
    League league,
  ) {
    return _listOfTips
        .where(
          (tip) =>
              tip.game.getDAURound(selectedDAUComp) == round &&
              tip.game.league == league &&
              (tip.tip == GameResult.a || tip.tip == GameResult.e),
        )
        .length;
  }

  /// The tip [tipper] has made for the game, as this device shows it, or null if
  /// they have not tipped it. Unlike [findTip], a game never tipped is not given a
  /// default tip. A tip the device has queued but the server has not yet accepted
  /// is shown too.
  Tip? submittedTipForGame(String gameKey, Tipper tipper) {
    for (final tip in _listOfTips) {
      if (tip.game.dbkey == gameKey && tip.tipper.dbkey == tipper.dbkey) {
        return tip;
      }
    }
    return null;
  }

  List<Tip> getTipsForTipper(Tipper tipper) {
    return _listOfTips
        .where((tip) => tip.tipper.dbkey == tipper.dbkey)
        .toList();
  }

  @override
  void dispose() {
    _disposed = true;
    _gameReadRetryTimer?.cancel();
    unawaited(_tipsStream?.cancel()); // stop listening to stream
    for (final StreamSubscription<DatabaseEvent> stream
        in _gameStreams.values) {
      unawaited(stream.cancel());
    }
    _gameStreams.clear();
    _gamesViewModel.removeListener(_update);
    _tipWaits.endAll();
    super.dispose();
  }

  @visibleForTesting
  void setTipsForTest(List<Tip> tips) {
    _listOfTips = List.of(tips);
    _tipsByGameAndTipper = null;
    _completeInitialLoadIfNeeded();
    notifyListeners();
  }
}
