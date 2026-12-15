import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_avatar.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_table.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/material.dart';

typedef _Entry = MapEntry<Tipper, RoundStats>;

class RoundMissingTipsStats extends StatelessWidget {
  const RoundMissingTipsStats(this.roundNumberToDisplay, {super.key});

  final int roundNumberToDisplay;

  static const columns = [
    AppColumn.text('Name', sortable: true),
    AppColumn.numeric('Tips needed', sortable: true),
    AppColumn.numeric('NRL', sortable: true, headingGroup: 'league'),
    AppColumn.numeric('AFL', sortable: true, headingGroup: 'league'),
  ];

  /// The tips [stats]'s tipper still has to make in the round.
  static int _tipsNeeded(RoundStats stats) =>
      stats.nrlTipsOutstanding + stats.aflTipsOutstanding;

  /// What each column sorts by, in column order.
  static final List<Comparable<Object> Function(_Entry)?> _sortKeys = [
    (entry) => entry.key.name.toLowerCase(),
    (entry) => _tipsNeeded(entry.value),
    (entry) => entry.value.nrlTipsOutstanding,
    (entry) => entry.value.aflTipsOutstanding,
  ];

  List<Object?> _shownValues(_Entry entry) => [
    roundNumberToDisplay,
    entry.key,
    entry.key.name,
    entry.key.photoURL,
    entry.value.nrlTipsOutstanding,
    entry.value.aflTipsOutstanding,
  ];

  AppRow _buildRow(
    BuildContext context,
    _Entry entry,
    Tipper selectedTipper,
    Color highlight,
  ) {
    return AppRow(
      key: ValueKey(entry.key.dbkey),
      colour: entry.key == selectedTipper ? highlight : Colors.transparent,
      cells: [
        AppCell.text(
          entry.key.name,
          leading: TipperAvatar(
            tipperKey: entry.key.dbkey,
            name: entry.key.name,
            photoUrl: entry.key.photoURL,
            radius: 15,
            round: roundNumberToDisplay,
          ),
          leadingSize: const Size(30, 30),
        ),
        AppCell.text(_tipsNeeded(entry.value).toString()),
        AppCell.text(entry.value.nrlTipsOutstanding.toString()),
        AppCell.text(entry.value.aflTipsOutstanding.toString()),
      ],
    );
  }

  /// What the heading says about the tips [leaderboard] still needs.
  String _description(List<_Entry> leaderboard) {
    final outstanding = leaderboard.fold<int>(
      0,
      (total, entry) => total + _tipsNeeded(entry.value),
    );
    // A tipper's round has stats once they tip in it, so a round with none
    // has not been tipped by anyone yet.
    if (leaderboard.isEmpty) {
      return 'No one has tipped round $roundNumberToDisplay yet.';
    }
    if (outstanding == 0) {
      return 'No missing tips: everyone has tipped every game in round $roundNumberToDisplay.';
    }
    return 'Total of $outstanding tips outstanding across all tippers. Tap column headings to sort.';
  }

  @override
  Widget build(BuildContext context) {
    return StatsTable<_Entry>(
      columns: columns,
      sortKeys: _sortKeys,
      tieBreakKeys: [(entry) => entry.key.name.toLowerCase()],
      initialSort: const AppSort(column: 1, ascending: false),
      entries: (stats) => stats.standings
          .roundLeaderboard(roundNumberToDisplay)
          .entries
          .where((entry) => _tipsNeeded(entry.value) > 0)
          .toList(),
      shownValues: _shownValues,
      buildRow: _buildRow,
      heading: (stats) {
        final leaderboard =
            stats?.standings
                .roundLeaderboard(roundNumberToDisplay)
                .entries
                .toList() ??
            const <_Entry>[];
        return AppTableHeading(
          leading: const Hero(
            tag: 'magnifyingGlass',
            child: Icon(Icons.search, size: 50),
          ),
          title: 'Round $roundNumberToDisplay - missing tips',
          description: _description(leaderboard),
        );
      },
      empty: const StatsTableEmpty.headingOnly(),
    );
  }
}
