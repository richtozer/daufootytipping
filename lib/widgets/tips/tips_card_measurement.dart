import 'dart:math' as math;

import 'package:daufootytipping/widgets/tips/tips_card_layout.dart';
import 'package:flutter/material.dart';

/// What the five choices need across: the widest percentage label, and the
/// room for the paired (2 / 1 / 2) and the inline (one row) arrangements.
typedef _ChoiceWidths = ({
  double percentLabelWidth,
  double paired,
  double inline,
});

/// What the matchup needs across: the "V" with a logo either side, the one-row
/// matchup, the three-line matchup and the two-line matchup.
typedef _TeamWidths = ({
  double middle,
  double inline,
  double scaled,
  double compact,
});

/// The narrowest width each mode fits.
typedef _Breakpoints = ({double standard, double compact, double wide});

/// One pass of [TipsCardLayout.measure]: the text of every card in a list,
/// measured with the real scaler, and the layout that fits it.
class TipsCardMeasurement {
  /// Measures [cards] for a list [width] wide.
  TipsCardMeasurement({
    required double width,
    required TextScaler textScaler,
    required TextTheme textTheme,
    required TextDirection textDirection,
    required List<TipsCardContent> cards,
    required bool percentStats,
  }) : _width = width,
       _textScaler = textScaler,
       _textTheme = textTheme,
       _textDirection = textDirection,
       _cards = cards,
       _percentStats = percentStats,
       _label = textTheme.labelLarge ?? const TextStyle(fontSize: 14),
       _info = textTheme.labelSmall ?? const TextStyle(fontSize: 11),
       _body = textTheme.bodyMedium ?? const TextStyle(fontSize: 14),
       _labels = cards.expand((card) => card.choiceLabels).toSet(),
       _logoSize = TipsCardLayout.teamLogoSize(textScaler, textTheme),
       _trophySize = TipsCardLayout.scaledIconSize(
         textScaler,
         textTheme,
         size: 18,
       );

  final double _width;
  final TextScaler _textScaler;
  final TextTheme _textTheme;
  final TextDirection _textDirection;
  final List<TipsCardContent> _cards;
  final bool _percentStats;
  final TextStyle _label;
  final TextStyle _info;
  final TextStyle _body;
  final Set<String> _labels;
  final double _logoSize;
  final double _trophySize;

  /// Reuses repeated labels within this measurement pass.
  final Map<(TextSpan, double), Size> _measured = {};

  double get _trophyGrowth => math.max(0.0, _trophySize - 18);

  Size _span(TextSpan text, [double maxWidth = .infinity]) {
    final key = (text, maxWidth);
    final cached = _measured[key];
    if (cached != null) return cached;
    final painter = TextPainter(
      text: text,
      textScaler: _textScaler,
      textDirection: _textDirection,
    );
    setBadgeDimensions(painter);
    painter.layout(maxWidth: math.max(1, maxWidth));
    final size = painter.size;
    painter.dispose();
    _measured[key] = size;
    return size;
  }

  Size _text(String text, TextStyle style, [double maxWidth = .infinity]) =>
      _span(TextSpan(text: text, style: style), maxWidth);

  /// The layout that fits these cards at this width.
  TipsCardLayout layout() {
    final choices = _choiceWidths();
    final teams = _teamWidths();
    final breakpoints = _breakpoints(choices, teams);
    final mode = _modeFor(breakpoints, teams.scaled, choices.inline);
    final matchupWidth = switch (mode) {
      TipsCardMode.wide => teams.inline,
      TipsCardMode.compact => teams.compact,
      TipsCardMode.standard || TipsCardMode.stacked => teams.scaled,
    };
    final carouselWidth = mode == TipsCardMode.stacked
        ? _width - 8
        : _width - 8 - matchupWidth;
    // All layouts prioritise content width over the empty neighbouring strip.
    const fraction = TipsCardLayout.viewportFraction;
    final panelWidth = math.max(1.0, carouselWidth * fraction - 24);
    final arrangement = _arrangementFor(mode, carouselWidth, choices);
    final choiceHeight = _choiceHeight(
      arrangement,
      _chipHeight(mode, panelWidth, choices.percentLabelWidth),
      panelWidth,
    );
    // Inner card margins are 8 px; results add 2 px padding on each side.
    final panelHeight = _panelHeight(
      choiceHeight,
      panelWidth,
      carouselWidth * fraction - 12,
    );
    final teamWidth = mode == TipsCardMode.stacked
        ? _width - 16
        : matchupWidth - 8;
    final matchupHeight = _matchupHeight(
      mode,
      mode == TipsCardMode.wide
          ? (matchupWidth - teams.middle) / 2 - 8
          : teamWidth,
      teamWidth,
    );
    final header = _header(mode);

    // Measured, not floored. The standard arrangement was held to a legacy
    // 128 whatever it contained. In portrait the chips and the info panel
    // fill that on their own, so the floor never bound; in landscape, with
    // the chips now on one row, it was padding every card by the two rows it
    // had stopped needing. The chips keep their own room regardless --
    // panelHeight starts from choiceHeight.
    final carouselHeight = math.max(
      panelHeight,
      mode == TipsCardMode.stacked ? 0.0 : matchupHeight,
    );
    return TipsCardLayout(
      carouselViewportFraction: fraction,
      mode: mode,
      choices: arrangement,
      cardExtent:
          carouselHeight +
          8 +
          (mode == TipsCardMode.stacked ? matchupHeight : 0),
      carouselHeight: carouselHeight,
      matchupWidth: matchupWidth,
      matchupHeight: matchupHeight,
      standardMinWidth: breakpoints.standard,
      compactMinWidth: breakpoints.compact,
      wideMinWidth: breakpoints.wide,
      headerExtent: header.extent,
      inlineRoundLabel: header.inlineRoundLabel,
    );
  }

