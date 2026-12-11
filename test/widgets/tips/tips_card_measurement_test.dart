import 'package:daufootytipping/widgets/tips/adaptive_tips_card.dart';
import 'package:daufootytipping/widgets/tips/tips_card_layout.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/adaptive_tips_samples.dart';
import '../../support/load_tips_fonts.dart';

/// One measurement and the layout it gave when these cases were recorded.
typedef _Case = ({
  String cards,
  bool percentStats,
  double scale,
  bool nonlinear,
  double width,
  String expected,
});

/// Scales small text further than large, as Android's nonlinear font scaling
/// does: [factor] at 14 and below, easing to half of it past 1 by 30.
class _SmallTextScalesMore extends TextScaler {
  const _SmallTextScalesMore(this.factor);

  final double factor;

  @override
  double scale(double fontSize) {
    final reach = ((fontSize - 14) / 16).clamp(0.0, 1.0);
    return fontSize * (factor - (factor - 1) / 2 * reach);
  }

  @override
  // Deprecated but still abstract, so a scaler must give it. A nonlinear
  // scaler has no single factor; this is the one at 14.
  // ignore: deprecated_member_use
  double get textScaleFactor => factor;

  @override
  bool operator ==(Object other) =>
      other is _SmallTextScalesMore && other.factor == factor;

  @override
  int get hashCode => factor.hashCode;
}

/// Each case was chosen because it is the one place some allowance in the
/// measurement shows: a chip or matchup margin, the result trophy, the wrap
/// gap between results, the stacked line's room for a name, the badge floor.
/// Together they catch a change to any of them. The other layout tests check
/// how the layout behaves; these check the numbers it comes to.
const List<_Case> _cases = [
  (
    cards: 'all',
    percentStats: false,
    scale: 2,
    nonlinear: true,
    width: 400,
    expected:
        'stacked paired card=304.88 carousel=184.00 matchup=261.56x112.88 '
        'min=574.06/986.18/1247.79 header=148.00',
  ),
  (
    cards: 'live',
    percentStats: true,
    scale: 3,
    nonlinear: false,
    width: 320,
    expected:
        'stacked vertical card=1134.00 carousel=894.00 matchup=405.00x232.00 '
        'min=916.93/1421.17/1830.19 header=217.00',
  ),
  (
    cards: 'all',
    percentStats: false,
    scale: 1,
    nonlinear: false,
    width: 630,
    expected:
        'compact inline card=74.00 carousel=66.00 matchup=142.00x66.00 '
        'min=333.69/618.70/757.42 header=100.00 inline',
  ),
  (
    cards: 'all',
    percentStats: false,
    scale: 1.5,
    nonlinear: false,
    width: 1240,
    expected:
        'wide inline card=84.00 carousel=76.00 matchup=402.94x53.50 '
        'min=458.09/805.94/1006.88 header=100.00 inline',
  ),
  (
    cards: 'live',
    percentStats: false,
    scale: 1,
    nonlinear: false,
    width: 340,
    expected:
        'standard paired card=124.00 carousel=116.00 matchup=135.00x88.00 '
        'min=333.69/600.70/738.49 header=100.00',
  ),
  (
    cards: 'all',
    percentStats: false,
    scale: 2,
    nonlinear: false,
    width: 300,
    expected:
        'stacked paired card=308.00 carousel=184.00 matchup=270.00x116.00 '
        'min=582.50/993.18/1261.75 header=154.00',
  ),
  (
    cards: 'all',
    percentStats: false,
    scale: 2,
    nonlinear: false,
    width: 1100,
    expected:
        'compact inline card=124.00 carousel=116.00 matchup=262.00x116.00 '
        'min=582.50/993.18/1261.75 header=114.00 inline',
  ),
  (
    cards: 'all',
    percentStats: true,
    scale: 1,
    nonlinear: false,
    width: 390,
    expected:
        'standard paired card=178.00 carousel=170.00 matchup=135.00x89.00 '
        'min=380.61/637.35/776.07 header=100.00',
  ),
  (
    cards: 'all',
    percentStats: true,
    scale: 3,
    nonlinear: false,
    width: 1110,
    expected:
        'stacked inline card=308.00 carousel=134.00 matchup=405.00x166.00 '
        'min=916.93/1482.17/1887.00 header=217.00',
  ),
];

// Two places: every allowance moves something by a pixel or more, and finer
// would pin the text engine's own rounding.
String _number(double value) => value.toStringAsFixed(2);

String _describe(TipsCardLayout layout) =>
    '${layout.mode.name} ${layout.choices.name} '
    'card=${_number(layout.cardExtent)} '
    'carousel=${_number(layout.carouselHeight)} '
    'matchup=${_number(layout.matchupWidth)}x${_number(layout.matchupHeight)} '
    'min=${_number(layout.standardMinWidth)}/${_number(layout.compactMinWidth)}'
    '/${_number(layout.wideMinWidth)} '
    'header=${_number(layout.headerExtent)}'
    '${layout.inlineRoundLabel ? ' inline' : ''}';

void main() {
  setUpAll(loadTipsFonts);
  final theme = ThemeData.localize(
    FlexThemeData.light(scheme: FlexScheme.green),
    Typography.englishLike2021,
  );
  final samples = tipsSamples(selections: {}, saving: {});
  final cardSets = <String, List<TipsCardDisplay>>{
    'all': samples,
    'live': [
      for (final card in samples)
        if (card.status == TipsStatus.live) card,
    ],
  };

  for (final testCase in _cases) {
    test(
      '${testCase.cards} cards${testCase.percentStats ? ', percentages' : ''}'
      ' at ${testCase.nonlinear ? 'nonlinear ' : ''}text scale '
      '${testCase.scale}, ${testCase.width.toInt()} wide',
      () {
        final cards = cardSets[testCase.cards] ?? fail('no ${testCase.cards}');
        final layout = TipsCardLayout.measure(
          width: testCase.width,
          textScaler: testCase.nonlinear
              ? _SmallTextScalesMore(testCase.scale)
              : TextScaler.linear(testCase.scale),
          textTheme: theme.textTheme,
          textDirection: TextDirection.ltr,
          cards: [for (final card in cards) card.content(theme.textTheme)],
          percentStats: testCase.percentStats,
        );

        expect(_describe(layout), testCase.expected);
      },
    );
  }
}
