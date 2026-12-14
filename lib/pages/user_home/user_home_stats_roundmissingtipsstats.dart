import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/foundation.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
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
  /// Passes on every stats change, and swaps in a new stats view model when
  /// the comp changes, so the table always reads the current one.
  final DAUCompsViewModel _dauCompsViewModel = di<DAUCompsViewModel>();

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

  List<AppRow> _tableRows(BuildContext context, List<_Entry> leaderboard) {
    final selected = di<TippersViewModel>().selectedTipper;
    final highlight = appSelectionColor(context);
    final entries = leaderboard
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
  Widget build(BuildContext context) {
    return Scaffold(
      body: AppUnderControlsArea(
        child: ListenableBuilder(
          listenable: _dauCompsViewModel,
          builder: (context, _) {
            final leaderboard = _sortedLeaderboard();
            final rows = _tableRows(context, leaderboard);
            final heading = AppTableHeading(
              leading: const Hero(
                tag: 'magnifyingGlass',
                child: Icon(Icons.search, size: 50),
              ),
              title: 'Round ${widget.roundNumberToDisplay} - missing tips',
              description: _description(leaderboard),
            );
            // With nothing outstanding there is nothing to tabulate, so the
            // page is just its heading.
            return rows.isEmpty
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
                  );
          },
        ),
      ),
    );
  }

  /// What the heading says about the tips [leaderboard] still needs.
  String _description(List<_Entry> leaderboard) {
    final round = widget.roundNumberToDisplay;
    final outstanding = leaderboard.fold<int>(
      0,
      (total, entry) => total + _tipsNeeded(entry.value),
    );
    // A tipper's round has stats once they tip in it, so a round with none
    // has not been tipped by anyone yet.
    if (leaderboard.isEmpty) return 'No one has tipped round $round yet.';
    if (outstanding == 0) {
      return 'No missing tips: everyone has tipped every game in round $round.';
    }
    return 'Total of $outstanding tips outstanding across all tippers. Tap column headings to sort.';
  }

  /// The tips [stats]'s tipper still has to make in the round.
  static int _tipsNeeded(RoundStats stats) =>
      stats.nrlTipsOutstanding + stats.aflTipsOutstanding;

  /// What each column sorts by, in column order.
  static final List<Comparable<Object> Function(_Entry)> _sortKeys = [
    (entry) => entry.key.name.toLowerCase(),
    (entry) => _tipsNeeded(entry.value),
    (entry) => entry.value.nrlTipsOutstanding,
    (entry) => entry.value.aflTipsOutstanding,
  ];

  /// The round's tippers in the order the chosen column sorts them. Ties go
  /// by name from A to Z, so tied tippers keep their places as tips come in.
  List<_Entry> _sortedLeaderboard() {
    final stats = _dauCompsViewModel.statsViewModel;
    if (stats == null) return const [];
    final key = _sortKeys[sortColumnIndex];
    final byName = _sortKeys.first;
    return stats
        .getRoundLeaderBoard(widget.roundNumberToDisplay)
        .entries
        .toList()
      ..sort((a, b) {
        final order = isAscending
            ? key(a).compareTo(key(b))
            : key(b).compareTo(key(a));
        return order != 0 ? order : byName(a).compareTo(byName(b));
      });
  }

  void onSort(int columnIndex, bool ascending) {
    if (columnIndex < 0 || columnIndex >= _sortKeys.length) return;
    setState(() {
      sortColumnIndex = columnIndex;
      isAscending = ascending;
    });
  }
}
