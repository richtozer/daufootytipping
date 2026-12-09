import 'dart:math' as math;

import 'package:daufootytipping/theme_data.dart';
import 'package:flutter/material.dart';

import 'adaptive_tips_card.dart';

/// The game's details, as large as they fit in the panel.
class TipsInfoPanel extends StatelessWidget {
  /// The panel showing [info].
  const TipsInfoPanel({super.key, required this.info});

  /// The game's details.
  final String info;

  @override
  Widget build(BuildContext context) {
    final theme = appPanelTextTheme(context);
    return Card(
      color: appInnerPanelColor(context),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: LayoutBuilder(
          builder: (context, bounds) => Center(
            child: Text(
              info,
              style: _largestFitting(
                context,
                info,
                bounds,
                small: theme.labelSmall ?? const TextStyle(),
                target: theme.bodyMedium ?? const TextStyle(),
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}

/// The largest style between [small] and [target] that fits [text] in
/// [bounds]. It fills the existing space, without changing shared card heights
/// or reducing text below its previous size, and respects the user's scaler.
TextStyle? _largestFitting(
  BuildContext context,
  String text,
  BoxConstraints bounds, {
  required TextStyle small,
  required TextStyle target,
}) {
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    textAlign: TextAlign.center,
  );
  bool fits(TextStyle? style) {
    painter.text = TextSpan(text: text, style: style);
    painter.layout(maxWidth: bounds.maxWidth);
    return painter.height <= bounds.maxHeight;
  }

  TextStyle? style = target;
  if (!fits(target)) {
    var low = 0.0;
    var high = 1.0;
    for (var step = 0; step < 12; step++) {
      final middle = (low + high) / 2;
      if (fits(TextStyle.lerp(small, target, middle))) {
        low = middle;
      } else {
        high = middle;
      }
    }
    style = TextStyle.lerp(small, target, low);
  }
  painter.dispose();
  return style;
}

/// What a tipper is told when they tap the (i) on a tip they were given.
const String _defaultTipNote =
    'You did not tip this game and were automatically given a default tip of [Away].\n\n'
    'The app will send out reminders to late tippers, however you need to keep notifications from DAU Tips turned on in your phone settings.\n\nWith the world\'s best Footy Tipping app, you have no excuse to miss a tip! 😄';

const String _averagePointsNote =
    'This is the average points collected by tippers for this game. Your aim is to collect more points than this to improve your ranking. If the game score is not finalised then this is an interim average.';

const String _interimScoreNote = 'Scores are based on interim live score data.';

/// The result, the tip, and the points the tipper and the average tipper
/// scored.
class TipsResultPanel extends StatelessWidget {
  /// The result of [data].
  const TipsResultPanel({
    super.key,
    required this.data,
    required this.onInterimScore,
  });

  /// The card shown.
  final TipsCardDisplay data;

  /// Opens the games whose interim scores can be corrected, if anything.
  final VoidCallback? onInterimScore;

  @override
  Widget build(BuildContext context) {
    final lines = data.resultSpans(appPanelTextTheme(context));
    final tiles = <Widget>[
      for (var i = 0; i < lines.length; i++)
        i == 3
            ? Tooltip(
                message: _averagePointsNote,
                child: _ResultLine(text: lines[i]),
              )
            : _ResultLine(
                text: lines[i],
                defaultTip: data.defaultTip && i == 1,
              ),
    ];
    final Widget result = Card(
      color: appInnerPanelColor(context),
      child: LayoutBuilder(
        builder: (context, constraints) => Center(
          child: _resultPairsFit(context, lines, constraints.maxWidth)
              ? _ResultPairs(tiles: tiles)
              : Column(mainAxisSize: MainAxisSize.min, children: tiles),
        ),
      ),
    );
    final onInterimScore = this.onInterimScore;
    if (data.status != TipsStatus.interim || onInterimScore == null) {
      return result;
    }
    // A game on an interim score says so, and opens the list of games whose
    // scores can be corrected.
    return Tooltip(
      message: _interimScoreNote,
      child: InkWell(
        onTap: onInterimScore,
        borderRadius: BorderRadius.circular(kCardCornerRadius),
        child: result,
      ),
    );
  }
}

/// Whether the result and the tip can share a line, and the two point totals
/// another, in [width].
///
/// Break by meaning: the result and the tip belong together, as do the two
/// point totals. Whether the pairs share a line is settled by the longest they
/// can be, not by this card's own text, so every card in the list reads alike:
/// a short result must not sit inline beside its tip when the card above
/// stacks them.
bool _resultPairsFit(BuildContext context, List<TextSpan> lines, double width) {
  final style = DefaultTextStyle.of(context).style
      .merge(lines.firstOrNull?.style)
      .copyWith(fontWeight: FontWeight.bold);
  final scaler = MediaQuery.textScalerOf(context);
  double widthOf(String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
    )..layout();
    final width = painter.width + 4;
    painter.dispose();
    return width;
  }

  double pair(String first, String second) =>
      widthOf(first) + widthOf(second) + 12;
  return width >=
      math.max(
        pair('Result: Away 13+', 'Your tip: Away 13+'),
        pair('Your Points: -2 / 4', 'Avg Points: -0.12 / 4'),
      );
}

/// The result lines in two pairs, each pair on a line where it fits.
class _ResultPairs extends StatelessWidget {
  const _ResultPairs({required this.tiles});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    final half = (tiles.length / 2).ceil();
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          children: tiles.take(half).toList(),
        ),
        if (tiles.length > half)
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            children: tiles.skip(half).toList(),
          ),
      ],
    );
  }
}

/// One line of the result. A tip the tipper was given, not chosen, is picked
/// out in orange with an (i) that says why.
class _ResultLine extends StatelessWidget {
  const _ResultLine({required this.text, this.defaultTip = false});

  final TextSpan text;
  final bool defaultTip;

  void _showDefaultTipNote(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        duration: Duration(seconds: 10),
        backgroundColor: Colors.orange,
        content: Text(_defaultTipNote, style: TextStyle(color: Colors.black)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!defaultTip) {
      return Padding(
        padding: const EdgeInsets.all(2),
        child: Text.rich(text, textAlign: TextAlign.center),
      );
    }
    final Color colour =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark
        ? Colors.orange.shade300
        : Colors.orange.shade800;
    final tinted = TextSpan(
      style: text.style?.copyWith(color: colour),
      children: text.children,
    );
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text.rich(tinted, textAlign: TextAlign.center)),
          const SizedBox(width: 2),
          InkWell(
            onTap: () => _showDefaultTipNote(context),
            child: Icon(Icons.info_outline, size: 18, color: colour),
          ),
        ],
      ),
    );
  }
}
