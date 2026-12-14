import 'package:daufootytipping/models/crowdsourcedscore.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_livescoring_modal.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/app_table/app_table_frame.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

/// Amber warning card displayed on stats pages when leaderboard scores
/// include crowd-sourced live data instead of official fixture results.
class LiveScoresWarningCard extends StatelessWidget {
  const LiveScoresWarningCard({super.key});

  @override
  Widget build(BuildContext context) {
    if (!di.isRegistered<DAUCompsViewModel>()) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: di<DAUCompsViewModel>(),
      builder: (context, _) {
        if (!di.isRegistered<StatsViewModel>()) {
          return const SizedBox.shrink();
        }
        final stats = di<StatsViewModel>();
        if (!stats.hasLiveScoresInUse) {
          return const SizedBox.shrink();
        }
        return _LiveScoresWarningBanner(
          liveScoreCount: stats.gamesWithLiveScores.length,
        );
      },
    );
  }

  static Color iconColorFor(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? Colors.amber.shade200
        : Colors.amber.shade800;
  }

  static Future<void> showLiveScoreDetails(BuildContext context) async {
    final games = di<StatsViewModel>().gamesWithLiveScores;
    final Game? selectedGame = await showDialog<Game>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Games using interim scores'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'If required update game scores below to reflect actual game '
              'result. Stats will be updated accordingly.',
            ),
            ...games.map(
              (game) => InkWell(
                onTap: () => Navigator.pop(dialogContext, game),
                borderRadius: BorderRadius.circular(kCardCornerRadius),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 4,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${game.homeTeam.name}  '
                          '${game.scoring?.currentScore(ScoringTeam.home) ?? 0}'
                          ' - '
                          '${game.scoring?.currentScore(ScoringTeam.away) ?? 0}'
                          '  ${game.awayTeam.name}',
                          style: const TextStyle(fontWeight: .w500),
                        ),
                      ),
                      const Icon(Icons.edit, size: 16),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('OK'),
          ),
        ],
      ),
    );

    if (selectedGame != null && context.mounted) {
      await _openLiveScoringModal(context, selectedGame);
      if (context.mounted && di<StatsViewModel>().hasLiveScoresInUse) {
        await showLiveScoreDetails(context);
      }
    }
  }

  static Future<void> _openLiveScoringModal(
    BuildContext context,
    Game game,
  ) async {
    final dauCompsVM = di<DAUCompsViewModel>();
    final tipsVM = dauCompsVM.selectedTipperTipsViewModel;
    if (tipsVM == null) return;
    final tipper = di<TippersViewModel>().selectedTipper;
    final Tip? tip = await tipsVM.findTip(game, tipper);
    if (tip == null || !context.mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => LiveScoringModal(tip),
    );
  }
}

/// Renders the live-scores warning card for [liveScoreCount] games.
class _LiveScoresWarningBanner extends StatelessWidget {
  const _LiveScoresWarningBanner({required this.liveScoreCount});

  final int liveScoreCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDarkMode = theme.brightness == Brightness.dark;
    final warningBackgroundColor = isDarkMode
        ? Colors.amber.shade900
        : Colors.amber.shade50;
    final warningBorderColor = isDarkMode
        ? Colors.amber.shade700
        : Colors.amber.shade300;
    final warningForegroundColor = isDarkMode
        ? Colors.amber.shade100
        : Colors.amber.shade900;
    final warningIconColor = LiveScoresWarningCard.iconColorFor(context);

    final Widget card = Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: warningBackgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardCornerRadius),
        side: BorderSide(color: warningBorderColor),
      ),
      child: InkWell(
        onTap: () => LiveScoresWarningCard.showLiveScoreDetails(context),
        borderRadius: BorderRadius.circular(kCardCornerRadius),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: warningIconColor),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Stats may include in-progress or incorrect live scores for '
                  '$liveScoreCount ${liveScoreCount == 1 ? 'game' : 'games'} '
                  '— final results may differ.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: warningForegroundColor,
                    fontSize: 13,
                  ),
                ),
              ),
              Icon(Icons.info, color: warningIconColor),
            ],
          ),
        ),
      ),
    );
    // Inside a table frame it keeps to the rows' width, as the heading does.
    return AppTableRailed(gutter: 8, child: card);
  }
}
