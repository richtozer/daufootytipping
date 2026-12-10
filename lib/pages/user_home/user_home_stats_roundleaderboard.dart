import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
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
  late StatsViewModel statsViewModel;
  Map<Tipper, RoundStats> roundLeaderboard = {};

  bool isAscending = true;
  int? sortColumnIndex = 1;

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
  List<AppRow> _tableRows(BuildContext context) {
    final selectedTipper = di<TippersViewModel>().selectedTipper;
    final highlight = appSelectionColor(context);
    // Snapshot primitives: StatsViewModel may update existing model objects.
    final values = <Object?>[
      widget.roundNumberToDisplay,
      for (final entry in roundLeaderboard.entries) ..._shownValues(entry),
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
      for (final entry in roundLeaderboard.entries)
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

  @override
  void didUpdateWidget(covariant StatRoundLeaderboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.roundNumberToDisplay != widget.roundNumberToDisplay) {
      _loadLeaderboard();
    }
  }

  @override
  void initState() {
    super.initState();

    statsViewModel = di<StatsViewModel>();
    statsViewModel.addListener(_handleLeaderboardChanged);
    _loadLeaderboard();
  }

  @override
  void dispose() {
    statsViewModel.removeListener(_handleLeaderboardChanged);
    super.dispose();
  }

  void _handleLeaderboardChanged() {
    if (!mounted) return;
    setState(_loadLeaderboard);
  }

  void _loadLeaderboard() {
    roundLeaderboard = statsViewModel.getRoundLeaderBoard(
      widget.roundNumberToDisplay,
    );
    _sortLeaderboard(sortColumnIndex ?? 1, isAscending);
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
                column: sortColumnIndex ?? 1,
                ascending: isAscending,
              ),
              onSort: onSort,
            ),
          ),
        ),
      ),
    );
  }

  static int _byName(_Entry a, _Entry b) =>
      a.key.name.toLowerCase().compareTo(b.key.name.toLowerCase());

  /// How [columnIndex] orders the rows, or null for a column that does not
  /// sort. Only rank, and NRL, break ties: rank by name in its own
  /// direction, NRL by name from A to Z either way.
  static Comparator<_Entry>? _comparator(int columnIndex, bool ascending) {
    int directed(int order) => ascending ? order : -order;
    Comparator<_Entry> by(int Function(RoundStats) key) =>
        (a, b) => directed(key(a.value).compareTo(key(b.value)));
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
        final byNrl = by((stats) => stats.nrlPoints);
        return (a, b) {
          final order = byNrl(a, b);
          return order != 0 ? order : _byName(a, b);
        };
      case 4:
        return by((stats) => stats.aflPoints);
      case 5:
        return by((stats) => stats.aflMarginTips + stats.nrlMarginTips);
      case 6:
        return by((stats) => stats.aflMarginUPS + stats.nrlMarginUPS);
    }
    return null;
  }

  void _sortLeaderboard(int columnIndex, bool ascending) {
    final comparator = _comparator(columnIndex, ascending);
    if (comparator == null) return;
    roundLeaderboard = Map.fromEntries(
      roundLeaderboard.entries.toList()..sort(comparator),
    );
  }

  void onSort(int columnIndex, bool ascending) {
    setState(() {
      _sortLeaderboard(columnIndex, ascending);
      sortColumnIndex = columnIndex;
      isAscending = ascending;
    });
  }
}
