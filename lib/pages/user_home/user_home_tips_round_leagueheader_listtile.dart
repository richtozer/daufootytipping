import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_kickoff_countdown.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:daufootytipping/theme_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';

/// League round header card showing round number, points/countdown stats,
/// and league logo.
///
/// Converted from a bare function to a proper widget so Flutter can preserve
/// identity across rebuilds and diff efficiently during scrolling.
class RoundLeagueHeaderListTile extends StatelessWidget {
  const RoundLeagueHeaderListTile({
    required this.league,
    required this.logoWidth,
    required this.logoHeight,
    required this.dauRound,
    required this.dauCompsViewModel,
    required this.selectedTipper,
    this.inlineRoundLabel = false,
    this.margin = const EdgeInsets.all(4.0),
    super.key,
  });

  /// Lets 'Round' sit beside its number where the width allows, rather
  /// than always stacking. Set for the wide arrangement only, so the
  /// familiar phone header is unchanged.
  final bool inlineRoundLabel;
  final League league;
  final double logoWidth;
  final double logoHeight;
  final DAURound dauRound;
  final DAUCompsViewModel dauCompsViewModel;
  final Tipper selectedTipper;
  final EdgeInsetsGeometry margin;

  /// The tips still to make in this league, counted only for the round being
  /// tipped now.
  int _badgeCount(TipsViewModel tipsViewModel) {
    final int tipsOutstanding = tipsViewModel
        .numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
          dauRound,
          league,
        );
    final int? currentRoundNumber = dauCompsViewModel.selectedDAUComp
        ?.firstNotEndedRoundNumber();
    return currentRoundNumber == dauRound.dAUroundNumber ? tipsOutstanding : 0;
  }

  @override
  Widget build(BuildContext context) {
    final tipsViewModel = dauCompsViewModel.selectedTipperTipsViewModel;
    if (tipsViewModel == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final List<Game> gamesForLeague = dauRound.getGamesForLeague(league);

    return Card(
      margin: margin,
      color: Colors.black54,
      surfaceTintColor: League.nrl.colour,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardCornerRadius),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10.0),
            child: Row(
              children: [
                _RoundLabel(
                  roundNumber: dauRound.dAUroundNumber,
                  colour: Colors.white70,
                  inline: inlineRoundLabel,
                ),
                Expanded(
                  child: gamesForLeague.isEmpty
                      ? const SizedBox.shrink()
                      : _RoundSummary(
                          league: league,
                          dauRound: dauRound,
                          games: gamesForLeague,
                          selectedTipper: selectedTipper,
                          statsViewModel: dauCompsViewModel.statsViewModel,
                          marginTipsSubmitted: tipsViewModel
                              .numberOfMarginTipsSubmittedForRoundAndLeague(
                                dauRound,
                                league,
                              ),
                        ),
                ),
                _LeagueLogo(
                  league: league,
                  logoWidth: logoWidth,
                  logoHeight: logoHeight,
                  tipsOutstanding: _badgeCount(tipsViewModel),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Before kickoff, the countdown and the margins tipped; once a game is under
/// way, the tipper's points, margins and rank for the round.
class _RoundSummary extends StatelessWidget {
  const _RoundSummary({
    required this.league,
    required this.dauRound,
    required this.games,
    required this.selectedTipper,
    required this.statsViewModel,
    required this.marginTipsSubmitted,
  });

  final League league;
  final DAURound dauRound;

  /// The league's games this round. Not empty.
  final List<Game> games;
  final Tipper selectedTipper;
  final StatsViewModel? statsViewModel;
  final int marginTipsSubmitted;

  @override
  Widget build(BuildContext context) {
    // Compute from live game state rather than cached roundState, which is
    // only set during initial linking.
    final bool started = games.any(
      (game) =>
          game.gameState == GameState.startedResultNotKnown ||
          game.gameState == GameState.startedResultKnown,
    );
    if (!started) {
      return Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 2,
        children: [
          KickoffCountdown(kickoffDate: games.first.startTimeUTC),
          Text(
            style: const TextStyle(
              color: Colors.white70,
              fontWeight: FontWeight.bold,
            ),
            'Your Margins: $marginTipsSubmitted',
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ],
      );
    }
    // Rank is live/provisional once any game in this league has a result.
    final bool hasScoredGame = games.any(
      (game) => game.gameState == GameState.startedResultKnown,
    );
    return _RoundStatsBuilder(
      statsViewModel: statsViewModel,
      builder: (statsViewModel) => _RoundStatsLine(
        league: league,
        roundStats: statsViewModel.getScoringRoundStats(
          dauRound,
          selectedTipper,
        ),
        hasScoredGame: hasScoredGame,
      ),
    );
  }
}

/// The tipper's points, margins and rank for the round in [league]. The rank
/// and its change show '?' until a game has a result.
class _RoundStatsLine extends StatelessWidget {
  const _RoundStatsLine({
    required this.league,
    required this.roundStats,
    required this.hasScoredGame,
  });

  final League league;
  final RoundStats roundStats;
  final bool hasScoredGame;

  static const TextStyle _style = TextStyle(
    color: Colors.white70,
    fontWeight: FontWeight.bold,
  );

  @override
  Widget build(BuildContext context) {
    final bool afl = league == League.afl;
    final int change = roundStats.rankChange;
    final (IconData changeIcon, Color changeColour) = !hasScoredGame
        ? (Icons.sync_alt, Colors.green)
        : change > 0
        ? (Icons.arrow_upward, Colors.green)
        : change < 0
        ? (Icons.arrow_downward, Colors.red)
        : (Icons.sync_alt, Colors.green);
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 2,
      children: [
        Text(
          style: _style,
          'Points: ${afl ? roundStats.aflPoints : roundStats.nrlPoints} / '
          '${afl ? roundStats.aflMaxPoints : roundStats.nrlMaxPoints}',
          softWrap: true,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
        ),
        Text(
          style: _style,
          'UPS/Margins: '
          '${afl ? roundStats.aflMarginUPS : roundStats.nrlMarginUPS} / '
          '${afl ? roundStats.aflMarginTips : roundStats.nrlMarginTips}',
          softWrap: true,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                style: _style,
                'Rank: ${hasScoredGame ? '${roundStats.rank}' : '?'}  ',
                softWrap: true,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Icon(changeIcon, color: changeColour),
            Flexible(
              child: Text(
                style: _style,
                hasScoredGame ? '$change' : '?',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// The league's logo, with a badge of the tips still to make when there are
/// any. The AFL's is drawn larger, and its badge sits further in.
class _LeagueLogo extends StatelessWidget {
  const _LeagueLogo({
    required this.league,
    required this.logoWidth,
    required this.logoHeight,
    required this.tipsOutstanding,
  });

  final League league;
  final double logoWidth;
  final double logoHeight;

  /// The badge's count. No badge when it is 0.
  final int tipsOutstanding;

  /// Room around the logo for the badge to overhang it.
  static const double _badgeRoom = 12;

  @override
  Widget build(BuildContext context) {
    final bool afl = league == League.afl;
    final double width = afl ? logoWidth + 10 : logoWidth;
    final double height = afl ? logoHeight + 10 : logoHeight;
    final Widget logo = SvgPicture.asset(
      league.logo,
      width: width,
      height: height,
    );
    return SizedBox(
      width: 86,
      child: Center(
        child: SizedBox(
          width: width + _badgeRoom,
          height: height + _badgeRoom,
          child: Align(
            alignment: Alignment.center,
            child: tipsOutstanding > 0
                ? Badge.count(
                    count: tipsOutstanding,
                    backgroundColor: Colors.red[800],
                    largeSize: 20,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    offset: afl ? const Offset(-7, -4) : const Offset(4, -4),
                    textStyle: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                    child: logo,
                  )
                : logo,
          ),
        ),
      ),
    );
  }
}

/// 'Round' and its number, one above the other or side by side.
///
/// Stacked unless the layout has said there is room, rather than wherever a
/// Wrap happens to fit it: the label is narrow enough to slip in beside the
/// number at a small text size, which made portrait inconsistent.
class _RoundLabel extends StatelessWidget {
  const _RoundLabel({
    required this.roundNumber,
    required this.colour,
    required this.inline,
  });

  final int roundNumber;
  final Color colour;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      'Round',
      style: TextStyle(color: colour, fontWeight: FontWeight.bold),
      overflow: TextOverflow.ellipsis,
    );
    final number = Text(
      '$roundNumber',
      style: TextStyle(
        color: colour,
        fontWeight: FontWeight.bold,
        fontSize: 30,
      ),
      overflow: TextOverflow.ellipsis,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: 86, maxWidth: inline ? 200 : 86),
      child: inline
          ? Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              children: [label, number],
            )
          : Column(mainAxisSize: MainAxisSize.min, children: [label, number]),
    );
  }
}

/// Rebuilds [builder] as the round's stats change, or shows nothing while
/// there are none.
class _RoundStatsBuilder extends StatelessWidget {
  const _RoundStatsBuilder({
    required this.statsViewModel,
    required this.builder,
  });

  final StatsViewModel? statsViewModel;
  final Widget Function(StatsViewModel statsViewModel) builder;

  @override
  Widget build(BuildContext context) {
    final statsViewModel = this.statsViewModel;
    if (statsViewModel == null) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: statsViewModel,
      builder: (context, child) => builder(statsViewModel),
    );
  }
}