  _ChoiceWidths _choiceWidths() {
    final chipWidths = List.generate(
      5,
      (index) => _cards.fold<double>(
        0,
        (width, card) =>
            math.max(width, _text(card.choiceLabels[index], _label).width + 22),
      ),
    );
    // Include the result trophy and a loaded percentage's full footprint.
    final percentLabelWidth = math.max(
      _text('100.0%', _label).width,
      _labels.fold<double>(
        0,
        (width, text) => math.max(width, _text(text, _info).width),
      ),
    );
    final percentWidth = percentLabelWidth + 16;
    final pairedWidth =
        (_percentStats
            ? percentWidth * 2 + 48 + _trophyGrowth
            : math.max(
                chipWidths[0] + chipWidths[1],
                chipWidths[3] + chipWidths[4],
              )) +
        24;
    // A row of five percentage chips is their widths, the four 8 px gaps, the
    // row's 8 px either side, the result trophy's room in one of them, and the
    // card's margins: counted up, not rounded generously, so a card goes inline
    // as soon as the chips really fit.
    final inlineChoicesWidth = _percentStats
        ? percentWidth * 5 + 32 + 16 + _trophySize + 6 + 8 + 4
        : chipWidths.fold<double>(0, (a, b) => a + b) + 48 + 32;
    return (
      percentLabelWidth: percentLabelWidth,
      paired: pairedWidth,
      inline: inlineChoicesWidth,
    );
  }

  _TeamWidths _teamWidths() {
    final largestName = _cards.fold<double>(
      0,
      (value, card) => math.max(
        value,
        math.max(_span(card.home).width, _span(card.away).width),
      ),
    );
    final middleWidth = _logoSize * 2 + _text(' V ', _body).width;
    // Card margins, panel padding and chip border/rounding allowance are included.
    const standard = TipsCardLayout.standardTeamWidth;
    // 16 is the card's margin and the line's padding either side.
    final compactTeamWidth =
        _cards
            .fold<double>(
              0,
              (value, card) => math.max(value, _compactLineWidth(card)),
            )
            .ceilToDouble() +
        16;
    return (
      middle: middleWidth,
      inline: largestName * 2 + math.max(88.0, middleWidth + 16),
      scaled: math.max(standard, standard * _textScaler.scale(16) / 16),
      compact: compactTeamWidth,
    );
  }

  // The compact matchup is two lines, each a logo beside its name, with the
  // "V" on the shorter name's line. A live card has no logos, and its edit
  // pencil takes the "V"'s place. Its column is as wide as the longest of
  // those lines, so no name ever wraps and it is always exactly two lines.
  double _markWidthFor(TipsCardContent card) =>
      (card.editable
          ? TipsCardLayout.scaledIconSize(_textScaler, _textTheme)
          : _text('V', _body).width) +
      kStackedMarkGap;

  double _logoRoomFor(TipsCardContent card) =>
      card.editable ? 0.0 : _logoSize + kStackedLogoGap;

  double _compactLineWidth(TipsCardContent card) {
    final homeWidth = _span(card.home).width;
    final awayWidth = _span(card.away).width;
    final markOnHome = TipsCardLayout.markOnHomeLine(
      homeNameWidth: homeWidth,
      awayNameWidth: awayWidth,
    );
    final mark = _markWidthFor(card);
    return _logoRoomFor(card) +
        math.max(
          homeWidth + (markOnHome ? mark : 0),
          awayWidth + (markOnHome ? 0 : mark),
        );
  }

