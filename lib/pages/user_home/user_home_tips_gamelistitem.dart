import 'dart:async';
import 'dart:developer'; // For log()

import 'package:daufootytipping/services/game_stats_store.dart';
import 'package:daufootytipping/services/tipping_deadline.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league_ladder.dart';
import 'package:daufootytipping/models/scoring.dart' show GameResult;
import 'package:daufootytipping/models/scoring_gamestats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_livescoring_modal.dart';
import 'package:daufootytipping/widgets/live_scores_warning_card.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/gametip_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_card_adapter.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_submit.dart';
import 'package:daufootytipping/services/tip_submitter.dart';
import 'package:daufootytipping/widgets/tips/adaptive_tips_card.dart';
import 'package:daufootytipping/widgets/tips/tips_card_layout.dart';
import 'package:flutter/foundation.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:flutter/material.dart';
import 'package:daufootytipping/pages/user_home/user_home_league_ladder_page.dart'; // Added import
import 'package:watch_it/watch_it.dart';

class GameListItem extends StatefulWidget {
  const GameListItem({
    super.key,
    required this.layout,
    required this.game,
    required this.currentTipper,
    required this.currentDAUComp,
    required this.allTipsViewModel,
    required this.isPercentStatsPage,
    this.gameTipViewModel, // Optional for testing
  });

  final TipsCardLayout layout;
  final Game game;
  final Tipper currentTipper;
  final DAUComp currentDAUComp;
  final TipsViewModel allTipsViewModel;
  final bool isPercentStatsPage;
  final GameTipViewModel? gameTipViewModel; // Optional for testing

  @override
  State<GameListItem> createState() => _GameListItemState();
}

class _GameListItemState extends State<GameListItem> {
  static const String _loadingRankLabel = '--';
  static const String _noRankLabel = '';

  GameTipViewModel? _ownedGameTipsViewModel;

  /// Remembered by identity, not index: the result panel is inserted
  /// ahead of the others once a game starts.
  TipsPanel? _activePanel;
  GameTipViewModel get gameTipsViewModel =>
      widget.gameTipViewModel ??
      _ownedGameTipsViewModel ??
      (throw StateError('The game tip view model is not created yet'));

  // New state variables for ladder ranks
  String? _homeOrdinalRankLabel;
  String? _awayOrdinalRankLabel;
  bool _isLoadingLadderRank = false;
  int _ladderRequestVersion = 0;
  late final ValueListenable<int> _leagueLadderRevision;

  @override
  void initState() {
    super.initState();
    _leagueLadderRevision = di<DAUCompsViewModel>().leagueLadderRevision;
    _leagueLadderRevision.addListener(_leagueLadderUpdated);
    _syncGameTipViewModel();
    _scheduleLadderRankFetch();
  }

  void _leagueLadderUpdated() {
    _resetLadderRanks();
    _scheduleLadderRankFetch();
  }

  @override
  void didUpdateWidget(covariant GameListItem oldWidget) {
    super.didUpdateWidget(oldWidget);

    final bool compChanged = widget.currentDAUComp != oldWidget.currentDAUComp;
    final bool gameChanged = widget.game.dbkey != oldWidget.game.dbkey;
    final bool tipperChanged = widget.currentTipper != oldWidget.currentTipper;
    final bool tipsViewModelChanged =
        widget.allTipsViewModel != oldWidget.allTipsViewModel;
    final bool injectedViewModelChanged =
        widget.gameTipViewModel != oldWidget.gameTipViewModel;

    if (compChanged ||
        gameChanged ||
        tipperChanged ||
        tipsViewModelChanged ||
        injectedViewModelChanged) {
      _syncGameTipViewModel(
        recreateOwned:
            compChanged ||
            gameChanged ||
            tipperChanged ||
            tipsViewModelChanged ||
            injectedViewModelChanged,
      );
    }

    if (compChanged || gameChanged || injectedViewModelChanged) {
      _resetLadderRanks();
      _scheduleLadderRankFetch();
    }
  }

