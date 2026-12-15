import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_avatar.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundgamescoresfortipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_table.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/material.dart';

typedef _Entry = MapEntry<Tipper, RoundStats>;

/// Rank and Total are one ordering read from opposite ends: the highest total
/// is rank 1, and both columns break ties by name in their own direction.
final class _RankOrder implements Comparable<_RankOrder> {
  const _RankOrder(this.rank, this.name, {this.reversed = false});

  final int rank;
  final String name;
  final bool reversed;

  @override
  int compareTo(_RankOrder other) {
    final byRank = rank.compareTo(other.rank);
    final order = byRank != 0 ? byRank : name.compareTo(other.name);
    return reversed ? -order : order;
  }
}

class StatRoundLeaderboard extends StatelessWidget {
  const StatRoundLeaderboard(this.roundNumberToDisplay, {super.key});

  final int roundNumberToDisplay;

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

  static final List<Comparable<Object> Function(_Entry)?> _sortKeys = [
    (entry) => entry.key.name.toLowerCase(),
    (entry) => _RankOrder(entry.value.rank, entry.key.name.toLowerCase()),
    (entry) => _RankOrder(
      entry.value.rank,
      entry.key.name.toLowerCase(),
      reversed: true,
    ),
    (entry) => entry.value.nrlPoints,
    (entry) => entry.value.aflPoints,
    (entry) => entry.value.aflMarginTips + entry.value.nrlMarginTips,
    (entry) => entry.value.aflMarginUPS + entry.value.nrlMarginUPS,
    null,
  ];

  /// What a row shows of [entry], to tell when it needs drawing again.
  List<Object?> _shownValues(_Entry entry) => [
    roundNumberToDisplay,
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

  AppRow _buildRow(
    BuildContext context,
    _Entry entry,
    Tipper selectedTipper,
    Color highlight,
  ) {
    final stats = entry.value;
    return AppRow(
      key: ValueKey(entry.key.dbkey),
      colour: entry.key == selectedTipper ? highlight : Colors.transparent,
      onTap: () => Navigator.push(
        context,
        appPageRoute(
          (context) =>
              StatRoundGameScoresForTipper(entry.key, roundNumberToDisplay),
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
            round: roundNumberToDisplay,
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
  Widget build(BuildContext context) {
    return StatsTable<_Entry>(
      columns: columns,
      sortKeys: _sortKeys,
      tieBreakKeys: [(entry) => entry.key.name.toLowerCase()],
      initialSort: const AppSort(column: 1, ascending: true),
      entries: (stats) => stats.standings
          .roundLeaderboard(roundNumberToDisplay)
          .entries
          .toList(),
      shownValues: _shownValues,
      buildRow: _buildRow,
      heading: (_) => AppTableHeading(
        leading: const Hero(
          tag: 'one_two_three',
          child: Icon(Icons.onetwothree, size: 50),
        ),
        title: 'Round $roundNumberToDisplay Leaderboard',
        description: 'Tap a row to see the tips for that tipper. Tap column headings to sort.',
      ),
      showBanner: true,
    );
  }
}
