import 'dart:async';

import 'package:daufootytipping/services/league_ladder_cache.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:daufootytipping/models/ladder_team.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/league_ladder.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/pages/user_home/league_ladder_parts.dart';
import 'package:daufootytipping/pages/user_home/user_home_team_games_history_page.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_card_adapter.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:flutter/foundation.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_under_controls_area.dart';
import 'package:daufootytipping/widgets/team_logo.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

class LeagueLadderPage extends StatefulWidget {
  final League league;
  final List<String>? teamDbKeysToDisplay; // Added optional parameter
  final String? customTitle; // Added optional parameter

  /// Hero tags to use for the given teams' logos, keyed by team dbkey. Set by
  /// a caller whose own logos are tagged differently -- a tips card tags its
  /// pair per game -- so the flight still pairs up. Teams not named here keep
  /// the ladder's own tag.
  final Map<String, String>? heroTags;

  const LeagueLadderPage({
    super.key,
    required this.league,
    this.teamDbKeysToDisplay, // Added to constructor
    this.customTitle, // Added to constructor
    this.heroTags,
  });

  @override
  State<LeagueLadderPage> createState() => _LeagueLadderPageState();
}

class _LeagueLadderPageState extends State<LeagueLadderPage> {
  LeagueLadder? _leagueLadder;
  bool _isLoading = true;
  String? _error;
  String? _emptyMessage;
  // The ladder arrives in rank order, so that is the sort the heading shows
  // from the start rather than leaving every column looking unsorted.
  int? _sortColumnIndex = 0;
  bool _sortAscending = true;
  String? _comparisonTeamNamesText;
  late final ValueListenable<int> _leagueLadderRevision;

  /// The display order. Sorting used to reorder the ladder's own list, which
  /// for the unfiltered view is the one held in the cache.
  List<LadderTeam> _sortedTeams = const [];
  List<Object?> _renderedValues = const [];
  List<AppRow> _rows = const [];

  List<String>? get _comparisonTeamKeys {
    final keys = widget.teamDbKeysToDisplay;
    return keys?.length == 2 ? keys : null;
  }

  bool get _isComparisonMode => _comparisonTeamKeys != null;

  @override
  void initState() {
    super.initState();
    _leagueLadderRevision = di<DAUCompsViewModel>().leagueLadderRevision;
    _leagueLadderRevision.addListener(_leagueLadderUpdated);
    unawaited(_fetchLadderData());
    unawaited(_loadComparisonTeamNames());
  }

  void _leagueLadderUpdated() {
    unawaited(_fetchLadderData());
  }

  @override
  void dispose() {
    _leagueLadderRevision.removeListener(_leagueLadderUpdated);
    super.dispose();
  }