  Future<void> _fetchAndSetLadderRanks() async {
    if (!mounted) return;
    final int requestVersion = ++_ladderRequestVersion;
    setState(() {
      _isLoadingLadderRank = true;
    });

    try {
      final calculatedLadder = await di<DAUCompsViewModel>()
          .getOrCalculateLeagueLadder(gameTipsViewModel.game.league);

      String calculatedHomeLabel = _noRankLabel;
      String calculatedAwayLabel = _noRankLabel;

      if (calculatedLadder != null) {
        final homeIdx = calculatedLadder.teams.indexWhere(
          (t) => t.dbkey == gameTipsViewModel.game.homeTeam.dbkey,
        );
        final homeRank = (homeIdx == -1) ? null : homeIdx + 1;
        calculatedHomeLabel = homeRank != null
            ? LeagueLadder.ordinal(homeRank)
            : _noRankLabel;

        final awayIdx = calculatedLadder.teams.indexWhere(
          (t) => t.dbkey == gameTipsViewModel.game.awayTeam.dbkey,
        );
        final awayRank = (awayIdx == -1) ? null : awayIdx + 1;
        calculatedAwayLabel = awayRank != null
            ? LeagueLadder.ordinal(awayRank)
            : _noRankLabel;
      }

      if (!mounted || requestVersion != _ladderRequestVersion) return;
      setState(() {
        _homeOrdinalRankLabel = calculatedHomeLabel;
        _awayOrdinalRankLabel = calculatedAwayLabel;
        _isLoadingLadderRank = false;
      });
    } catch (e) {
      log('Error fetching and setting ladder ranks: $e');
      if (!mounted || requestVersion != _ladderRequestVersion) return;
      setState(() {
        _homeOrdinalRankLabel = 'N/A'; // Error indicator
        _awayOrdinalRankLabel = 'N/A'; // Error indicator
        _isLoadingLadderRank = false;
      });
    }
  }

  void _syncGameTipViewModel({bool recreateOwned = false}) {
    if (widget.gameTipViewModel != null) {
      _disposeOwnedGameTipViewModel();
      return;
    }

    if (_ownedGameTipsViewModel == null || recreateOwned) {
      _disposeOwnedGameTipViewModel();
      _ownedGameTipsViewModel = GameTipViewModel(
        widget.currentTipper,
        widget.currentDAUComp,
        widget.game,
        widget.allTipsViewModel,
      );
    }
  }