  _Breakpoints _breakpoints(_ChoiceWidths choices, _TeamWidths teams) {
    const fraction = TipsCardLayout.viewportFraction;
    return (
      standard: teams.scaled + choices.paired / fraction + 8,
      // Only where the carousel keeps room for its chips on one row. Past
      // that they fall to a grid, which costs more height than the matchup
      // saves.
      compact: teams.compact + choices.inline / fraction + 8,
      wide: teams.inline + choices.inline / fraction + 8,
    );
  }

  TipsCardMode _modeFor(
    _Breakpoints breakpoints,
    double scaledTeamWidth,
    double inlineChoicesWidth,
  ) {
    const fraction = TipsCardLayout.viewportFraction;
    final modeForWidth = _width >= breakpoints.wide
        ? TipsCardMode.wide
        : _width >= breakpoints.compact
        ? TipsCardMode.compact
        : _width >= breakpoints.standard
        ? TipsCardMode.standard
        : TipsCardMode.stacked;
    // A percentage card whose chips would be left in the 2 / 1 / 2 pyramid beside
    // the matchup goes to the stacked layout when that gives the chips a single
    // row: the matchup above, the five percentages below it.
    final bool stackedGivesInlineChips =
        _percentStats &&
        modeForWidth == TipsCardMode.standard &&
        (_width - 8 - scaledTeamWidth) * fraction < inlineChoicesWidth &&
        (_width - 8) * fraction >= inlineChoicesWidth;
    return stackedGivesInlineChips ? TipsCardMode.stacked : modeForWidth;
  }

  // Measured like the step below it rather than taken from the card's
  // arrangement: a standard card in landscape has room for one row of chips
  // and was given the 2/1/2 pyramid anyway, which costs two chip rows of
  // height the panel then has to carry.
  TipsChoiceArrangement _arrangementFor(
    TipsCardMode mode,
    double carouselWidth,
    _ChoiceWidths choices,
  ) {
    const fraction = TipsCardLayout.viewportFraction;
    // The legacy allowance exceeds the rendered plain paired row by 16 px
    // with the app's chip theme. Keep the legacy standard breakpoint, but use
    // the rendered footprint for stacked mode (covered by layout tests).
    final requiredPairedWidth = mode == TipsCardMode.stacked && !_percentStats
        ? choices.paired - 16
        : choices.paired;
    return carouselWidth * fraction >= choices.inline
        ? TipsChoiceArrangement.inline
        : carouselWidth * fraction >= requiredPairedWidth
        ? TipsChoiceArrangement.paired
        : TipsChoiceArrangement.vertical;
  }

  double _chipHeight(
    TipsCardMode mode,
    double panelWidth,
    double percentLabelWidth,
  ) {
    if (_percentStats) {
      return math.max(
        _trophySize + 16,
        math.max(48.0, _percentageHeight(panelWidth, percentLabelWidth)),
      );
    }
    // Normal chips retain their existing visible dimensions; adaptive chips
    // reserve at least 48 logical pixels per row for larger text/touch access.
    final textHeight = _labels.fold<double>(
      0,
      (height, text) => math.max(height, _text(text, _label).height),
    );
    return mode == TipsCardMode.standard
        ? math.max(32.0, textHeight + 16)
        : math.max(48.0, textHeight + 16);
  }

  double _percentageHeight(double panelWidth, double percentLabelWidth) {
    final percentageContentWidth = math.min(
      percentLabelWidth,
      math.max(1.0, panelWidth - 72 - _trophyGrowth),
    );
    return math.max(
          20.0,
          _text('100.0%', _label, percentageContentWidth).height,
        ) +
        2 +
        _labels.fold<double>(
          0,
          (height, text) => math.max(
            height,
            _text(text, _info, percentageContentWidth).height,
          ),
        ) +
        16;
  }

  double _choiceHeight(
    TipsChoiceArrangement arrangement,
    double chipHeight,
    double panelWidth,
  ) => switch (arrangement) {
    TipsChoiceArrangement.inline => chipHeight + 8,
    TipsChoiceArrangement.paired => chipHeight * 3 + 8,
    TipsChoiceArrangement.vertical =>
      5.0 *
              math.max(
                chipHeight,
                _labels.fold<double>(
                      0,
                      (height, text) => math.max(
                        height,
                        _text(text, _label, panelWidth - 24).height,
                      ),
                    ) +
                    16,
              ) +
          24,
  };

  double _panelHeight(
    double choiceHeight,
    double panelWidth,
    double resultWidth,
  ) {
    if (_percentStats) return choiceHeight;
    return _cards.fold<double>(
      choiceHeight,
      (height, card) => math.max(
        height,
        math.max(
          _resultHeight(card, resultWidth),
          _text(card.info, _info, panelWidth).height + 24,
        ),
      ),
    );
  }

