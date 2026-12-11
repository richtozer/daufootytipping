import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/tips/tips_card_measurement.dart';
import 'package:flutter/material.dart';

/// How a card is arranged.
///
/// [wide] is one row, both names beside the "V". [compact] is the carousel
/// beside a narrow two-line matchup, each logo next to its name, for a short
/// wide pane such as a phone in landscape. [standard] is the carousel beside
/// the older three-line matchup. [stacked] puts the matchup above the carousel.
enum TipsCardMode { wide, compact, standard, stacked }

/// Space either side of a score inside its highlight.
const double kScoreBadgePadding = 4;

/// A winning score, drawn as a small rounded badge inline with the team's name.
///
/// A text background cannot be rounded, so the badge is a widget. It reports
/// its own size, so measuring the name as text, which has no widgets to ask,
/// still gives the height and width it will really take.
class ScoreBadgeSpan extends WidgetSpan {
  ScoreBadgeSpan({
    required this.score,
    required this.scoreStyle,
    required Color fill,
    required Color textColor,
  }) : super(
         alignment: PlaceholderAlignment.baseline,
         baseline: TextBaseline.alphabetic,
         child: DecoratedBox(
           decoration: BoxDecoration(
             color: fill,
             borderRadius: BorderRadius.circular(kCardCornerRadius),
           ),
           child: Padding(
             padding: const EdgeInsets.symmetric(
               horizontal: kScoreBadgePadding,
             ),
             // Not scaled here: the paragraph scales an inline widget by the text
             // size itself, so scaling the text too would count it twice.
             child: Text(
               score,
               style: scoreStyle.copyWith(color: textColor),
               textScaler: TextScaler.noScaling,
             ),
           ),
         ),
       );

  final String score;
  final TextStyle scoreStyle;

  /// The badge's size and where its text sits, which is what the surrounding
  /// text needs to place it on its own baseline.
  PlaceholderDimensions dimensions(TextScaler scaler, TextDirection direction) {
    final painter = TextPainter(
      text: TextSpan(text: score, style: scoreStyle),
      textScaler: scaler,
      textDirection: direction,
    )..layout();
    final dimensions = PlaceholderDimensions(
      size: Size(
        painter.width + 2 * scaler.scale(kScoreBadgePadding),
        painter.height,
      ),
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      baselineOffset: painter.computeDistanceToActualBaseline(
        TextBaseline.alphabetic,
      ),
    );
    painter.dispose();
    return dimensions;
  }
}

/// Tells [painter] how big each inline badge in its text will be, which a bare
/// TextPainter needs before it can lay out text that contains widgets.
void setBadgeDimensions(TextPainter painter) {
  final span = painter.text;
  if (span == null) return;
  final dimensions = <PlaceholderDimensions>[];
  span.visitChildren((child) {
    if (child is PlaceholderSpan) {
      dimensions.add(
        child is ScoreBadgeSpan
            ? child.dimensions(
                painter.textScaler,
                painter.textDirection ??
                    (throw StateError('The painter needs a text direction')),
              )
            : PlaceholderDimensions.empty,
      );
    }
    return true;
  });
  if (dimensions.isNotEmpty) painter.setPlaceholderDimensions(dimensions);
}

/// The width the round block is held to while its label is stacked above the
/// number. Going inline needs more, and takes it from the stats beside it.
const double kStackedRoundBlockWidth = 86;

enum TipsChoiceArrangement { inline, paired, vertical }

/// Space between a team's logo and its name in the stacked matchup.
const double kStackedLogoGap = 4;

/// Space the "V" (or the edit pencil) takes beside the name it shares a line
/// with, on top of its own width.
const double kStackedMarkGap = 8;

/// The exact styled content rendered by one card, grouped for height measurement.
class TipsCardContent {
  const TipsCardContent({
    required this.home,
    required this.away,
    required this.info,
    required this.results,
    required this.editable,
    required this.choiceLabels,
  });
  final List<String> choiceLabels;
  final TextSpan home;
  final TextSpan away;
  final String info;
  final List<TextSpan> results;
  final bool editable;
}

/// Measurements shared by all cards in one list, including its scroll offsets.
/// TextPainter uses the actual scaler rather than assuming linear font scaling.
class TipsCardLayout {
  const TipsCardLayout({
    this.carouselViewportFraction = viewportFraction,
    required this.mode,
    required this.choices,
    required this.cardExtent,
    required this.carouselHeight,
    required this.matchupWidth,
    required this.matchupHeight,
    required this.standardMinWidth,
    required this.compactMinWidth,
    required this.wideMinWidth,
    required this.headerExtent,
    required this.inlineRoundLabel,
  });

  final TipsCardMode mode;
  final double carouselViewportFraction;
  final TipsChoiceArrangement choices;
  final double cardExtent;
  final double carouselHeight;
  final double matchupWidth;
  final double matchupHeight;
  final double standardMinWidth;
  final double compactMinWidth;
  final double wideMinWidth;

  /// Whether the round header can sit its label beside the number rather
  /// than above it. A property of the header's own width, not of the card's
  /// arrangement: a standard card in landscape has the room for it.
  final bool inlineRoundLabel;

  /// Height of a round header at this geometry. The header's stats sit on
  /// one line where the width allows and stack where it does not, so a
  /// fixed height either clips the tall case or pads out the short one.
  final double headerExtent;

  static const double viewportFraction = 0.9;
  static const double standardTeamWidth = 135;

  /// Which line of the stacked matchup carries the "V": the shorter name's, since
  /// that is the line with room for it. The widget and the height measurement
  /// both ask this, so they cannot disagree about where it went. A tie goes to
  /// the home line.
  static bool markOnHomeLine({
    required double homeNameWidth,
    required double awayNameWidth,
  }) => homeNameWidth <= awayNameWidth;

  static double teamLogoSize(TextScaler scaler, TextTheme theme) {
    return scaledIconSize(scaler, theme, size: 25);
  }

  static double scaledIconSize(
    TextScaler scaler,
    TextTheme theme, {
    double size = 24,
  }) {
    final fontSize = theme.titleMedium?.fontSize ?? 16;
    return size * scaler.scale(fontSize) / fontSize;
  }

  /// Measures [cards] for a list [width] wide and picks the layout that fits:
  /// the mode, the choices' arrangement and every height the list needs.
  static TipsCardLayout measure({
    required double width,
    required TextScaler textScaler,
    required TextTheme textTheme,
    required TextDirection textDirection,
    required List<TipsCardContent> cards,
    bool percentStats = false,
  }) => TipsCardMeasurement(
    width: width,
    textScaler: textScaler,
    textTheme: textTheme,
    textDirection: textDirection,
    cards: cards,
    percentStats: percentStats,
  ).layout();
}
