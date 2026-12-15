import 'dart:async';

import 'package:carousel_slider/carousel_slider.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/theme_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'adaptive_tips_panels.dart';
import 'adaptive_tips_result.dart';
import 'tips_card_layout.dart';

enum TipsPanel { tips, result, info, percentages }

enum TipsStatus { upcoming, today, live, interim, finalScore }

/// Presentation values only: the live adapter will retain ownership of saving,
/// permissions, score calculation and Firebase subscriptions.
class TipsTeamDisplay {
  const TipsTeamDisplay(
    this.name,
    this.teamDbKey, {
    this.score,
    this.rank,
    this.winner = false,
    this.heroTag,
  });
  final String name;

  /// The team's database key, which locates its logo.
  final String teamDbKey;
  final int? score;
  final String? rank;
  final bool winner;

  /// Supplied by the live adapter so the ladder transition keeps its animation.
  /// Must be unique within the route: one tag per team per screen.
  final String? heroTag;

  /// The team's line: rank, name and score. A winning score is a rounded badge
  /// in [highlight], with [onHighlight] text; otherwise it is plain bold text.
  /// The colours matter only when drawing, not when measuring.
  TextSpan text(
    TextTheme theme, {
    bool rankAfterName = false,
    Color highlight = kSelectionLightColor,
    Color onHighlight = kOnSelectionLightColor,
  }) {
    final scoreStyle = (theme.titleMedium ?? const TextStyle()).copyWith(
      fontWeight: .bold,
    );
    return TextSpan(
      style: theme.titleMedium,
      children: [
        if (rank != null && !rankAfterName)
          TextSpan(text: '$rank ', style: theme.labelSmall),
        TextSpan(text: name),
        if (rank != null && rankAfterName)
          TextSpan(text: ' $rank', style: theme.labelSmall),
        if (score != null && winner) ...[
          const TextSpan(text: ' '),
          ScoreBadgeSpan(
            score: '$score',
            scoreStyle: scoreStyle,
            fill: highlight,
            textColor: onHighlight,
          ),
        ] else if (score != null)
          TextSpan(
            text: ' $score',
            style: const TextStyle(fontWeight: .bold),
          ),
      ],
    );
  }
}

class TipsCardDisplay {
  const TipsCardDisplay({
    required this.id,
    required this.home,
    required this.away,
    required this.league,
    required this.info,
    this.status = TipsStatus.upcoming,
    this.selected,
    this.result,
    this.points = '? / ?',
    this.average = '? / ?',
    this.percentages,
    this.loading = false,
    this.saving = false,
    this.canTip = true,
    this.defaultTip = false,
  });
  final String id;
  final TipsTeamDisplay home;
  final TipsTeamDisplay away;
  final League league;
  final String info;
  final TipsStatus status;
  final GameResult? selected;
  final GameResult? result;
  final String points;
  final String average;
  final List<double>? percentages;
  final bool loading;
  final bool saving;
  final bool canTip;

  /// The tip was given automatically for a missed game, not chosen.
  final bool defaultTip;

  String label(GameResult value) =>
      league == League.afl ? value.afl : value.nrl;
  static const options = [
    GameResult.a,
    GameResult.b,
    GameResult.c,
    GameResult.d,
    GameResult.e,
  ];
  List<String> get choiceLabels => options.map(label).toList();
  bool get hasResult =>
      status == TipsStatus.live ||
      status == TipsStatus.interim ||
      status == TipsStatus.finalScore;
  List<String> get resultLines =>
      [
        'Result: ${label(result ?? GameResult.z)}',
        'Your tip: ${selected == null ? 'Not tipped' : label(selected!)}',
        'Your Points: $points',
        'Avg Points: $average',
      ].map((text) {
        // Keep each value together so wrapping prefers the space after the colon.
        // These same strings are measured when reserving the panel's height.
        final valueStart = text.indexOf(':') + 2;
        return text.substring(0, valueStart) +
            text.substring(valueStart).replaceAll(' ', '\u00a0');
      }).toList();

  List<TextSpan> resultSpans(TextTheme theme) => resultLines.map((text) {
    final split = text.indexOf(':') + 1;
    return TextSpan(
      style: theme.bodyMedium,
      children: [
        TextSpan(
          // split falls just after an ASCII colon, so it cannot cut a character.
          // ignore: substring_of_display_text
          text: text.substring(0, split),
          style: const TextStyle(fontWeight: .w700),
        ),
        TextSpan(text: text.substring(split)),
      ],
    );
  }).toList();

  TipsCardContent content(TextTheme theme) => TipsCardContent(
    home: home.text(theme),
    away: away.text(theme),
    info: info,
    results: hasResult ? resultSpans(theme) : [],
    choiceLabels: choiceLabels,
    editable: status == TipsStatus.live || status == TipsStatus.interim,
  );
}

/// Reusable presentation component, exercised in the prototype before the live
/// Tips/Stats adapters adopt it. It never reads or writes application services.
class AdaptiveTipsCard extends StatelessWidget {
  const AdaptiveTipsCard({
    super.key,
    required this.data,
    required this.layout,
    required this.activePanel,
    required this.onPanelChanged,
    this.percentStats = false,
    this.onTip,
    this.onMatchup,
    this.onInterimScore,
  });
  final TipsCardDisplay data;
  final TipsCardLayout layout;
  final TipsPanel activePanel;
  final ValueChanged<TipsPanel> onPanelChanged;
  final bool percentStats;
  final ValueChanged<GameResult>? onTip;
  final VoidCallback? onMatchup;