  double _resultHeight(TipsCardContent card, double resultWidth) {
    if (card.results.isEmpty) return 0;
    // Match Wrap's actual runs, including the 12 px gap between groups.
    // Every mode wraps now, and a width with room for only one per run
    // gives back the same total the plain column used to.
    var total = 8.0;
    var runWidth = 0.0;
    var runHeight = 0.0;
    for (final row in card.results) {
      final size = _span(row, resultWidth);
      final itemWidth = size.width + 4;
      if (runWidth > 0 && runWidth + 12 + itemWidth > resultWidth + 4) {
        total += runHeight;
        runWidth = 0;
        runHeight = 0;
      }
      runWidth += (runWidth == 0 ? 0 : 12) + itemWidth;
      runHeight = math.max(runHeight, size.height + 4);
    }
    return total + runHeight;
  }

  /// The tallest matchup in the list. [nameWidth] is the room a name has in
  /// the one-row and three-line matchups, [teamWidth] the matchup's own.
  double _matchupHeight(TipsCardMode mode, double nameWidth, double teamWidth) {
    // The stacked and compact matchups are two lines of the same layout.
    final twoLines =
        mode == TipsCardMode.stacked || mode == TipsCardMode.compact;
    return _cards.fold<double>(
      0,
      (height, card) => math.max(
        height,
        twoLines
            ? _twoLineMatchupHeight(card, teamWidth)
            : _namesMatchupHeight(card, mode == TipsCardMode.wide, nameWidth),
      ),
    );
  }

  double _twoLineMatchupHeight(TipsCardContent card, double teamWidth) {
    final markWidth = _markWidthFor(card);
    final logoRoom = _logoRoomFor(card);
    final markOnHome = TipsCardLayout.markOnHomeLine(
      homeNameWidth: _span(card.home).width,
      awayNameWidth: _span(card.away).width,
    );
    double line(TextSpan name, bool hasMark) {
      final room = teamWidth - 8 - logoRoom - (hasMark ? markWidth : 0);
      return math.max(
        card.editable ? 0.0 : _logoSize,
        _span(name, room).height,
      );
    }

    return line(card.home, markOnHome) + line(card.away, !markOnHome) + 16;
  }

  /// The one-row matchup when [wide], the three-line one otherwise.
  double _namesMatchupHeight(
    TipsCardContent card,
    bool wide,
    double nameWidth,
  ) {
    final middleHeight = card.editable
        ? TipsCardLayout.scaledIconSize(_textScaler, _textTheme)
        : math.max(_logoSize, _text(' V ', _body).height);
    final homeHeight = _span(card.home, nameWidth).height;
    final awayHeight = _span(card.away, nameWidth).height;
    return wide
        ? math.max(math.max(homeHeight, awayHeight), middleHeight) + 16
        : homeHeight + awayHeight + middleHeight + 16;
  }

  /// The round header: the label beside its number where the header itself
  /// has the room, stacked otherwise; its stats on one line when they fit.
  ({double extent, bool inlineRoundLabel}) _header(TipsCardMode mode) {
    final roundLabel = _text('Round', _body);
    final roundNumber = _span(
      TextSpan(text: '88', style: _body.copyWith(fontSize: 30)),
    );
    final headerStat = _text('UPS/Margins: 88 / 88', _body);
    final headerStatsWidth = headerStat.width * 3 + 32;
    // Asked of the header rather than of the card's arrangement: a standard
    // card in landscape has the width for this even though its own layout is
    // not the inline one. Going inline widens the round block past the 86 it
    // is held to when stacked, which comes out of the stats' room -- so only
    // where they can still manage a single line. Trading two header lines for
    // three is no saving.
    final roundInlineWidth = roundLabel.width + 6 + roundNumber.width;
    // Only for the arrangements with width to spare, so the familiar portrait
    // header, with Round stacked over its number, is unchanged.
    final inlineRoundLabel =
        (mode == TipsCardMode.wide || mode == TipsCardMode.compact) &&
        headerStatsWidth + kStackedRoundBlockWidth + roundInlineWidth <=
            _width - 8;
    final headerRound = inlineRoundLabel
        ? math.max(roundLabel.height, roundNumber.height)
        : roundLabel.height + roundNumber.height;
    final headerRoom =
        _width - 8 - 172 - (inlineRoundLabel ? roundInlineWidth - 86 : 0);
    final headerStats = headerStatsWidth <= headerRoom
        ? headerStat.height
        : headerStat.height * 3;
    // The league badge sets the floor: the header draws it at 50, the AFL
    // mark 10 taller than that, plus 12 of room for the outstanding count.
    const headerBadge = 50.0 + 10 + 12;
    return (
      extent: math.max(math.max(headerRound, headerStats), headerBadge) + 28,
      inlineRoundLabel: inlineRoundLabel,
    );
  }
}