  Future<void> _fetchLadderData() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
      _emptyMessage = null;
    });

    try {
      final dauCompsViewModel = di<DAUCompsViewModel>();
      // Check if selectedDAUComp is null, getOrCalculateLeagueLadder also handles this.
      if (dauCompsViewModel.selectedDAUComp == null) {
        // This check can be more specific or rely on getOrCalculateLeagueLadder's internal handling
        // For now, let's keep it similar to the proposed structure.
        throw Exception("No competition selected. Cannot calculate ladder.");
      }

      LeagueLadder? calculatedLadder = await dauCompsViewModel
          .getOrCalculateLeagueLadder(widget.league);
      final ladderAvailability = dauCompsViewModel.getLeagueLadderAvailability(
        widget.league,
      );

      // Create a new LeagueLadder instance if filtering is needed to avoid modifying the cached version.
      if ((calculatedLadder, widget.teamDbKeysToDisplay)
          case (final ladder?, final teamKeys?) when teamKeys.isNotEmpty) {
        // Make a deep copy of the teams list to avoid modifying the cached ladder directly
        List<LadderTeam> filteredTeams = List<LadderTeam>.of(ladder.teams);
        filteredTeams.retainWhere((team) => teamKeys.contains(team.dbkey));

        // Create a new LeagueLadder instance with the filtered teams
        // This ensures that the original cached ladder (with all teams and originalRanks) is not modified.
        _leagueLadder = LeagueLadder(
          league: ladder.league,
          teams: filteredTeams,
        );
      } else {
        _leagueLadder = calculatedLadder; // Use the ladder as is (either full or already null)
      }

      // Important: Check if mounted again before setState after async gap
      if (mounted) {
        setState(() {
          // _leagueLadder is already set above
          if (_leagueLadder == null &&
              ladderAvailability == LeagueLadderAvailability.insufficientData) {
            _emptyMessage = 'Standings will appear once Round 1 is complete.';
          } else {
            _emptyMessage = 'No ladder data available.';
          }
          _isLoading = false;
          _applySort();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadComparisonTeamNames() async {
    final comparisonTeamKeys = _comparisonTeamKeys;
    if (comparisonTeamKeys == null) {
      return;
    }

    try {
      final DAUCompsViewModel dauCompsViewModel = di<DAUCompsViewModel>();
      final gamesViewModel = dauCompsViewModel.gamesViewModel;
      if (gamesViewModel == null) {
        return;
      }

      await gamesViewModel.initialLoadComplete;
      await gamesViewModel.teamsViewModel.initialLoadComplete;

      final List<String> teamNames = <String>[];
      for (final String teamDbKey in comparisonTeamKeys) {
        final team = gamesViewModel.teamsViewModel.findTeam(teamDbKey);
        if (team != null) {
          teamNames.add(team.name);
        }
      }

      if (!mounted || teamNames.length != 2) {
        return;
      }

      setState(() {
        _comparisonTeamNamesText = '${teamNames[0]} v ${teamNames[1]}';
      });
    } catch (error) {
      // Fall back to ladder-derived names if team lookup is unavailable.
      debugPrint('Team lookup for the comparison failed: $error');
    }
  }

  String? _comparisonTeamNamesFromLadder() {
    final teamKeys = _comparisonTeamKeys;
    if (teamKeys == null || _leagueLadder == null) {
      return null;
    }

    final List<String> teamNames = <String>[];
    for (final String teamDbKey in teamKeys) {
      LadderTeam? matchingTeam;
      for (final LadderTeam team in _leagueLadder!.teams) {
        if (team.dbkey == teamDbKey) {
          matchingTeam = team;
          break;
        }
      }
      if (matchingTeam != null) {
        teamNames.add(matchingTeam.teamName);
      }
    }

    if (teamNames.length == 2) {
      return '${teamNames[0]} v ${teamNames[1]}';
    }

    if (_leagueLadder!.teams.length == 2) {
      return '${_leagueLadder!.teams[0].teamName} v ${_leagueLadder!.teams[1].teamName}';
    }

    return null;
  }

  String? _comparisonTeamNames() {
    return _comparisonTeamNamesText ?? _comparisonTeamNamesFromLadder();
  }

  void _onSort(int columnIndex, bool ascending) {
    setState(() {
      _sortColumnIndex = columnIndex;
      _sortAscending = ascending;
      _applySort();
    });
  }

  /// Rebuilds the display order from the ladder, leaving the ladder alone.
  void _applySort() {
    final List<LadderTeam> teams = List<LadderTeam>.of(
      _leagueLadder?.teams ?? const <LadderTeam>[],
    );
    final int? column = _sortColumnIndex;
    if (column != null) {
      teams.sort((a, b) {
        final int comparison = _compareTeams(column, a, b);
        return ascendingOrder(comparison);
      });
    }
    _sortedTeams = teams;
  }

  int ascendingOrder(int comparison) =>
      _sortAscending ? comparison : -comparison;

  int _compareTeams(int columnIndex, LadderTeam a, LadderTeam b) {
    switch (columnIndex) {
      case 0:
        // The ladder's own position, which the row has carried since
        // originalRank was added. This used to sort by points and fall back
        // to percentage, reconstructing the rank from the figures behind it.
        const int unranked = 1 << 30;
        return (a.originalRank ?? unranked).compareTo(
          b.originalRank ?? unranked,
        );
      case 1:
        return a.teamName.compareTo(b.teamName);
      case 2:
        return a.played.compareTo(b.played);
      case 3:
        return a.points.compareTo(b.points);
      case 4:
        return a.won.compareTo(b.won);
      case 5:
        return a.lost.compareTo(b.lost);
      case 6:
        return a.drawn.compareTo(b.drawn);
      case 7:
        return a.byes.compareTo(b.byes);
      case 8:
        return a.pointsFor.compareTo(b.pointsFor);
      case 9:
        return a.pointsAgainst.compareTo(b.pointsAgainst);
      case 10:
        return a.percentage.compareTo(b.percentage);
      default:
        return 0;
    }
  }

  /// Preserves list identity through resize and rebuild so AppTable reuses
  /// its measurements.
  List<AppRow> _tableRows(
    BuildContext context,
    LeagueLadder ladder,
    int? seasonYear,
  ) {
    final values = <Object?>[
      seasonYear,
      Theme.of(context).brightness,
      for (final team in _sortedTeams) ...[
        team.dbkey,
        team.teamName,
        team.originalRank,
        team.played,
        team.points,
        team.won,
        team.lost,
        team.drawn,
        team.byes,
        team.pointsFor,
        team.pointsAgainst,
        team.percentage,
      ],
    ];
    if (listEquals(_renderedValues, values)) return _rows;
    _renderedValues = values;
    _rows = [
      for (final team in _sortedTeams)
        _teamRow(context, ladder, team, seasonYear),
    ];
    return _rows;
  }

  AppRow _teamRow(
    BuildContext context,
    LeagueLadder ladder,
    LadderTeam ladderTeam,
    int? seasonYear,
  ) {
    final int? originalRank = ladderTeam.originalRank;
    final LeagueLadderHighlightBand highlightBand = originalRank == null
        ? LeagueLadderHighlightBand.none
        : ladder.highlightBandForRank(originalRank, seasonYear: seasonYear);
    final Team teamForHistory = Team(
      dbkey: ladderTeam.dbkey,
      name: ladderTeam.teamName,
      league: widget.league,
    );
    final String heroTag =
        widget.heroTags?[ladderTeam.dbkey] ?? teamHeroTag(ladderTeam.dbkey);

    return AppRow(
      key: ValueKey(ladderTeam.dbkey),
      colour: _rowHighlightColor(context, highlightBand) ?? Colors.transparent,
      onTap: () => Navigator.push(
        context,
        appPageRoute(
          (context) => TeamGamesHistoryPage(
            team: teamForHistory,
            league: widget.league,
            // Whatever this row flew in as, it flies out as.
            heroTag: heroTag,
          ),
        ),
      ),
      cells: [
        AppCell.text(originalRank?.toString() ?? '-'),
        AppCell.text(
          ladderTeam.teamName,
          leading: Hero(
            tag: heroTag,
            child: TeamLogo(
              teamDbKey: ladderTeam.dbkey,
              teamName: ladderTeam.teamName,
              size: 28,
            ),
          ),
          leadingSize: const Size(28, 28),
        ),
        AppCell.text(ladderTeam.played.toString()),
        AppCell.text(ladderTeam.points.toString()),
        AppCell.text(ladderTeam.won.toString()),
        AppCell.text(ladderTeam.lost.toString()),
        AppCell.text(ladderTeam.drawn.toString()),
        AppCell.text(ladderTeam.byes.toString()),
        AppCell.text(ladderTeam.pointsFor.toString()),
        AppCell.text(ladderTeam.pointsAgainst.toString()),
        AppCell.text(ladderTeam.percentage.toStringAsFixed(2)),
        AppCell.navigation(color: Colors.grey),
      ],
    );
  }

  /// The season on the subtitle. The configured season where the fixtures
  /// name one, otherwise the year in the competition's own name -- which is
  /// what the banner reads. Not the current year: a comparison opened on a
  /// past competition belongs to that one's season.
  String? _comparisonSubtitle(String? teamNames) {
    if (teamNames == null) return null;
    final comp = di<DAUCompsViewModel>().selectedDAUComp;
    final int? year =
        comp?.configuredSeasonYear() ??
        int.tryParse(
          RegExp(r'\d{4}').firstMatch(comp?.name ?? '')?.group(0) ?? '',
        );
    return year == null ? teamNames : '$teamNames in $year';
  }

  int? _configuredSeasonYear() =>
      di<DAUCompsViewModel>().selectedDAUComp?.configuredSeasonYear();

  String _ladderColourExplanation(int? seasonYear) {
    if (widget.league == League.afl &&
        seasonYear != null &&
        seasonYear >= 2026) {
      return "Tap column headers to sort. Tap a row to see the team's game history. Colour shading indicates the Top 6 and wild card positions 7-10.";
    }
    return "Tap column headers to sort. Tap a row to see the team's game history. Colour shading indicates the top 8 teams.";
  }

  Color? _rowHighlightColor(
    BuildContext context,
    LeagueLadderHighlightBand highlightBand,
  ) {
    if (highlightBand == LeagueLadderHighlightBand.none) {
      return null;
    }

    final bool isDarkMode = Theme.of(context).brightness == Brightness.dark;

    if (widget.league == League.nrl) {
      return widget.league.rowShading(isDarkMode: isDarkMode);
    }

    if (widget.league == League.afl) {
      switch (highlightBand) {
        case LeagueLadderHighlightBand.finals:
          return widget.league.rowShading(isDarkMode: isDarkMode);
        case LeagueLadderHighlightBand.wildcard:
          return isDarkMode ? const Color(0xFF452626) : Colors.red[50];
        case LeagueLadderHighlightBand.none:
          return null;
      }
    }

    return null;
  }

  @override
  Widget build(BuildContext context) {
    final int? seasonYear = _configuredSeasonYear();
    final LeagueLadder? ladder = _leagueLadder;
    final int? sortColumn = _sortColumnIndex;
    final bool showsTeams =
        !_isLoading && _error == null && (ladder?.teams.isNotEmpty ?? false);
    final Widget table = Padding(
      padding: const EdgeInsets.all(5.0),
      child: LeagueLadderTableBody(
        isLoading: _isLoading,
        error: _error,
        emptyMessage: _emptyMessage,
        rows: ladder != null && showsTeams
            ? _tableRows(context, ladder, seasonYear)
            : null,
        sort: sortColumn == null
            ? null
            : AppSort(column: sortColumn, ascending: _sortAscending),
        onSort: _onSort,
        // The comparison stacks the ladder above the historical matchups on a
        // page that scrolls as a whole, so the table is only as tall as its
        // rows.
        fitToRows: _isComparisonMode,
        league: widget.league,
      ),
    );
    final bool filtered = widget.teamDbKeysToDisplay?.isNotEmpty ?? false;
    final Widget heading = LeagueLadderHeading(
      league: widget.league,
      comparison: _isComparisonMode,
      subtitle: _isComparisonMode
          ? _comparisonSubtitle(_comparisonTeamNames())
          : null,
      description: filtered
          ? 'Tap a team for its full game history. Tap column headings to sort.'
          : _ladderColourExplanation(seasonYear),
    );

    return Scaffold(
      // Both views scroll under the floating controls, as the other table
      // pages do, and run on to the bottom of the display.
      body: AppUnderControlsArea(
        child: _isComparisonMode
            ? LeagueLadderComparison(
                league: widget.league,
                teamDbKeys: widget.teamDbKeysToDisplay ?? const <String>[],
                rows: _rows,
                heading: heading,
                table: table,
              )
            // The whole ladder: one table, filling the page, as every other
            // table page does.
            : AppTableFrame(
                columns: leagueLadderColumns,
                rows: _rows,
                frozenLeading: leagueLadderFrozenLeading,
                heading: heading,
                table: table,
              ),
      ),
    );
  }
}
