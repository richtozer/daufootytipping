import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/foundation.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/pages/user_home/user_home_avatar.dart';
import 'package:daufootytipping/widgets/app_under_controls_area.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

typedef _Entry = MapEntry<Tipper, RoundStats>;

class RoundMissingTipsStats extends StatefulWidget {
  //constructor
  const RoundMissingTipsStats(this.roundNumberToDisplay, {super.key});

  final int roundNumberToDisplay;

  @override
  State<RoundMissingTipsStats> createState() => _RoundMissingTipsStatsState();
}

class _RoundMissingTipsStatsState extends State<RoundMissingTipsStats> {
  late StatsViewModel statsViewModel;
  Map<Tipper, RoundStats> roundLeaderboard = {};

  bool isAscending = false; // Default to descending
  int sortColumnIndex = 1;

  static const columns = [
    AppColumn.text('Name', sortable: true),
    AppColumn.numeric('Tips needed', sortable: true),
    AppColumn.numeric('NRL', sortable: true, headingGroup: 'league'),
    AppColumn.numeric('AFL', sortable: true, headingGroup: 'league'),
  ];
  List<Object?> _renderedValues = const [];
  List<AppRow> _rows = const [];

  List<AppRow> _tableRows(BuildContext context) {
    final selected = di<TippersViewModel>().selectedTipper;
    final highlight = appSelectionColor(context);
    final entries = roundLeaderboard.entries
        .where((entry) => _tipsNeeded(entry.value) > 0)
        .toList();
    final values = <Object?>[
      selected,
      highlight,
      widget.roundNumberToDisplay,
      for (final entry in entries) ...[
        entry.key,
        entry.key.name,
        entry.key.photoURL,
        entry.value.nrlTipsOutstanding,
        entry.value.aflTipsOutstanding,
      ],
    ];
    if (listEquals(_renderedValues, values)) return _rows;
    _renderedValues = values;
    _rows = [
      for (final entry in entries)
        AppRow(
          key: ValueKey(entry.key.dbkey),
          colour: entry.key == selected ? highlight : Colors.transparent,
          cells: [
            AppCell.text(
              entry.key.name,
              leading: TipperAvatar(
                tipperKey: entry.key.dbkey,
                name: entry.key.name,
                photoUrl: entry.key.photoURL,
                radius: 15,
                round: widget.roundNumberToDisplay,
              ),
              leadingSize: const Size(30, 30),
            ),
            AppCell.text(_tipsNeeded(entry.value).toString()),
            AppCell.text(entry.value.nrlTipsOutstanding.toString()),
            AppCell.text(entry.value.aflTipsOutstanding.toString()),
          ],
        ),
    ];
    return _rows;
  }

  @override
  void initState() {
    super.initState();

    statsViewModel = di<StatsViewModel>();
    sortColumnIndex = 1;
    isAscending = false;
    statsViewModel.addListener(_handleStatsChanged);
    _refreshLeaderboard();
  }

  @override
  void didUpdateWidget(covariant RoundMissingTipsStats oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.roundNumberToDisplay != widget.roundNumberToDisplay) {
      _refreshLeaderboard();
    }
  }

  @override
  void dispose() {
    statsViewModel.removeListener(_handleStatsChanged);
    super.dispose();
  }

  void _handleStatsChanged() {
    if (!mounted) return;
    setState(_refreshLeaderboard);
  }

  void _refreshLeaderboard() {
    roundLeaderboard = statsViewModel.getRoundLeaderBoard(
      widget.roundNumberToDisplay,
    );
    _sortLeaderboard(sortColumnIndex, isAscending);
  }

  @override
  Widget build(BuildContext context) {
    final name = 'Round ${widget.roundNumberToDisplay} - missing tips';
    final rows = _tableRows(context);
    final outstanding = roundLeaderboard.values.fold<int>(
      0,
      (total, tips) => total + _tipsNeeded(tips),
    );
    final heading = AppTableHeading(
      leading: const Hero(
        tag: 'magnifyingGlass',
        child: Icon(Icons.search, size: 50),
      ),
      title: name,
      // A tipper's round has stats once they tip in it, so a round with none
      // has not been tipped by anyone yet.
      description: roundLeaderboard.isEmpty
          ? 'No one has tipped round ${widget.roundNumberToDisplay} yet.'
          : rows.isEmpty
          ? 'No missing tips: everyone has tipped every game in round ${widget.roundNumberToDisplay}.'
          : 'Total of $outstanding tips outstanding across all tippers. Tap column headings to sort.',
    );
    return Scaffold(
      body: AppUnderControlsArea(
        // With nothing outstanding there is nothing to tabulate, so the page
        // is just its heading.
        child: rows.isEmpty
            ? Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: kFormContentWidth,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: heading,
                  ),
                ),
              )
            : AppTableFrame(
                columns: columns,
                rows: rows,
                frozenLeading: 1,
                heading: heading,
                table: Padding(
                  padding: const EdgeInsets.all(5.0),
                  child: AppTable(
                    columns: columns,
                    rows: rows,
                    frozenLeading: 1,
                    sort: AppSort(
                      column: sortColumnIndex,
                      ascending: isAscending,
                    ),
                    onSort: onSort,
                  ),
                ),
              ),
      ),
    );
  }

  /// The tips [stats]'s tipper still has to make in the round.
  static int _tipsNeeded(RoundStats stats) =>
      stats.nrlTipsOutstanding + stats.aflTipsOutstanding;

  /// What each column sorts by, in column order. Ties stay in the order
  /// they were.
  static final List<Comparable<Object> Function(_Entry)> _sortKeys = [
    (entry) => entry.key.name.toLowerCase(),
    (entry) => _tipsNeeded(entry.value),
    (entry) => entry.value.nrlTipsOutstanding,
    (entry) => entry.value.aflTipsOutstanding,
  ];

  void _sortLeaderboard(int columnIndex, bool ascending) {
    if (columnIndex < 0 || columnIndex >= _sortKeys.length) return;
    final key = _sortKeys[columnIndex];
    roundLeaderboard = Map.fromEntries(
      roundLeaderboard.entries.toList()..sort(
        (a, b) =>
            ascending ? key(a).compareTo(key(b)) : key(b).compareTo(key(a)),
      ),
    );
  }

  void onSort(int columnIndex, bool ascending) {
    _sortLeaderboard(columnIndex, ascending);
    setState(() {
      sortColumnIndex = columnIndex;
      isAscending = ascending;
    });
  }
}