  void _scheduleLadderRankFetch() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _homeOrdinalRankLabel == null &&
          _awayOrdinalRankLabel == null &&
          !_isLoadingLadderRank) {
        unawaited(_fetchAndSetLadderRanks());
      }
    });
  }

  void _resetLadderRanks() {
    _ladderRequestVersion++;
    if (!mounted) {
      _homeOrdinalRankLabel = null;
      _awayOrdinalRankLabel = null;
      _isLoadingLadderRank = false;
      return;
    }
    setState(() {
      _homeOrdinalRankLabel = null;
      _awayOrdinalRankLabel = null;
      _isLoadingLadderRank = false;
    });
  }

  void _disposeOwnedGameTipViewModel() {
    _ownedGameTipsViewModel?.dispose();
    _ownedGameTipsViewModel = null;
  }

  @override
  void dispose() {
    _ladderRequestVersion++;
    _leagueLadderRevision.removeListener(_leagueLadderUpdated);
    _disposeOwnedGameTipViewModel();
    super.dispose();
  }

  /// What a rank shows: dashes while the ladder loads, else the ordinal.
  String _rankShown(String? ordinal) =>
      _isLoadingLadderRank ? _loadingRankLabel : (ordinal ?? _noRankLabel);

  @override
  Widget build(BuildContext context) {
    // A closure rather than a widget built here: the ranks and the remembered
    // panel are read each time it runs, which includes rebuilds the stats or
    // the game tip start without this State building again. Taps act through
    // the builder's [context], which outlasts the card when the stats arrive.
    Widget card(
      BuildContext context,
      GameTipViewModel gameTipViewModel, {
      GameStatsEntry? gameStatsEntry,
      bool percentStatsLoading = false,
    }) => _GameCard(
      gameTipViewModel: gameTipViewModel,
      layout: widget.layout,
      percentStats: widget.isPercentStatsPage,
      homeRank: _rankShown(_homeOrdinalRankLabel),
      awayRank: _rankShown(_awayOrdinalRankLabel),
      rememberedPanel: _activePanel,
      onPanelChanged: (panel) => _activePanel = panel,
      saving: di<TipSubmitter>().isSaving(
        widget.currentDAUComp,
        widget.currentTipper,
        gameTipViewModel.game,
      ),
      onTip: widget.isPercentStatsPage
          ? null
          : (option) => _submit(context, gameTipViewModel, option),
      onMatchup: () => _openMatchup(context, gameTipViewModel),
      onInterimScore: () => LiveScoresWarningCard.showLiveScoreDetails(context),
      gameStatsEntry: gameStatsEntry,
      percentStatsLoading: percentStatsLoading,
    );

    return ListenableBuilder(
      listenable: Listenable.merge([gameTipsViewModel, di<TipSubmitter>()]),
      builder: (context, child) {
        if (!widget.isPercentStatsPage) {
          // The live game stats listener keeps the entry current, so the
          // average only needs reading here, not requesting.
          final statsViewModel = di<DAUCompsViewModel>().statsViewModel;
          if (statsViewModel == null) {
            return card(context, gameTipsViewModel);
          }
          return ListenableBuilder(
            listenable: statsViewModel,
            builder: (context, child) => card(
              context,
              gameTipsViewModel,
              gameStatsEntry: statsViewModel.gameStatsEntryFor(
                gameTipsViewModel.game,
              ),
            ),
          );
        }
        return _PercentStatsCard(
          gameTipViewModel: gameTipsViewModel,
          builder: (entry, loading) => card(
            context,
            gameTipsViewModel,
            gameStatsEntry: entry,
            percentStatsLoading: loading,
          ),
        );
      },
    );
  }

  Future<void> _submit(
    BuildContext context,
    GameTipViewModel gameTipViewModel,
    GameResult choice,
  ) => submitTip(
    context,
    tipSubmissionFor(
      comp: widget.currentDAUComp,
      game: gameTipViewModel.game,
      tipper: widget.currentTipper,
      currentTip: gameTipViewModel.tip,
      tips: widget.allTipsViewModel,
      choice: choice,
    ),
  );

  /// Live scoring for a game under way that the tipper tipped, once tipping
  /// has closed; otherwise the two teams on the ladder.
  void _openMatchup(BuildContext context, GameTipViewModel gameTipViewModel) {
    final game = gameTipViewModel.game;
    final tip = gameTipViewModel.tip;
    if (game.gameState == GameState.startedResultNotKnown && tip != null) {
      if (tippingIsOpen(game.startTimeUTC)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Live scoring is not open yet. Please try again in a moment.',
            ),
          ),
        );
        return;
      }
      unawaited(
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (context) => LiveScoringModal(tip),
        ),
      );
      return;
    }
    Navigator.push(
      context,
      appPageRoute(
        (context) => LeagueLadderPage(
          league: game.league,
          teamDbKeysToDisplay: [game.homeTeam.dbkey, game.awayTeam.dbkey],
          customTitle: "League Leaderboard comparison.",
          // The card's logos are tagged per game, so the ladder has to adopt
          // this game's tags for the flight to find them.
          heroTags: {
            for (final team in [game.homeTeam, game.awayTeam])
              team.dbkey: tipsCardHeroTag(
                gameDbKey: game.dbkey,
                teamDbKey: team.dbkey,
              ),
          },
        ),
      ),
    );
  }

  // _initLeagueLadder is now _fetchAndSetLadderRanks
  // _buildNewHistoricalMatchupsCard has been removed.
}

/// The stats tab's card: follows the game's stats from the selected comp's
/// [StatsViewModel], asks for them if they are missing, and hands them to
/// [builder].
class _PercentStatsCard extends StatelessWidget {
  const _PercentStatsCard({
    required this.gameTipViewModel,
    required this.builder,
  });

  final GameTipViewModel gameTipViewModel;

  /// Builds the card from the complete stats, if loaded, and whether they are
  /// loading.
  final Widget Function(GameStatsEntry? entry, bool loading) builder;

  @override
  Widget build(BuildContext context) {
    final statsViewModel = di<DAUCompsViewModel>().statsViewModel;
    if (statsViewModel == null) {
      return _PercentStatsRequest(
        gameTipViewModel: gameTipViewModel,
        statsViewModel: null,
        gameStatsEntry: null,
        builder: builder,
      );
    }
    return ListenableBuilder(
      listenable: statsViewModel,
      builder: (context, child) => _PercentStatsRequest(
        gameTipViewModel: gameTipViewModel,
        statsViewModel: statsViewModel,
        gameStatsEntry: statsViewModel.gameStatsEntryFor(gameTipViewModel.game),
        builder: builder,
      ),
    );
  }
}

