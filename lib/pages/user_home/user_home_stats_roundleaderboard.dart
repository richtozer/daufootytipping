import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/pages/user_home/user_home_avatar.dart';
import 'package:daufootytipping/widgets/live_scores_warning_card.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundgamescoresfortipper.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_under_controls_area.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:watch_it/watch_it.dart';

typedef _Entry = MapEntry<Tipper, RoundStats>;

class StatRoundLeaderboard extends StatefulWidget {
  //constructor
  const StatRoundLeaderboard(this.roundNumberToDisplay, {super.key});

  final int roundNumberToDisplay;

  @override
  State<StatRoundLeaderboard> createState() => _StatRoundLeaderboardState();
}

class _StatRoundLeaderboardState extends State<StatRoundLeaderboard> {
  /// Passes on every stats change, and swaps in a new stats view model when
  /// the comp changes, so the table always reads the current one.
  final DAUCompsViewModel _dauCompsViewModel = di<DAUCompsViewModel>();

  bool isAscending = true;
  int sortColumnIndex = 1;

  static const columns = [
    AppColumn.text('Name', sortable: true),
    AppColumn.numeric('Rank', sortable: true, descendingFirst: false),
    AppColumn.numeric('Total', sortable: true),
    AppColumn.numeric('NRL', sortable: true, headingGroup: 'league'),
    AppColumn.numeric('AFL', sortable: true, headingGroup: 'league'),
    AppColumn.numeric('Margins', sortable: true, headingGroup: 'margins'),
    AppColumn.numeric('UPS', sortable: true, headingGroup: 'margins'),
    AppColumn.navigation(),
  ];
  List<Object?> _renderedValues = const [];
  Tipper? _renderedTipper;
  Color? _renderedHighlight;
  List<AppRow> _rows = const [];

  // Preserve list identity through resize/rebuild so AppTable reuses metrics.
  List<AppRow> _tableRows(BuildContext context, List<_Entry> leaderboard) {
    final selectedTipper = di<TippersViewModel>().selectedTipper;
    final highlight = appSelectionColor(context);
    // Snapshot primitives: StatsViewModel may update existing model objects.
    final values = <Object?>[
      widget.roundNumberToDisplay,
      for (final entry in leaderboard) ..._shownValues(entry),
    ];
    if (listEquals(_renderedValues, values) &&
        _renderedTipper == selectedTipper &&
        _renderedHighlight == highlight) {
      return _rows;
    }
    _renderedValues = values;
    _renderedTipper = selectedTipper;
    _renderedHighlight = highlight;
    _rows = [
      for (final entry in leaderboard)
        _tableRow(
          context,
          entry,
          entry.key == selectedTipper ? highlight : Colors.transparent,
        ),
    ];
    return _rows;
  }

  /// What a row shows of [entry], to tell when it needs drawing again.
  static List<Object?> _shownValues(_Entry entry) => [
    entry.key,
    entry.key.name,
    entry.key.photoURL,
    entry.value.rank,
    entry.value.aflPoints,
    entry.value.nrlPoints,
    entry.value.aflMarginTips,
    entry.value.nrlMarginTips,
    entry.value.aflMarginUPS,
    entry.value.nrlMarginUPS,
  ];

  AppRow _tableRow(BuildContext context, _Entry entry, Color colour) {
    final round = widget.roundNumberToDisplay;
    final stats = entry.value;
    return AppRow(
      key: ValueKey(entry.key.dbkey),
      colour: colour,
      onTap: () => Navigator.push(
        context,
        appPageRoute(
          // Read the round when the page opens, as the page may have moved on.
          (context) => StatRoundGameScoresForTipper(
            entry.key,
            widget.roundNumberToDisplay,
          ),
        ),
      ),
      cells: [
        AppCell.text(
          entry.key.name,
          leadingSize: const Size(30, 30),
          leading: TipperAvatar(
            tipperKey: entry.key.dbkey,
            name: entry.key.name,
            photoUrl: entry.key.photoURL,
            radius: 15,
            round: round,
          ),
        ),
        AppCell.text(stats.rank.toString()),
        AppCell.total((stats.aflPoints + stats.nrlPoints).toString()),
        AppCell.text(stats.nrlPoints.toString()),
        AppCell.text(stats.aflPoints.toString()),
        AppCell.text((stats.aflMarginTips + stats.nrlMarginTips).toString()),
        AppCell.text((stats.aflMarginUPS + stats.nrlMarginUPS).toString()),
        AppCell.navigation(),
      ],
    );
  }

  /// The round's tippers, in the order the chosen column sorts them.
  List<_Entry> _sortedLeaderboard() {
    final stats = _dauCompsViewModel.statsViewModel;
    if (stats == null) return const [];
    final entries = stats
        .getRoundLeaderBoard(widget.roundNumberToDisplay)
        .entries
        .toList();
    return entries..sort(_comparator(sortColumnIndex, isAscending));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AppUnderControlsArea(
        child: ListenableBuilder(
          listenable: _dauCompsViewModel,
          builder: (context, _) {
            final rows = _tableRows(context, _sortedLeaderboard());
            return AppTableFrame(
              columns: columns,
              rows: rows,
              frozenLeading: 1,
              banner: LiveScoresWarningCard(),
              heading: AppTableHeading(
                leading: const Hero(
                  tag: 'one_two_three',
                  child: Icon(Icons.onetwothree, size: 50),
                ),
                title: 'Round ${widget.roundNumberToDisplay} Leaderboard',
                description: 'Tap a row to see the tips for that tipper. Tap column headings to sort.',
              ),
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

  static int _byName(_Entry a, _Entry b) =>
      a.key.name.toLowerCase().compareTo(b.key.name.toLowerCase());

  /// How [columnIndex] orders the rows. Rank and Total break ties by name in
  /// their own direction; every other column by name from A to Z, so tied
  /// tippers keep their places as live scores come in.
  static Comparator<_Entry> _comparator(int columnIndex, bool ascending) {
    int directed(int order) => ascending ? order : -order;
    Comparator<_Entry> by(int Function(RoundStats) key) => (a, b) {
      final order = directed(key(a.value).compareTo(key(b.value)));
      return order != 0 ? order : _byName(a, b);
    };
    switch (columnIndex) {
      case 0:
        return (a, b) => directed(_byName(a, b));
      case 1 || 2:
        // Rank and Total are one ordering read from opposite ends: the
        // highest total is rank 1. Both columns sort on rank, so Total has to
        // ask for it the other way round or "most points first" lands on
        // last place.
        final byRank = columnIndex == 2 ? !ascending : ascending;
        return (a, b) {
          final byRankThenName = a.value.rank != b.value.rank
              ? a.value.rank.compareTo(b.value.rank)
              : _byName(a, b);
          return byRank ? byRankThenName : -byRankThenName;
        };
      case 3:
        return by((stats) => stats.nrlPoints);
      case 4:
        return by((stats) => stats.aflPoints);
      case 5:
        return by((stats) => stats.aflMarginTips + stats.nrlMarginTips);
      case 6:
        return by((stats) => stats.aflMarginUPS + stats.nrlMarginUPS);
    }
    // The navigation column does not sort.
    return _byName;
  }

  void onSort(int columnIndex, bool ascending) {
    setState(() {
      sortColumnIndex = columnIndex;
      isAscending = ascending;
    });
  }
}
