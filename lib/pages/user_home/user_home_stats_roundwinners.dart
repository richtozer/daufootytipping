import 'package:daufootytipping/models/scoring_roundwinners.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_avatar.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundleaderboard.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_table.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:daufootytipping/widgets/empty_state_card.dart';
import 'package:flutter/material.dart';

class StatRoundWinners extends StatelessWidget {
  const StatRoundWinners({super.key});

  static const columns = [
    AppColumn.numeric('Round', sortable: true),
    AppColumn.text('Winner', sortable: true),
    AppColumn.numeric('Total', sortable: true),
    AppColumn.numeric('NRL', sortable: true, headingGroup: 'league'),
    AppColumn.numeric('AFL', sortable: true, headingGroup: 'league'),
    AppColumn.numeric('Margins', sortable: true, headingGroup: 'margins'),
    AppColumn.numeric('UPS', sortable: true, headingGroup: 'margins'),
    AppColumn.navigation(),
  ];

  static final List<Comparable<Object> Function(RoundWinnerEntry)?> _sortKeys =
      [
        (winner) => winner.roundNumber,
        (winner) => winner.tipper.name.toLowerCase(),
        (winner) => winner.total,
        (winner) => winner.nRL,
        (winner) => winner.aFL,
        (winner) => winner.aflMargins + winner.nrlMargins,
        (winner) => winner.aflUPS + winner.nrlUPS,
        null,
      ];

  /// What a row shows of [winner], to tell when it needs drawing again.
  static List<Object?> _shownValues(RoundWinnerEntry winner) => [
    winner.roundNumber,
    winner.tipper,
    winner.tipper.name,
    winner.tipper.photoURL,
    winner.total,
    winner.nRL,
    winner.aFL,
    winner.aflMargins,
    winner.nrlMargins,
    winner.aflUPS,
    winner.nrlUPS,
  ];

  static AppRow _buildRow(
    BuildContext context,
    RoundWinnerEntry winner,
    Tipper selectedTipper,
    Color highlight,
  ) {
    return AppRow(
      key: ValueKey((winner.roundNumber, winner.tipper.dbkey)),
      colour: winner.tipper == selectedTipper ? highlight : null,
      onTap: () => Navigator.push(
        context,
        appPageRoute((context) => StatRoundLeaderboard(winner.roundNumber)),
      ),
      cells: [
        AppCell.text(winner.roundNumber.toString()),
        AppCell.text(
          winner.tipper.name,
          leading: TipperAvatar(
            tipperKey: winner.tipper.dbkey,
            name: winner.tipper.name,
            photoUrl: winner.tipper.photoURL,
            radius: 15,
            round: winner.roundNumber,
          ),
          leadingSize: const Size(30, 30),
        ),
        AppCell.total(winner.total.toString()),
        AppCell.text(winner.nRL.toString()),
        AppCell.text(winner.aFL.toString()),
        AppCell.text((winner.aflMargins + winner.nrlMargins).toString()),
        AppCell.text((winner.aflUPS + winner.nrlUPS).toString()),
        AppCell.navigation(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return StatsTable<RoundWinnerEntry>(
      columns: columns,
      sortKeys: _sortKeys,
      tieBreakKeys: [
        (winner) => winner.roundNumber,
        (winner) => winner.tipper.name.toLowerCase(),
      ],
      initialSort: const AppSort(column: 0, ascending: false),
      entries: (stats) =>
          stats.standings.roundWinners.values.expand((group) => group).toList(),
      shownValues: _shownValues,
      buildRow: _buildRow,
      heading: (_) => const AppTableHeading(
        leading: Hero(tag: 'person', child: Icon(Icons.person, size: 50)),
        title: 'Round Winners',
        description: 'Round winners grouped by round. Tap a row to see the full round leaderboard. Tap column headings to sort.',
      ),
      empty: const StatsTableEmpty.inFrame(
        EmptyStateCard(
          title: 'Round winners coming soon',
          message: "Each round's leaders will appear once its first game has been scored.",
        ),
      ),
      showBanner: true,
      frozenLeading: 2,
      bandBy: (winner) => winner.roundNumber,
    );
  }
}