  /// Tapping the result of a game on an interim score, which lists the games
  /// whose scores can be corrected.
  final VoidCallback? onInterimScore;

  @override
  Widget build(BuildContext context) {
    final panels = percentStats
        ? [TipsPanel.percentages]
        : [
            if (data.hasResult) TipsPanel.result,
            TipsPanel.tips,
            TipsPanel.info,
          ];
    final page = panels.contains(activePanel) ? panels.indexOf(activePanel) : 0;
    final carousel = _TipsCarousel(
      // Panel-set changes recreate the page view at the same semantic panel.
      key: ValueKey('${data.id}:${panels.join(',')}'),
      layout: layout,
      initialPage: page,
      onPanelChanged: (index) => onPanelChanged(panels[index]),
      items: [
        for (final panel in panels)
          _TipsPanelView(
            panel: panel,
            data: data,
            layout: layout,
            onTip: onTip,
            onInterimScore: onInterimScore,
          ),
      ],
    );
    final matchup = TipsMatchup(
      data: data,
      layout: layout,
      onMatchup: onMatchup,
    );
    final card = Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardCornerRadius),
      ),
      color: appPanelColor(context),
      surfaceTintColor: League.nrl.colour,
      child: layout.mode == TipsCardMode.stacked
          ? Column(
              children: [
                SizedBox(height: layout.matchupHeight, child: matchup),
                carousel,
              ],
            )
          : Row(
              children: [
                SizedBox(width: layout.matchupWidth, child: matchup),
                Expanded(child: carousel),
              ],
            ),
    );
    return SizedBox(
      height: layout.cardExtent,
      child: _StatusRibbon(status: data.status, child: card),
    );
  }
}

/// One panel of the carousel, named for assistive technology.
class _TipsPanelView extends StatelessWidget {
  const _TipsPanelView({
    required this.panel,
    required this.data,
    required this.layout,
    required this.onTip,
    required this.onInterimScore,
  });

  final TipsPanel panel;
  final TipsCardDisplay data;
  final TipsCardLayout layout;
  final ValueChanged<GameResult>? onTip;
  final VoidCallback? onInterimScore;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: '${data.home.name} versus ${data.away.name}, ${panel.name}',
    child: switch (panel) {
      TipsPanel.tips || TipsPanel.percentages => TipsChoices(
        data: data,
        layout: layout,
        percentages: panel == TipsPanel.percentages,
        onTip: onTip,
      ),
      TipsPanel.info => TipsInfoPanel(info: data.info),
      TipsPanel.result => TipsResultPanel(
        data: data,
        onInterimScore: onInterimScore,
      ),
    },
  );
}

/// A ribbon across the matchup's corner, clear of the tip buttons, for a game
/// today, live or on an interim score.
class _StatusRibbon extends StatelessWidget {
  const _StatusRibbon({required this.status, required this.child});

  final TipsStatus status;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final (message, color) = switch (status) {
      TipsStatus.today => ('Game today', Colors.orange),
      TipsStatus.live => ('Live', League.afl.colour),
      TipsStatus.interim => ('* Interim', Colors.grey.shade600),
      TipsStatus.upcoming || TipsStatus.finalScore => ('', Colors.transparent),
    };
    if (message.isEmpty) return child;
    return Banner(
      message: message,
      color: color,
      textStyle: const Banner(message: '', location: BannerLocation.topStart)
          .textStyle
          .copyWith(
            fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
          ),
      location: BannerLocation.topStart,
      child: child,
    );
  }
}

/// Owns the carousel controller so it survives the rebuilds the live view
/// models trigger. A controller built inside `build` is replaced on every
/// score or tip update, leaving keyboard navigation driving a detached one.
class _TipsCarousel extends StatefulWidget {
  const _TipsCarousel({
    super.key,
    required this.layout,
    required this.initialPage,
    required this.onPanelChanged,
    required this.items,
  });

  final TipsCardLayout layout;
  final int initialPage;
  final ValueChanged<int> onPanelChanged;
  final List<Widget> items;

  @override
  State<_TipsCarousel> createState() => _TipsCarouselState();
}

class _TipsCarouselState extends State<_TipsCarousel> {
  final CarouselSliderController _controller = CarouselSliderController();

  @override
  Widget build(BuildContext context) {
    return Focus(
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent || widget.items.length < 2) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          unawaited(_controller.nextPage());
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          unawaited(_controller.previousPage());
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: CarouselSlider(
        carouselController: _controller,
        options: CarouselOptions(
          height: widget.layout.carouselHeight,
          viewportFraction: widget.layout.carouselViewportFraction,
          initialPage: widget.initialPage,
          enlargeFactor: 1,
          enlargeCenterPage: true,
          enlargeStrategy: CenterPageEnlargeStrategy.zoom,
          enableInfiniteScroll: false,
          onPageChanged: (index, reason) => widget.onPanelChanged(index),
        ),
        items: widget.items,
      ),
    );
  }
}
