import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/models/crowdsourcedscore.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/services/tipping_deadline.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

// Helper class to structure historical matchup data for the UI
class HistoricalMatchupUIData {
  final String year;
  final String month;
  final String winningTeamName;
  final String winType; // "Home" or "Away" or "Draw"
  final String userTipTeamName;
  final bool isCurrentYear;
  final Game
  pastGame; // Keep a reference to the original game if needed for more details
  final String location; // New field

  HistoricalMatchupUIData({
    required this.year,
    required this.month,
    required this.winningTeamName,
    required this.winType,
    required this.userTipTeamName,
    required this.isCurrentYear,
    required this.pastGame,
    required this.location, // Added to constructor
  });
}

class GameTipViewModel extends ChangeNotifier {
  Tip? _tip;

  Tip? get tip => _tip;

  TipsViewModel allTipsViewModel;
  Tipper currentTipper;
  final DAUComp _currentDAUComp;
  Game game;

  int? _homeTeamScore;
  int? get homeTeamScore => _homeTeamScore;
  int? _awayTeamScore;
  int? get awayTeamScore => _awayTeamScore;
  GameState _gameState;

  bool _disposed = false;
  Timer? _tipDeadlineTimer;
  ConfigViewModel? _deadlineConfig;

  void _scheduleTipDeadline() {
    _tipDeadlineTimer?.cancel();
    final remaining = tippingDeadline(game.startTimeUTC)
        .difference(tippingNow());
    if (remaining > Duration.zero) {
      _tipDeadlineTimer = Timer(remaining, _notifyListenersIfAlive);
    }
    _notifyListenersIfAlive();
  }

  final bool _listensToGamesViewModel;

  final Completer<void> _initialLoadCompleter = Completer();

  //constructor
  GameTipViewModel(
    this.currentTipper,
    this._currentDAUComp,
    this.game,
    this.allTipsViewModel,
  ) : _gameState = game.gameState,
       _listensToGamesViewModel =
           _currentDAUComp.latestsCompletedRoundNumber() <
           _currentDAUComp.daurounds.length {
    _homeTeamScore = game.scoring?.currentScore(ScoringTeam.home);
    _awayTeamScore = game.scoring?.currentScore(ScoringTeam.away);
    allTipsViewModel.addListener(_tipsUpdated); // Restored listener for tips
    // only monitor gamesViewModel if the comp still has active rounds
    if (_listensToGamesViewModel) {
      allTipsViewModel.gamesViewModel.addListener(_gamesViewModelUpdated);
    } else {
      log(
        'GameTipsViewModel constructor: ${_currentDAUComp.name} has no active rounds. Not listening to gamesViewModel',
      );
    }

    _findTip();
    _gameStartedTrigger();
    if (di.isRegistered<ConfigViewModel>()) {
      _deadlineConfig = di<ConfigViewModel>()
        ..addListener(_scheduleTipDeadline);
    }
    _scheduleTipDeadline();
  }

  // this method will delay returning until the game has started,
  // then use notifyListeners to trigger the UI to update
  void _gameStartedTrigger() async {
    // if the game has already started, then we don't need to wait , just return
    if ((game.gameState == GameState.startedResultNotKnown ||
        game.gameState == GameState.startedResultKnown)) {
      return;
    }

    // calculate the time until the game starts and create a future.delayed
    // to wait until the game starts
    var timeUntilGameStarts = game.startTimeUTC.difference(
      DateTime.now().toUtc(),
    );

    // wait for the game to start before updating the UI
    await Future.delayed(timeUntilGameStarts);

    if (_disposed) {
      return;
    }

    // now that the game has started, trigger the UI to update
    log(
      'GameTipsViewModel._gameStartedTrigger()  Notify listeners called for game ${game.homeTeam.name} v ${game.awayTeam.name}, ${game.gameState}.',
    );
    _notifyListenersIfAlive();
  }

  void _tipsUpdated() async {
    // we may have new data lets check if we need to update our tip
    Tip? newTip = (await allTipsViewModel.findTip(game, currentTipper));
    if (_disposed) {
      return;
    }
    // if the tip has changed, then update the tip and notify listeners
    if (!_isEquivalentTip(newTip, _tip)) {
      _tip = newTip;
      _syncTipGameScoring();
      log(
        'GameTipsViewModel._tipsUpdated() Notify listeners called for game ${game.homeTeam.name} v ${game.awayTeam.name}, ${game.gameState}. ',
      );
      _notifyListenersIfAlive();
    }
  }

  bool _isEquivalentTip(Tip? a, Tip? b) {
    if (identical(a, b)) {
      return true;
    }
    if (a == null || b == null) {
      return a == b;
    }

    return a.game.dbkey == b.game.dbkey &&
        a.tipper.dbkey == b.tipper.dbkey &&
        a.tip == b.tip &&
        (a.submittedTimeUTC.millisecondsSinceEpoch ~/ 1000) ==
            (b.submittedTimeUTC.millisecondsSinceEpoch ~/ 1000);
  }

  void _gamesViewModelUpdated() async {
    final previousHomeScore = _homeTeamScore;
    final previousAwayScore = _awayTeamScore;
    final previousGameState = _gameState;

    final previousKickoff = game.startTimeUTC;
    final updatedGame = await allTipsViewModel.gamesViewModel.findGame(
      game.dbkey,
    );
    // A game dropped from the fixture keeps showing as it last was.
    if (_disposed || updatedGame == null) {
      return;
    }
    game = updatedGame;
    if (game.startTimeUTC != previousKickoff) {
      // The fixture was moved: tipping now closes at a different time.
      _scheduleTipDeadline();
    }
    _tip?.game.scoring = game.scoring; //update the tip scoring

    _homeTeamScore = game.scoring?.currentScore(ScoringTeam.home);
    _awayTeamScore = game.scoring?.currentScore(ScoringTeam.away);
    _gameState = game.gameState;

    final scoresChanged =
        previousHomeScore != _homeTeamScore ||
        previousAwayScore != _awayTeamScore;
    final gameStateChanged = previousGameState != game.gameState;

    if (!scoresChanged && !gameStateChanged) {
      log(
        'GameTipsViewModel._gamesViewModelUpdated() no-op for game ${game.dbkey}; scores and state unchanged.',
      );
      return;
    }

    log(
      'GameTipsViewModel._gamesViewModelUpdated() called for game ${game.dbkey}, ${game.gameState}. Notify listeners',
    );
    _notifyListenersIfAlive();
  }

  void _findTip() async {
    await allTipsViewModel.initialLoadCompleted;
    if (_disposed) {
      return;
    }

    _tip = await allTipsViewModel.findTip(game, currentTipper);
    if (_disposed) {
      return;
    }
    _syncTipGameScoring();

    // flag our initial load as complete
    if (!_initialLoadCompleter.isCompleted) {
      _initialLoadCompleter.complete();
    }

    _notifyListenersIfAlive();
  }

  void _syncTipGameScoring() {
    _tip?.game.scoring = game.scoring;
  }

  Future<Tip?> getTip() async {
    if (!_initialLoadCompleter.isCompleted) {
      await _initialLoadCompleter.future;
    }

    return _tip;
  }

  void _notifyListenersIfAlive() {
    if (_disposed) {
      return;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _tipDeadlineTimer?.cancel();
    _deadlineConfig?.removeListener(_scheduleTipDeadline);
    if (_listensToGamesViewModel) {
      allTipsViewModel.gamesViewModel.removeListener(_gamesViewModelUpdated);
    }
    allTipsViewModel.removeListener(_tipsUpdated);
    super.dispose();
  }
}
