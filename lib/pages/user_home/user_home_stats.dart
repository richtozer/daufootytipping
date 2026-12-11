import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_compleaderboard.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_percent_tipped.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundmissingtipsstats.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundwinners.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_icon.dart';
import 'package:daufootytipping/widgets/app_panel_card.dart';
import 'package:daufootytipping/widgets/app_bottom_aligned_scroll.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:watch_it/watch_it.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/pages/user_home/user_home_league_ladder_page.dart';

class StatsTab extends StatelessWidget {
  const StatsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final dauCompsVM = di<DAUCompsViewModel>();
    return ListenableBuilder(
      listenable: dauCompsVM,
      builder: (context, child) {
        final selectedComp = dauCompsVM.selectedDAUComp;
        if (selectedComp == null) {
          return Center(
            child: CircularProgressIndicator(color: League.afl.colour),
          );
        }

        return _StatsMenu(selectedComp);
      },
    );
  }
}

class _StatsMenu extends StatelessWidget {
  const _StatsMenu(this.selectedComp);

  final DAUComp selectedComp;

  @override
  Widget build(BuildContext context) {
    // Bottom aligned so the rows stay within thumb reach, but a short
    // viewport -- a folded phone, landscape -- has to reach every row, so the
    // column scrolls and holds the viewport height instead of overflowing.
    return AppBottomAlignedScroll(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // Keep the rows at a readable width: stretched across a tablet the
          // forward arrow drifts a long way from the label it belongs to.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kFormContentWidth),
            child: Column(
              children: <Widget>[
                _CompHeader(selectedComp.name),
                _PageLink(
                  heroTag: 'trophy',
                  icon: Icons.emoji_events,
                  label: 'Competition Leaderboard\nWhat did others tip?',
                  page: (context) => const StatCompLeaderboard(),
                ),
                _PageLink(
                  heroTag: 'person',
                  icon: Icons.person_3,
                  label: 'Round winners\nRound Leaderboards',
                  page: (context) => const StatRoundWinners(),
                ),
                _PageLink(
                  heroTag: 'percentage',
                  icon: Icons.percent,
                  label: 'Shows percent breakdown of tips for all tippers per game.',
                  page: (context) => StatPercentTipped(),
                ),
                _PageLink(
                  heroTag: 'magnifyingGlass',
                  icon: Icons.search,
                  label:
                      'Missing Tips - Round ${selectedComp.firstNotEndedRoundNumber()}',
                  page: (context) => RoundMissingTipsStats(
                    selectedComp.firstNotEndedRoundNumber(),
                  ),
                ),
                // The two ladders are the shortest rows here, so they pair up
                // rather than each taking a full line. That gives a vertically
                // constrained pane a row back.
                const Row(
                  children: [
                    Expanded(child: _LadderLink(League.nrl)),
                    Expanded(child: _LadderLink(League.afl)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The competition's name, in the same dark card as the round headers on the
/// Tips tab.
class _CompHeader extends StatelessWidget {
  const _CompHeader(this.compName);

  /// The competition's name.
  final String compName;

  @override
  Widget build(BuildContext context) {
    return AppHeaderCard(
      child: Row(
        children: [
          Expanded(
            child: Text(
              compName,
              style: AppHeaderCard.textStyle.copyWith(fontSize: 22),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 12),
          const AppIcon(size: 44, borderRadius: 10),
        ],
      ),
    );
  }
}

/// A row that opens [page], beside [icon] in a Hero tagged [heroTag].
class _PageLink extends StatelessWidget {
  const _PageLink({
    required this.heroTag,
    required this.icon,
    required this.label,
    required this.page,
  });

  /// Tags the icon, so it flies to the matching icon on the page it opens.
  final String heroTag;

  /// The row's icon.
  final IconData icon;

  /// What the row says.
  final String label;

  /// Builds the page the row opens, when it is tapped.
  final WidgetBuilder page;

  @override
  Widget build(BuildContext context) {
    return _StatsRow(
      leading: Hero(tag: heroTag, child: Icon(icon, size: 40)),
      label: label,
      onTap: () => Navigator.push(context, appPageRoute(page)),
    );
  }
}

/// The row that opens [league]'s ladder, under its logo.
class _LadderLink extends StatelessWidget {
  const _LadderLink(this.league);

  /// The league whose ladder the row opens.
  final League league;

  @override
  Widget build(BuildContext context) {
    return _StatsRow(
      leading: Hero(
        tag: '${league.name}_league_logo_hero',
        child: SvgPicture.asset(league.logo, width: 30, height: 40),
      ),
      label: '${league.name.toUpperCase()} Ladder\nTeam rankings',
      gap: 8,
      labelLines: 2,
      onTap: () => Navigator.push(
        context,
        appPageRoute((context) => LeagueLadderPage(league: league)),
      ),
    );
  }
}

/// One stats row, floating over the backdrop on the same tinted, see-through
/// surface as the tips game cards.
class _StatsRow extends StatelessWidget {
  const _StatsRow({
    required this.leading,
    required this.label,
    required this.onTap,
    this.gap = 16,
    this.labelLines,
  });

  final Widget leading;
  final String label;
  final VoidCallback onTap;
  final double gap;
  final int? labelLines;

  @override
  Widget build(BuildContext context) {
    return AppPanelCard(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            leading,
            // Holds the row's height as well as the gap beside the icon.
            SizedBox(height: 64, width: gap),
            Expanded(
              child: Text(
                label,
                maxLines: labelLines,
                overflow: labelLines == null ? null : TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.arrow_forward),
          ],
        ),
      ),
    );
  }
}
