import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/pages/user_home/user_home_league_ladder_historical.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:daufootytipping/widgets/app_under_controls_area.dart';
import 'package:daufootytipping/widgets/empty_state_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';

/// Rank and team name stay put: together they are the row's identity, and
/// nine columns of numbers mean nothing without them.
const int leagueLadderFrozenLeading = 2;

/// The ladder's columns. Spelled out: a narrow pane turns these on their side,
/// where a single letter says nothing and "Agst" reads as a typo.
///
/// '%' stays as it is. It is the one heading that needs no expanding, and
/// "Percentage" is long enough on its own to rotate every other heading with
/// it -- at tablet width it took the header from 48 to 113.
const List<AppColumn> leagueLadderColumns = [
  AppColumn.numeric('Rank', sortable: true, descendingFirst: false),
  AppColumn.text('Team', sortable: true),
  AppColumn.numeric('Games', sortable: true),
  AppColumn.numeric('Points', sortable: true),
  AppColumn.numeric('Won', sortable: true, headingGroup: 'record'),
  AppColumn.numeric('Lost', sortable: true, headingGroup: 'record'),
  AppColumn.numeric('Drawn', sortable: true, headingGroup: 'record'),
  AppColumn.numeric('Byes', sortable: true, headingGroup: 'record'),
  AppColumn.numeric('For', sortable: true, headingGroup: 'scoring'),
  AppColumn.numeric('Against', sortable: true, headingGroup: 'scoring'),
  AppColumn.numeric('%', sortable: true),
  AppColumn.navigation(),
];

/// The ladder page's heading: the league's logo, which flies to and from the
/// same logo on other pages, beside the title.
class LeagueLadderHeading extends StatelessWidget {
  /// A heading for [league]'s ladder, or for a comparison of two of its teams
  /// when [comparison] is set.
  const LeagueLadderHeading({
    super.key,
    required this.league,
    required this.comparison,
    required this.subtitle,
    required this.description,
  });

  /// The ladder's league.
  final League league;

  /// Whether the page compares two teams rather than showing the ladder.
  final bool comparison;

  /// The line under the title, if any.
  final String? subtitle;

  /// How to use the table.
  final String description;

  @override
  Widget build(BuildContext context) => AppTableHeading(
    leading: Hero(
      tag: "${league.name.toLowerCase()}_league_logo_hero",
      child: SvgPicture.asset(
        league == League.nrl ? 'assets/nrl.svg' : 'assets/afl.svg',
        width: 50,
        height: 50,
      ),
    ),
    // Short enough to sit beside two rows without hanging below them. The
    // teams are named underneath and the competition is named on the banner,
    // so the title had been saying both again.
    title: comparison
        ? 'Ladder Comparison'
        : "${league.name.toUpperCase()} Premiership Ladder",
    subtitle: subtitle,
    description: description,
  );
}

/// The ladder table, or whichever of loading, error and empty is standing in
/// for it.
class LeagueLadderTableBody extends StatelessWidget {
  /// The table for [league] showing [rows], or the state standing in for it.
  const LeagueLadderTableBody({
    super.key,
    required this.isLoading,
    required this.error,
    required this.emptyMessage,
    required this.rows,
    required this.sort,
    required this.onSort,
    required this.fitToRows,
    required this.league,
  });

  /// Whether the ladder is still loading.
  final bool isLoading;

  /// Why the ladder failed to load, if it did.
  final String? error;

  /// What to say when there is no ladder.
  final String? emptyMessage;

  /// The ladder's rows, or null when there are none to show.
  final List<AppRow>? rows;

  /// The column the rows are sorted on, if any.
  final AppSort? sort;

  /// Sorts the rows on a column.
  final void Function(int column, bool ascending) onSort;

  /// Whether the table is only as tall as its rows, rather than filling the
  /// page.
  final bool fitToRows;

  /// The ladder's league.
  final League league;

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (error case final error?) {
      return Center(child: Text('Error: $error'));
    }
    final rows = this.rows;
    if (rows == null) {
      return EmptyStateCard(
        title: 'Ladder coming soon',
        message: emptyMessage ?? 'No ladder data is available yet.',
      );
    }
    return AppTable(
      columns: leagueLadderColumns,
      rows: rows,
      frozenLeading: leagueLadderFrozenLeading,
      sort: sort,
      onSort: onSort,
      fitToRows: fitToRows,
      // The AFL ladder keeps the AFL red; other tables take the nav green.
      scrollbarColour: league == League.afl ? League.afl.colour : null,
    );
  }
}

/// The comparison of two teams: their ladder rows, then their games against
/// each other, as two sections on a page that scrolls as a whole. Each section
/// keeps its heading beside its own table rather than one heading at the top
/// speaking for both.
class LeagueLadderComparison extends StatelessWidget {
  /// The comparison of [teamDbKeys] in [league], with the ladder rows in
  /// [table] under [heading].
  const LeagueLadderComparison({
    super.key,
    required this.league,
    required this.teamDbKeys,
    required this.rows,
    required this.heading,
    required this.table,
  });

  /// The teams' league.
  final League league;

  /// The two teams compared.
  final List<String> teamDbKeys;

  /// The ladder rows, which the frame measures.
  final List<AppRow> rows;

  /// The ladder section's heading.
  final Widget heading;

  /// The ladder section's table.
  final Widget table;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    // The end of the page keeps clear of the display's own inset; the controls
    // fade away at the end instead.
    padding: EdgeInsets.only(bottom: AppScrollEndPadding.of(context)),
    child: Column(
      children: [
        AppTableFrame(
          fill: false,
          columns: leagueLadderColumns,
          rows: rows,
          frozenLeading: leagueLadderFrozenLeading,
          heading: heading,
          table: table,
        ),
        const Divider(height: 24, thickness: 1, indent: 16, endIndent: 16),
        LeagueLadderHistoricalMatchups(league: league, teamDbKeys: teamDbKeys),
      ],
    ),
  );
}
