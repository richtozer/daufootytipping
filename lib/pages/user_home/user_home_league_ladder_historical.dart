import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/foundation.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/gametip_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/widgets/team_logo.dart';
import 'package:watch_it/watch_it.dart';

class LeagueLadderHistoricalMatchups extends StatefulWidget {
  final League league;
  final List<String> teamDbKeys;

  const LeagueLadderHistoricalMatchups({
    super.key,
    required this.league,
    required this.teamDbKeys,
  });

  @override
  State<LeagueLadderHistoricalMatchups> createState() =>
      _LeagueLadderHistoricalMatchupsState();
}

class _LeagueLadderHistoricalMatchupsState
    extends State<LeagueLadderHistoricalMatchups> {
  List<HistoricalMatchupUIData>? _historicalMatchups;
  bool _isLoadingHistoricalData = false;
  String? _historicalDataError;
  // Arrives newest first, which is Date descending; say so in the heading,
  // and sort on load so the heading is telling the truth.
  int? _historicalSortColumnIndex = 0;
  bool _historicalSortAscending = false;

  static const columns = [
    AppColumn.text('Date', sortable: true, descendingFirst: true),
    AppColumn.text('Your Tip', sortable: true),
    AppColumn.text('Winner', sortable: true),
    AppColumn.numeric('Score', sortable: true),
  ];
  List<Object?> _renderedValues = const [];
  List<AppRow> _rows = const [];

  List<AppRow> _tableRows(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final matchups = _historicalMatchups ?? <HistoricalMatchupUIData>[];
    final values = <Object?>[
      isDarkMode,
      for (final matchup in matchups) ...[
        matchup.month,
        matchup.year,
        matchup.isCurrentYear,
        matchup.winType,
        matchup.userTipTeamName,
        matchup.winningTeamName,
        matchup.pastGame.scoring?.homeTeamScore,
        matchup.pastGame.scoring?.awayTeamScore,
        matchup.pastGame.homeTeam.dbkey,
        matchup.pastGame.awayTeam.dbkey,
      ],
    ];
    if (listEquals(_renderedValues, values)) return _rows;
    _renderedValues = values;
    // The shading the ladder and the game history use to mark what matters: here,
    // a game the tipper called correctly.
    final correctColour = widget.league.rowShading(isDarkMode: isDarkMode);
    _rows = [
      for (final matchup in matchups)
        AppRow(
          colour: _tippedCorrectly(matchup) ? correctColour : null,
          cells: [
            AppCell.text(
              matchup.isCurrentYear
                  ? matchup.month
                  : '${matchup.month} ${matchup.year}',
            ),
            _tipCell(matchup),
            _winnerCell(matchup),
            AppCell.text(
              '${matchup.pastGame.scoring?.homeTeamScore ?? '-'} - '
              '${matchup.pastGame.scoring?.awayTeamScore ?? '-'}',
            ),
          ],
        ),
    ];
    return _rows;
  }

  bool _tippedCorrectly(HistoricalMatchupUIData matchup) =>
      matchup.userTipTeamName.isNotEmpty &&
      matchup.userTipTeamName == matchup.winningTeamName;

  AppCell _tipCell(HistoricalMatchupUIData matchup) {
    if (matchup.userTipTeamName.isEmpty) {
      return const AppCell.text(
        'N/A',
        style: TextStyle(color: Colors.grey, fontStyle: FontStyle.italic),
      );
    }
    return AppCell.text(
      matchup.userTipTeamName,
      semanticLabel:
          '${matchup.userTipTeamName}, ${_tippedCorrectly(matchup) ? 'correct' : 'incorrect'} tip',
    );
  }

  AppCell _winnerCell(HistoricalMatchupUIData matchup) {
    final home = matchup.winType == 'Home';
    final hasWinner = home || matchup.winType == 'Away';
    final label = home ? 'Home' : 'Away';
    return AppCell.text(
      matchup.winningTeamName,
      style: TextStyle(
        fontWeight: matchup.winType == 'Draw'
            ? FontWeight.normal
            : FontWeight.w500,
      ),
      semanticLabel: hasWinner
          ? '$label, ${matchup.winningTeamName}'
          : matchup.winningTeamName,
      leadingSize: hasWinner ? const Size(20, 20) : Size.zero,
      leading: hasWinner
          ? _buildTeamLogo(
              home ? matchup.pastGame.homeTeam : matchup.pastGame.awayTeam,
            )
          : null,
    );
  }

  @override
  void initState() {
    super.initState();
    unawaited(_fetchHistoricalMatchups());
  }

  Future<void> _fetchHistoricalMatchups() async {
    if (!mounted) return;

    setState(() {
      _isLoadingHistoricalData = true;
      _historicalDataError = null;
    });

    try {
      if (widget.teamDbKeys.length != 2) {
        throw Exception('Two teams required for historical matchups');
      }

      final DAUCompsViewModel dauCompsViewModel = di<DAUCompsViewModel>();
      if (dauCompsViewModel.selectedDAUComp == null) {
        throw Exception('No competition selected');
      }

      final gamesViewModel = dauCompsViewModel.gamesViewModel;
      if (gamesViewModel == null) {
        throw Exception('Games view model not available');
      }

      await gamesViewModel.initialLoadComplete;
      await gamesViewModel.teamsViewModel.initialLoadComplete;

      final team1 = gamesViewModel.teamsViewModel.findTeam(
        widget.teamDbKeys[0],
      );
      final team2 = gamesViewModel.teamsViewModel.findTeam(
        widget.teamDbKeys[1],
      );

      if (team1 == null || team2 == null) {
        throw Exception('Could not find teams for comparison');
      }

      final historicalGames = await gamesViewModel.getCompleteMatchupHistory(
        team1,
        team2,
        widget.league,
      );

      final List<HistoricalMatchupUIData> displayData =
          <HistoricalMatchupUIData>[];
      for (final game in historicalGames) {
        final String gameYear = game.startTimeUTC.year.toString();
        final String gameMonth = _getMonthAbbreviation(game.startTimeUTC.month);
        final bool isCurrentYear =
            game.startTimeUTC.year == DateTime.now().year;

        final winner = matchupWinner(game);
        final allTips = dauCompsViewModel.selectedTipperTipsViewModel;
        final userTipTeamName = allTips == null
            ? ''
            : await _tippedTeamNameFor(
                game,
                allTips,
                dauCompsViewModel.daucomps,
              );

        displayData.add(
          HistoricalMatchupUIData(
            year: gameYear,
            month: gameMonth,
            winningTeamName: winner.name,
            winType: winner.type,
            userTipTeamName: userTipTeamName,
            isCurrentYear: isCurrentYear,
            pastGame: game,
            location: game.location,
          ),
        );
      }

      if (mounted) {
        setState(() {
          _historicalMatchups = displayData;
          _applyHistoricalSort();
          _isLoadingHistoricalData = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _historicalDataError = e.toString();
          _isLoadingHistoricalData = false;
        });
      }
    }
  }

  /// The team the selected tipper backed on [game], found in whichever of
  /// [comps] it was played; empty when there is no tip or it cannot be read.
  Future<String> _tippedTeamNameFor(
    Game game,
    TipsViewModel allTips,
    List<DAUComp> comps,
  ) async {
    try {
      final TippersViewModel tippersViewModel = di<TippersViewModel>();
      await allTips.initialLoadCompleted;
      final tip = await allTips.findTipAcrossCompetitions(
        game,
        tippersViewModel.selectedTipper,
        comps,
      );
      return tippedTeamName(game, tip);
    } catch (e) {
      log('Failed to get tip for game ${game.dbkey}: $e');
      return '';
    }
  }

  String _getMonthAbbreviation(int month) {
    const List<String> months = <String>[
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return months[month - 1];
  }

  void _onHistoricalSort(int columnIndex, bool ascending) {
    if (_historicalMatchups == null || _historicalMatchups!.isEmpty) return;

    setState(() {
      _historicalSortColumnIndex = columnIndex;
      _historicalSortAscending = ascending;
      _applyHistoricalSort();
    });
  }

  /// Puts the rows in the order the heading claims they are in, rather than
  /// trusting whatever order they arrived in to match.
  void _applyHistoricalSort() {
    final int? columnIndex = _historicalSortColumnIndex;
    final List<HistoricalMatchupUIData>? matchups = _historicalMatchups;
    if (columnIndex == null || matchups == null) return;
    final bool ascending = _historicalSortAscending;
    matchups.sort((a, b) {
      int compareResult = 0;
      switch (columnIndex) {
        case 0:
          compareResult = a.pastGame.startTimeUTC.compareTo(
            b.pastGame.startTimeUTC,
          );
          break;
        case 1:
          compareResult = a.userTipTeamName.compareTo(b.userTipTeamName);
          break;
        case 2:
          compareResult = a.winningTeamName.compareTo(b.winningTeamName);
          break;
        case 3:
          final int aTotal =
              (a.pastGame.scoring?.homeTeamScore ?? 0) +
              (a.pastGame.scoring?.awayTeamScore ?? 0);
          final int bTotal =
              (b.pastGame.scoring?.homeTeamScore ?? 0) +
              (b.pastGame.scoring?.awayTeamScore ?? 0);
          compareResult = aTotal.compareTo(bTotal);
          break;
      }
      return ascending ? compareResult : -compareResult;
    });
  }

  Widget _buildTeamLogo(Team team) =>
      TeamLogo(teamDbKey: team.dbkey, teamName: team.name, size: 20);

  @override
  Widget build(BuildContext context) {
    return AppTableFrame(
      // A section of the comparison page, not the page itself: it keeps its
      // heading beside its own table rather than borrowing the one above.
      fill: false,
      columns: columns,
      rows: _tableRows(context),
      frozenLeading: 1,
      heading: const AppTableHeading(
        leading: Icon(Icons.history, size: 50),
        title: 'Historical Matchups',
        description: 'Recent head-to-head history between these teams. Includes your tipping history (where available). Shaded rows mark games you tipped correctly. Tap column headings to sort.',
      ),
      table: _matchupsTable(context),
    );
  }

  Widget _matchupsTable(BuildContext context) {
    if (_isLoadingHistoricalData) {
      return const Padding(
        padding: EdgeInsets.all(32.0),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final String? error = _historicalDataError;
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.all(16.0),
        child: Center(
          child: Column(
            children: [
              Text(
                'Error loading historical data: $error',
                style: const TextStyle(color: Colors.red),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              ElevatedButton(
                onPressed: _fetchHistoricalMatchups,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    final matchups = _historicalMatchups;
    if (matchups == null || matchups.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(32.0),
        child: Center(
          child: Text(
            'No historical matchups found between these teams.',
            style: TextStyle(fontSize: 16),
          ),
        ),
      );
    }
    final int? sortColumn = _historicalSortColumnIndex;
    return Padding(
      padding: const EdgeInsets.all(5.0),
      child: AppTable(
        columns: columns,
        rows: _tableRows(context),
        frozenLeading: 1,
        sort: sortColumn == null
            ? null
            : AppSort(column: sortColumn, ascending: _historicalSortAscending),
        onSort: _onHistoricalSort,
        fitToRows: true,
        // The AFL ladder keeps the AFL red; other tables take the nav green.
        scrollbarColour: widget.league == League.afl ? League.afl.colour : null,
      ),
    );
  }
}

/// Who won [game]: the winning team's name and 'Home' or 'Away', 'Draw' for
/// both on a draw, or 'Unknown' for both while the score is not in.
({String name, String type}) matchupWinner(Game game) {
  if (game.scoring case Scoring(
    homeTeamScore: final homeScore?,
    awayTeamScore: final awayScore?,
  )) {
    if (homeScore > awayScore) {
      return (name: game.homeTeam.name, type: 'Home');
    }
    if (awayScore > homeScore) {
      return (name: game.awayTeam.name, type: 'Away');
    }
    return (name: 'Draw', type: 'Draw');
  }
  return (name: 'Unknown', type: 'Unknown');
}

/// The team [tip] backed on [game], 'Draw' for a draw, or empty when there is
/// no tip or only the default one.
String tippedTeamName(Game game, Tip? tip) {
  if (tip == null || tip.isDefaultTip()) {
    return '';
  }
  return switch (tip.tip) {
    GameResult.a || GameResult.b => game.homeTeam.name,
    GameResult.d || GameResult.e => game.awayTeam.name,
    GameResult.c => 'Draw',
    GameResult.z => '',
  };
}
