import 'dart:async';

import 'package:daufootytipping/services/tipping_deadline.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/foundation.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/widgets/live_scores_warning_card.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:daufootytipping/pages/user_home/user_home_avatar.dart';
import 'package:daufootytipping/widgets/app_under_controls_area.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:watch_it/watch_it.dart';

class StatRoundGameScoresForTipper extends StatefulWidget {
  const StatRoundGameScoresForTipper(
    this.statsTipper,
    this.roundNumberToDisplay, {
    super.key,
    this.createTipsViewModel,
  });

  /// The page owns and disposes the returned model; defaults to Firebase-backed tips.
  final TipsViewModel Function(DAUComp comp, Tipper tipper)?
  createTipsViewModel;
  final Tipper statsTipper;
  final int roundNumberToDisplay;

  @override
  State<StatRoundGameScoresForTipper> createState() =>
      _StatRoundGameScoresForTipperState();
}

class _StatRoundGameScoresForTipperState
    extends State<StatRoundGameScoresForTipper> {
  late DAUCompsViewModel dauCompsViewModel;
  TipsViewModel? allTipsViewModel;
  String? _allTipsViewModelCompDbKey;
  Map<League, List<Game>> games = {
    League.nrl: const <Game>[],
    League.afl: const <Game>[],
  };
  final Map<String, Tip?> _tipsByGameKey = {};
  // Leagues with games this round, started or not. Games still open for
  // tipping are left out of the table, as another tipper's tips stay hidden
  // until kickoff, so an empty league may only be waiting for its first game.
  Set<League> _leaguesWithGames = {};

  static const columns = [
    AppColumn.text('Teams / Scores'),
    AppColumn.text('Result'),
    AppColumn.text('Tip'),
    AppColumn.numeric('Points', headingGroup: 'points'),
    AppColumn.numeric('Max Points', headingGroup: 'points'),
  ];
  List<Object?> _renderedValues = const [];
  List<AppRow> _rows = const [];

  List<AppRow> _tableRows(BuildContext context) {
    final titleStyle = Theme.of(context).textTheme.titleLarge;
    final values = <Object?>[
      titleStyle,
      ..._leaguesWithGames,
      for (final league in [League.nrl, League.afl])
        for (final game in games[league] ?? <Game>[]) ...[
          game.dbkey,
          league,
          game.homeTeam.name,
          game.awayTeam.name,
          game.scoring?.homeTeamScore,
          game.scoring?.awayTeamScore,
          game.scoring?.getGameResultCalculated(league),
          _tipsByGameKey[game.dbkey]?.tip,
          _tipsByGameKey[game.dbkey]?.getTipPointsCalculated(),
          _tipsByGameKey[game.dbkey]?.getMaxPointsCalculated(),
        ],
    ];
    if (listEquals(_renderedValues, values)) return _rows;
    _renderedValues = values;
    _rows = [
      for (final league in [League.nrl, League.afl]) ...[
        AppRow(
          key: ValueKey(league),
          cells: [
            AppCell.text(
              league.name.toUpperCase(),
              style: titleStyle,
              leading: SvgPicture.asset(league.logo, width: 20, height: 20),
              leadingSize: const Size(20, 20),
            ),
            for (var i = 1; i < columns.length; i++) const AppCell.text(''),
          ],
        ),
        if (games[league]?.isEmpty ?? true)
          AppRow(
            key: ValueKey('${league.name}-no-games'),
            cells: [
              AppCell.text(
                _leaguesWithGames.contains(league)
                    ? 'Games show here once they kick off'
                    : 'No games this round',
                style: const TextStyle(fontStyle: FontStyle.italic),
              ),
              for (var i = 1; i < columns.length; i++) const AppCell.text(''),
            ],
          ),
        for (final game in games[league] ?? <Game>[]) _gameRow(game),
      ],
    ];
    return _rows;
  }

  AppRow _gameRow(Game game) {
    final tip = _tipsByGameKey[game.dbkey];
    final result = game.scoring?.getGameResultCalculated(game.league);
    // The league's own wording only; the enum name it came from added a
    // parenthesised letter that said the same thing twice.
    String label(GameResult value) =>
        game.league == League.afl ? value.afl : value.nrl;
    return AppRow(
      key: ValueKey(game.dbkey),
      cells: [
        AppCell.text(
          '${game.homeTeam.name} v ${game.awayTeam.name}\n'
          '${game.scoring?.homeTeamScore ?? ''} - ${game.scoring?.awayTeamScore ?? ''}',
          maxLines: 2,
        ),
        AppCell.text(result == null ? '-' : label(result)),
        AppCell.text(tip == null ? 'loading..' : label(tip.tip)),
        AppCell.text(tip?.getTipPointsCalculated().toString() ?? 'loading..'),
        AppCell.text(tip?.getMaxPointsCalculated().toString() ?? 'loading..'),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    dauCompsViewModel = di<DAUCompsViewModel>();
    dauCompsViewModel.addListener(_refreshTableData);
    unawaited(_refreshTableData());
  }

  @override
  void dispose() {
    _tipDeadlineRefresh?.cancel();
    dauCompsViewModel.removeListener(_refreshTableData);
    allTipsViewModel?.removeListener(_refreshTableData);
    allTipsViewModel?.dispose();
    super.dispose();
  }

  void _ensureTipsViewModelForComp(DAUComp selectedComp) {
    if (_allTipsViewModelCompDbKey == selectedComp.dbkey &&
        allTipsViewModel != null) {
      return;
    }

    allTipsViewModel?.removeListener(_refreshTableData);
    allTipsViewModel?.dispose();

    final tipsViewModel =
        widget.createTipsViewModel?.call(selectedComp, widget.statsTipper) ??
        TipsViewModel.forTipperGames(
          di<TippersViewModel>(),
          selectedComp,
          dauCompsViewModel.gamesViewModel ??
              (throw StateError('Games are not loaded')),
          widget.statsTipper,
        );
    allTipsViewModel = tipsViewModel;
    _allTipsViewModelCompDbKey = selectedComp.dbkey;
    tipsViewModel.addListener(_refreshTableData);
  }

  Timer? _tipDeadlineRefresh;

  Future<void> _refreshTableData() async {
    final selectedComp = dauCompsViewModel.selectedDAUComp;
    final gamesViewModel = dauCompsViewModel.gamesViewModel;
    if (!mounted || selectedComp == null || gamesViewModel == null) {
      return;
    }

    _ensureTipsViewModelForComp(selectedComp);
    final localTipsViewModel = allTipsViewModel;
    if (localTipsViewModel == null) {
      return;
    }

    final roundToDisplay =
        selectedComp.daurounds[widget.roundNumberToDisplay - 1];

    final groupedGames = dauCompsViewModel.groupGamesIntoLeagues(
      roundToDisplay,
    );
    final filteredGames = <League, List<Game>>{
      League.nrl: List<Game>.of(groupedGames[League.nrl] ?? const <Game>[]),
      League.afl: List<Game>.of(groupedGames[League.afl] ?? const <Game>[]),
    };

    final now = tippingNow();
    _scheduleDeadlineRefresh(
      filteredGames.values.expand((games) => games),
      now,
    );
    filteredGames.forEach((league, gameList) {
      gameList.retainWhere(
        (game) => !tippingIsOpen(game.startTimeUTC, now: now),
      );
    });

    // Another tipper's tips can only be read one started game at a time.
    await localTipsViewModel.watchGames(filteredGames.values.expand((g) => g));
    await localTipsViewModel.initialLoadCompleted;
    if (!mounted ||
        selectedComp.dbkey != dauCompsViewModel.selectedDAUComp?.dbkey ||
        localTipsViewModel != allTipsViewModel) {
      return;
    }

    final tipsByGameKey = await _findTips(localTipsViewModel, filteredGames);
    if (!mounted) {
      return;
    }

    setState(() {
      _leaguesWithGames = {
        for (final MapEntry(key: league, value: leagueGames)
            in groupedGames.entries)
          if (leagueGames.isNotEmpty) league,
      };
      games = filteredGames;
      _tipsByGameKey
        ..clear()
        ..addAll(tipsByGameKey);
    });
  }

  /// Revisits the screen at the next tipping deadline among [games], even if
  /// no score changes, so a game shows once its tips can be read.
  void _scheduleDeadlineRefresh(Iterable<Game> games, DateTime now) {
    _tipDeadlineRefresh?.cancel();
    final deadlines =
        games
            .map((game) => tippingDeadline(game.startTimeUTC))
            .where((deadline) => deadline.isAfter(now))
            .toList()
          ..sort();
    if (deadlines.isEmpty) return;
    _tipDeadlineRefresh = Timer(
      deadlines.first.difference(now),
      _refreshTableData,
    );
  }

  /// The shown tipper's tip in each of [games], by game key, asked for one
  /// game at a time.
  Future<Map<String, Tip?>> _findTips(
    TipsViewModel tipsViewModel,
    Map<League, List<Game>> games,
  ) async {
    final tipsByGameKey = <String, Tip?>{};
    for (final leagueGames in games.values) {
      for (final game in leagueGames) {
        tipsByGameKey[game.dbkey] = await tipsViewModel.findTip(
          game,
          widget.statsTipper,
        );
      }
    }
    return tipsByGameKey;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _tableRows(context);
    return Scaffold(
      body: AppUnderControlsArea(
        child: AppTableFrame(
          columns: columns,
          rows: rows,
          frozenLeading: 1,
          banner: LiveScoresWarningCard(),
          heading: AppTableHeading(
            leading: TipperAvatar(
              tipperKey: widget.statsTipper.dbkey,
              name: widget.statsTipper.name,
              photoUrl: widget.statsTipper.photoURL,
              radius: 30,
              round: widget.roundNumberToDisplay,
            ),
            title: 'Round ${widget.roundNumberToDisplay} Games',
            subtitle: widget.statsTipper.name,
          ),
          table: Padding(
            padding: const EdgeInsets.all(5.0),
            child: AppTable(columns: columns, rows: rows, frozenLeading: 1),
          ),
        ),
      ),
    );
  }
}
