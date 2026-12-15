import 'dart:math' as math;

import 'package:daufootytipping/models/scoring_leaderboard.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_avatar.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundpointsfortipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_table.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:daufootytipping/widgets/empty_state_card.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

class StatCompLeaderboard extends StatelessWidget {
  const StatCompLeaderboard({super.key});

  static const columns = [
    AppColumn.text('Name', sortable: true),
    AppColumn.numeric('Rank', sortable: true, descendingFirst: false),
    AppColumn.numeric('Change', sortable: true),
    AppColumn.numeric('Total', sortable: true),
    AppColumn.numeric('NRL', sortable: true, headingGroup: 'league'),
    AppColumn.numeric('AFL', sortable: true, headingGroup: 'league'),
    AppColumn.numeric('Wins', sortable: true),
    AppColumn.numeric('Margins', sortable: true, headingGroup: 'margins'),
    AppColumn.numeric('UPS', sortable: true, headingGroup: 'margins'),
    AppColumn.navigation(),
  ];

  /// What each column sorts by. Change is plain: its first tap still shows
  /// the biggest gains first, but the column asks for that by starting
  /// descending rather than by sorting backwards, which left the arrow
  /// pointing up over a descending list.
  static final List<Comparable<Object> Function(LeaderboardEntry)?> _sortKeys =
      [
        (entry) => entry.tipper.name.toLowerCase(),
        (entry) => entry.rank,
        (entry) => entry.rankChange ?? 0,
        (entry) => entry.total,
        (entry) => entry.nRL,
        (entry) => entry.aFL,
        (entry) => entry.numRoundsWon,
        (entry) => entry.aflMargins + entry.nrlMargins,
        (entry) => entry.aflUPS + entry.nrlUPS,
        null,
      ];

  /// Everything a row shows of [entry].
  static List<Object?> _shownValues(LeaderboardEntry entry) => [
    entry.tipper,
    entry.tipper.name,
    entry.tipper.photoURL,
    entry.rank,
    entry.previousRank,
    entry.rankChange,
    entry.total,
    entry.nRL,
    entry.aFL,
    entry.numRoundsWon,
    entry.aflMargins,
    entry.nrlMargins,
    entry.aflUPS,
    entry.nrlUPS,
  ];

  static AppRow _buildRow(
    BuildContext context,
    LeaderboardEntry entry,
    Tipper selectedTipper,
    Color highlight,
  ) {
    final style =
        Theme.of(context).textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final isSelected =
        entry.tipper.dbkey != null &&
        entry.tipper.dbkey == selectedTipper.dbkey;
    return AppRow(
      key: ValueKey(entry.tipper.dbkey),
      colour: isSelected ? highlight : Colors.transparent,
      onTap: () => Navigator.push(
        context,
        appPageRoute((context) => StatRoundPointsForTipper(entry.tipper)),
      ),
      cells: [
        AppCell.text(
          entry.tipper.name,
          leadingSize: const Size(30, 30),
          leading: TipperAvatar(
            tipperKey: entry.tipper.dbkey,
            name: entry.tipper.name,
            photoUrl: entry.tipper.photoURL,
            radius: 15,
          ),
        ),
        AppCell.text(entry.rank.toString()),
        _rankChangeCell(entry, style, scaler, direction),
        AppCell.total(entry.total.toString()),
        AppCell.text(entry.nRL.toString()),
        AppCell.text(entry.aFL.toString()),
        AppCell.text(entry.numRoundsWon.toString()),
        AppCell.text((entry.aflMargins + entry.nrlMargins).toString()),
        AppCell.text((entry.aflUPS + entry.nrlUPS).toString()),
        AppCell.navigation(),
      ],
    );
  }

  static AppCell _rankChangeCell(
    LeaderboardEntry entry,
    TextStyle style,
    TextScaler scaler,
    TextDirection direction,
  ) {
    final change = entry.rankChange;
    if (entry.previousRank == null || change == null) {
      return const AppCell.text('-');
    }
    final value = change.abs().toString();
    final painter = TextPainter(
      text: TextSpan(text: value, style: style),
      textDirection: direction,
      textScaler: scaler,
    )..layout();
    final iconSize = scaler.scale(16);
    final size = Size(
      painter.width + iconSize,
      math.max(painter.height, iconSize),
    );
    painter.dispose();
    return AppCell.widget(
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            change > 0
                ? Icons.arrow_upward
                : change < 0
                ? Icons.arrow_downward
                : Icons.sync_alt,
            color: change < 0 ? Colors.red : Colors.green,
            size: iconSize,
          ),
          Text(value, style: style),
        ],
      ),
      intrinsicSize: size,
      semanticLabel: change == 0
          ? 'No rank change'
          : '${change > 0 ? 'Up' : 'Down'} $value ${change.abs() == 1 ? 'place' : 'places'}',
    );
  }

  @override
  Widget build(BuildContext context) {
    return StatsTable<LeaderboardEntry>(
      columns: columns,
      sortKeys: _sortKeys,
      tieBreakKeys: [(entry) => entry.tipper.name.toLowerCase()],
      initialSort: const AppSort(column: 1, ascending: true),
      entries: (stats) => stats.standings.compLeaderboard,
      shownValues: _shownValues,
      buildRow: _buildRow,
      heading: (_) {
        final latestRound =
            di<DAUCompsViewModel>().selectedDAUComp
                ?.latestRoundWithGamesCompletedOrUnderway() ??
            0;
        return AppTableHeading(
          leading: const Hero(
            tag: 'trophy',
            child: Icon(Icons.emoji_events, size: 50),
          ),
          title: 'Comp Leaderboard',
          description:
              'Competition leaderboard up to round ${latestRound == 0 ? '1' : latestRound}. Tap a row to see round points. Tap column headings to sort.',
        );
      },
      empty: const StatsTableEmpty.inFrame(
        EmptyStateCard(
          title: 'Leaderboard coming soon',
          message: 'Standings will appear once the first game of Round 1 has been scored.',
        ),
      ),
      showBanner: true,
    );
  }
}
