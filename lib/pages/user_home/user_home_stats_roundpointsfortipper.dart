import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_avatar.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundgamescoresfortipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_table.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

typedef _RoundPoint = ({RoundStats point, int seasonTotal});

class StatRoundPointsForTipper extends StatelessWidget {
  const StatRoundPointsForTipper(this.statsTipper, {super.key});

  final Tipper statsTipper;

  static const columns = [
    AppColumn.numeric('Round', sortable: true),
    // Where the tipper placed among all tippers in the round, 1 being the round
    // winner: the round's own rank, not a place on the season ladder.
    AppColumn.numeric('Round rank', sortable: true, descendingFirst: false),
    AppColumn.numeric('Total', sortable: true),
    AppColumn.numeric('NRL', sortable: true, headingGroup: 'league'),
    AppColumn.numeric('AFL', sortable: true, headingGroup: 'league'),
    AppColumn.numeric('Margins', sortable: true, headingGroup: 'margins'),
    AppColumn.numeric('UPS', sortable: true, headingGroup: 'margins'),
    // The tipper's points added up to and including the round.
    AppColumn.numeric('Season', sortable: true),
    AppColumn.navigation(),
  ];

  static final List<Comparable<Object> Function(_RoundPoint)?> _sortKeys = [
    (row) => row.point.roundNumber,
    (row) => row.point.rank,
    (row) => row.point.nrlPoints + row.point.aflPoints,
    (row) => row.point.nrlPoints,
    (row) => row.point.aflPoints,
    (row) => row.point.aflMarginTips + row.point.nrlMarginTips,
    (row) => row.point.aflMarginUPS + row.point.nrlMarginUPS,
    (row) => row.seasonTotal,
    null,
  ];

  static List<_RoundPoint> _entriesFor(StatsViewModel stats, Tipper tipper) {
    final selectedComp = di<DAUCompsViewModel>().selectedDAUComp;
    if (selectedComp == null) return const [];
    final highestRoundNumber = selectedComp.latestsCompletedRoundNumber();
    final points =
        stats.standings
            .tipperRoundPoints(tipper)
            .where((point) => point.roundNumber <= highestRoundNumber + 1)
            .toList()
          ..sort((a, b) => a.roundNumber.compareTo(b.roundNumber));
    var running = 0;
    return [
      for (final point in points)
        (
          point: point,
          seasonTotal: running += point.nrlPoints + point.aflPoints,
        ),
    ];
  }

  List<Object?> _shownValues(_RoundPoint row) {
    final point = row.point;
    return [
      statsTipper,
      statsTipper.name,
      statsTipper.photoURL,
      row.seasonTotal,
      point.roundNumber,
      point.rank,
      point.nrlPoints,
      point.aflPoints,
      point.aflMarginTips,
      point.nrlMarginTips,
      point.aflMarginUPS,
      point.nrlMarginUPS,
    ];
  }

  AppRow _buildRow(
    BuildContext context,
    _RoundPoint row,
    Tipper selectedTipper,
    Color highlight,
  ) {
    final point = row.point;
    return AppRow(
      key: ValueKey(point.roundNumber),
      onTap: () => Navigator.push(
        context,
        appPageRoute(
          (context) =>
              StatRoundGameScoresForTipper(statsTipper, point.roundNumber),
        ),
      ),
      cells: [
        AppCell.text(point.roundNumber.toString()),
        AppCell.text(point.rank > 0 ? point.rank.toString() : '-'),
        AppCell.total((point.nrlPoints + point.aflPoints).toString()),
        AppCell.text(point.nrlPoints.toString()),
        AppCell.text(point.aflPoints.toString()),
        AppCell.text((point.aflMarginTips + point.nrlMarginTips).toString()),
        AppCell.text((point.aflMarginUPS + point.nrlMarginUPS).toString()),
        AppCell.text(row.seasonTotal.toString()),
        AppCell.navigation(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return StatsTable<_RoundPoint>(
      columns: columns,
      sortKeys: _sortKeys,
      tieBreakKeys: [(row) => row.point.roundNumber],
      initialSort: const AppSort(column: 0, ascending: false),
      entries: (stats) => _entriesFor(stats, statsTipper),
      shownValues: _shownValues,
      buildRow: _buildRow,
      heading: (_) => AppTableHeading(
        leading: TipperAvatar(
          tipperKey: statsTipper.dbkey,
          name: statsTipper.name,
          photoUrl: statsTipper.photoURL,
          radius: 30,
        ),
        title: 'Round Points',
        subtitle: statsTipper.name,
        description: 'Tap a row to see tips for that round. Tap column headings to sort.',
      ),
      showBanner: true,
    );
  }
}
