import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/foundation.dart';
import 'package:daufootytipping/models/scoring_roundwinners.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/pages/user_home/user_home_avatar.dart';
import 'package:daufootytipping/widgets/live_scores_warning_card.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundleaderboard.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_under_controls_area.dart';
import 'package:daufootytipping/widgets/empty_state_card.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

class StatRoundWinners extends StatefulWidget {
  //constructor
  const StatRoundWinners({super.key});

  @override
  State<StatRoundWinners> createState() => _StatRoundWinnersState();
}

class _StatRoundWinnersState extends State<StatRoundWinners> {
  /// Passes on every stats change, and swaps in a new stats view model when
  /// the comp changes, so the table always reads the current one.
  final DAUCompsViewModel _dauCompsViewModel = di<DAUCompsViewModel>();
  bool isAscending = false;
  int? sortColumnIndex = 0;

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
  List<Object?> _renderedValues = const [];
  List<AppRow> _rows = const [];

  List<AppRow> _tableRows(
    BuildContext context,
    StatsViewModel? statsViewModel,
  ) {
    final selected = di<TippersViewModel>().selectedTipper;
    final highlight = appSelectionColor(context);
    // Rounds alternate between the table's own pale-green surface and a
    // deeper tone of it, so the bands stay quieter than the selection green.
    final bandColour = Theme.of(context).colorScheme.surfaceContainerHigh;
    final winners =
        statsViewModel?.roundWinners.values.expand((group) => group).toList() ??
        const <RoundWinnerEntry>[];
    final values = <Object?>[
      highlight,
      bandColour,
      selected,
      for (final winner in winners) ..._shownValues(winner),
    ];
    if (listEquals(_renderedValues, values)) return _rows;
    _renderedValues = values;
    int? lastRound;
    var alternate = false;
    _rows = [
      for (final winner in winners)
        (() {
          if (lastRound != winner.roundNumber) alternate = !alternate;
          lastRound = winner.roundNumber;
          final groupColour = alternate ? Colors.transparent : bandColour;
          return AppRow(
            key: ValueKey((winner.roundNumber, winner.tipper.dbkey)),
            colour: winner.tipper == selected ? highlight : groupColour,
            onTap: () => onRowTapped(context, winner),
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
        })(),
    ];
    return _rows;
  }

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

  @override
  void initState() {
    super.initState();
    onSort(0, false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AppUnderControlsArea(
        child: ListenableBuilder(
          listenable: _dauCompsViewModel,
          builder: (context, _) {
            final statsViewModel = _dauCompsViewModel.statsViewModel;
            final rows = _tableRows(context, statsViewModel);
            return AppTableFrame(
              columns: columns,
              rows: rows,
              frozenLeading: 2,
              banner: const LiveScoresWarningCard(),
              heading: const AppTableHeading(
                leading: Hero(
                  tag: 'person',
                  child: Icon(Icons.person, size: 50),
                ),
                title: 'Round Winners',
                description: 'Round winners grouped by round. Tap a row to see the full round leaderboard. Tap column headings to sort.',
              ),
              table: (statsViewModel?.roundWinners.isEmpty ?? true)
                  ? const EmptyStateCard(
                      title: 'Round winners coming soon',
                      message: "Each round's leaders will appear once its first game has been scored.",
                    )
                  : Padding(
                      padding: const EdgeInsets.all(5.0),
                      child: AppTable(
                        columns: columns,
                        rows: rows,
                        frozenLeading: 2,
                        sort: AppSort(
                          column: sortColumnIndex ?? 0,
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

  void onRowTapped(BuildContext context, RoundWinnerEntry winner) {
    Navigator.push(
      context,
      appPageRoute((context) => StatRoundLeaderboard(winner.roundNumber)),
    );
  }

  void onSort(int columnIndex, bool ascending) {
    final statsViewModel = _dauCompsViewModel.statsViewModel;
    switch (columnIndex) {
      case 0:
        // sort by round number
        statsViewModel?.sortRoundWinnersByRoundNumber(ascending);
        break;
      case 1:
        // sort by winner
        statsViewModel?.sortRoundWinnersByWinner(ascending);
        break;
      case 2:
        // sort by total
        statsViewModel?.sortRoundWinnersByTotal(ascending);
        break;
      case 3:
        // sort by nrl
        statsViewModel?.sortRoundWinnersByNRL(ascending);
        break;
      case 4:
        // sort by afl
        statsViewModel?.sortRoundWinnersByAFL(ascending);
        break;
      case 5:
        // sort by margins
        statsViewModel?.sortRoundWinnersByMargins(ascending);
        break;
      case 6:
        // sort by ups
        statsViewModel?.sortRoundWinnersByUPS(ascending);
        break;
    }

    setState(() {
      isAscending = ascending;
      sortColumnIndex = columnIndex;
    });
  }
}