/// One game's tips card, with its ladder ranks and the panel the tipper last
/// chose.
class _GameCard extends StatelessWidget {
  const _GameCard({
    required this.gameTipViewModel,
    required this.layout,
    required this.percentStats,
    required this.homeRank,
    required this.awayRank,
    required this.rememberedPanel,
    required this.onPanelChanged,
    required this.saving,
    required this.onTip,
    required this.onMatchup,
    required this.onInterimScore,
    required this.gameStatsEntry,
    required this.percentStatsLoading,
  });

  final GameTipViewModel gameTipViewModel;
  final TipsCardLayout layout;

  /// Whether this is the stats tab's card of how the field tipped.
  final bool percentStats;

  final String homeRank;
  final String awayRank;

  /// The panel the tipper last turned to, kept if the card still has it.
  final TipsPanel? rememberedPanel;

  /// Told when the tipper turns to another panel.
  final ValueChanged<TipsPanel> onPanelChanged;

  /// Whether the tipper's tip for this game is being saved.
  final bool saving;

  /// Submits a tip. Null on the stats tab, which only shows how the field
  /// tipped.
  final ValueChanged<GameResult>? onTip;

  /// Opens live scoring or the ladder for the game's teams.
  final VoidCallback onMatchup;

  /// Opens the list of games whose scores are interim.
  final VoidCallback onInterimScore;

  final GameStatsEntry? gameStatsEntry;
  final bool percentStatsLoading;

  @override
  Widget build(BuildContext context) {
    final data = tipsCardDisplayFor(
      game: gameTipViewModel.game,
      tip: gameTipViewModel.tip,
      saving: saving,
      ranks: (home: homeRank, away: awayRank),
      gameStatsEntry: gameStatsEntry,
      percentStatsLoading: percentStatsLoading,
    );
    final panels = percentStats
        ? const [TipsPanel.percentages]
        : tipsPanelsFor(
            data,
            tippingOpen: tippingIsOpen(gameTipViewModel.game.startTimeUTC),
          );
    final remembered = rememberedPanel;
    final active = remembered != null && panels.contains(remembered)
        ? remembered
        : panels.first;

    return AdaptiveTipsCard(
      data: data,
      layout: layout,
      percentStats: percentStats,
      activePanel: active,
      onPanelChanged: onPanelChanged,
      onTip: onTip,
      onMatchup: onMatchup,
      onInterimScore: onInterimScore,
    );
  }
}

/// Keeps the percentage request lifecycle the stats tab has always had, and
/// hands the loaded entry to the caller rather than rendering it.
class _PercentStatsRequest extends StatefulWidget {
  const _PercentStatsRequest({
    required this.gameTipViewModel,
    required this.statsViewModel,
    required this.gameStatsEntry,
    required this.builder,
  });

  final GameTipViewModel gameTipViewModel;
  final StatsViewModel? statsViewModel;
  final GameStatsEntry? gameStatsEntry;
  final Widget Function(GameStatsEntry? entry, bool loading) builder;

  @override
  State<_PercentStatsRequest> createState() => _PercentStatsRequestState();
}

class _PercentStatsRequestState extends State<_PercentStatsRequest> {
  @override
  void initState() {
    super.initState();
    _requestPercentStatsIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _PercentStatsRequest oldWidget) {
    super.didUpdateWidget(oldWidget);
    final gameChanged =
        oldWidget.gameTipViewModel.game.dbkey !=
        widget.gameTipViewModel.game.dbkey;
    final statsViewModelChanged =
        oldWidget.statsViewModel != widget.statsViewModel;
    if (gameChanged || statsViewModelChanged) {
      _requestPercentStatsIfNeeded();
    }
  }

  void _requestPercentStatsIfNeeded() {
    final statsViewModel = widget.statsViewModel;
    if (statsViewModel == null) {
      return;
    }
    if (widget.gameStatsEntry?.hasCompleteStats == true) {
      return;
    }
    statsViewModel.getGamesStatsEntry(widget.gameTipViewModel.game, false);
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.gameStatsEntry;
    final complete = entry?.hasCompleteStats == true;
    final loadState = widget.statsViewModel?.gameStatsLoadStateFor(
      widget.gameTipViewModel.game,
    );
    return widget.builder(
      complete ? entry : null,
      !complete && loadState == GameStatsLoadState.loading,
    );
  }
}
