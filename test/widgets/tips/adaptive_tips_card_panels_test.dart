import 'package:carousel_slider/carousel_slider.dart';
import 'package:daufootytipping/dev/adaptive_tips_samples.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/tips/adaptive_tips_card.dart';
import 'package:daufootytipping/widgets/tips/tips_card_layout.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/load_tips_fonts.dart';

/// The card's tip, percentage and result panels, in light and dark, and its
/// keyboard navigation.
void main() {
  setUpAll(loadTipsFonts);

  final theme = ThemeData.localize(
    FlexThemeData.light(scheme: FlexScheme.green),
    Typography.englishLike2021,
  );

  TipsCardDisplay cardFor({
    TipsStatus status = TipsStatus.upcoming,
    GameResult? selected,
    GameResult? result,
    List<double>? percentages,
    bool saving = false,
    bool defaultTip = false,
  }) {
    final sample = tipsSamples(selections: {}, saving: {}).first;
    return TipsCardDisplay(
      id: 'panels',
      home: sample.home,
      away: sample.away,
      league: sample.league,
      info: sample.info,
      status: status,
      selected: selected,
      result: result,
      points: '2 / 2',
      average: '1.0 / 2',
      percentages: percentages,
      saving: saving,
      defaultTip: defaultTip,
    );
  }

  Future<void> pumpCard(
    WidgetTester tester,
    TipsCardDisplay card, {
    TipsPanel panel = TipsPanel.tips,
    bool dark = false,
    ValueChanged<GameResult>? onTip,
    ValueChanged<TipsPanel>? onPanelChanged,
  }) async {
    final bool percentStats = panel == TipsPanel.percentages;
    final layout = TipsCardLayout.measure(
      width: 390,
      textScaler: TextScaler.noScaling,
      textTheme: theme.textTheme,
      textDirection: TextDirection.ltr,
      cards: [card.content(theme.textTheme)],
      percentStats: percentStats,
    );
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    if (dark) {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: AdaptiveTipsCard(
            data: card,
            layout: layout,
            activePanel: panel,
            percentStats: percentStats,
            onPanelChanged: onPanelChanged ?? (_) {},
            onTip: onTip ?? (_) {},
          ),
        ),
      ),
    );
    // A saving card's spinner never settles.
    if (card.saving) {
      await tester.pump();
    } else {
      await tester.pumpAndSettle();
    }
  }

  String label(GameResult result) => cardFor().label(result);

  ChoiceChip chip(WidgetTester tester, String label) =>
      tester.widget<ChoiceChip>(
        find.ancestor(of: find.text(label), matching: find.byType(ChoiceChip)),
      );

  testWidgets('a tap on a choice tips it', (tester) async {
    GameResult? tipped;
    await pumpCard(tester, cardFor(), onTip: (result) => tipped = result);

    await tester.tap(find.text(label(GameResult.b)));
    await tester.pump();

    expect(tipped, GameResult.b);
  });

  testWidgets('dark chips are solid, the chosen one picked out', (
    tester,
  ) async {
    await pumpCard(tester, cardFor(selected: GameResult.b), dark: true);

    final chosen = chip(tester, label(GameResult.b));
    final other = chip(tester, label(GameResult.a));
    expect(chosen.selected, isTrue);
    expect(
      chosen.color?.resolve({WidgetState.selected}),
      selectedTipColor(true),
    );
    expect(other.color?.resolve(<WidgetState>{}), kChipDarkColor);
    expect(chosen.surfaceTintColor, Colors.transparent);
    expect(chosen.selectedColor, isNull);
    expect(chosen.labelStyle?.color, Colors.white);
  });

  testWidgets('light chips keep the theme, with the chosen one green', (
    tester,
  ) async {
    await pumpCard(tester, cardFor(selected: GameResult.b));

    final chosen = chip(tester, label(GameResult.b));
    expect(chosen.color, isNull);
    expect(chosen.selectedColor, selectedTipColor(false));
    expect(chosen.labelStyle, isNull);
  });

  testWidgets('while a tip saves, the choices are held under a spinner', (
    tester,
  ) async {
    var tips = 0;
    await pumpCard(tester, cardFor(saving: true), onTip: (_) => tips++);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(chip(tester, label(GameResult.a)).onSelected, isNull);
    await tester.tap(find.text(label(GameResult.a)), warnIfMissed: false);
    await tester.pump();
    expect(tips, 0);
  });

  testWidgets('percentages read, mark the result, and cannot be tipped', (
    tester,
  ) async {
    var tips = 0;
    await pumpCard(
      tester,
      cardFor(
        status: TipsStatus.finalScore,
        result: GameResult.a,
        percentages: [40, 30, 20, 7.5, 2.5],
      ),
      panel: TipsPanel.percentages,
      onTip: (_) => tips++,
    );

    expect(find.text('40.0%'), findsOneWidget);
    expect(find.text('2.5%'), findsOneWidget);
    expect(find.byIcon(gameResultIcon), findsOneWidget);
    // Enabled, so not faded, but inert: taps pass it by, and focus skips it.
    final chipFinder = find.ancestor(
      of: find.text(label(GameResult.a)),
      matching: find.byType(ChoiceChip),
    );
    expect(chip(tester, label(GameResult.a)).onSelected, isNotNull);
    final hits = tester.hitTestOnBinding(tester.getCenter(chipFinder)).path;
    final chipBox = tester.renderObject(chipFinder);
    expect(hits.any((entry) => entry.target == chipBox), isFalse);
    expect(
      Focus.of(tester.element(chipFinder)).descendantsAreFocusable,
      isFalse,
    );
    await tester.tap(find.text('40.0%'), warnIfMissed: false);
    expect(tips, 0);
  });

  testWidgets('percentages not yet known show a question mark', (tester) async {
    await pumpCard(tester, cardFor(), panel: TipsPanel.percentages);

    expect(find.text('?'), findsNWidgets(TipsCardDisplay.options.length));
  });

  testWidgets('a default tip is lighter orange in dark mode', (tester) async {
    await pumpCard(
      tester,
      cardFor(
        status: TipsStatus.finalScore,
        selected: GameResult.d,
        result: GameResult.d,
        defaultTip: true,
      ),
      panel: TipsPanel.result,
      dark: true,
    );

    expect(
      tester.widget<Icon>(find.byIcon(Icons.info_outline)).color,
      Colors.orange.shade300,
    );
  });

  testWidgets('the arrow keys move between panels', (tester) async {
    final panels = <TipsPanel>[];
    await pumpCard(tester, cardFor(), onPanelChanged: panels.add);
    Focus.of(tester.element(find.byType(CarouselSlider))).requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();

    expect(panels, [TipsPanel.info, TipsPanel.tips]);
  });
}
