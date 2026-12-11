import 'package:daufootytipping/theme_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A widget-state property the theme has to set.
WidgetStateProperty<T> _required<T>(WidgetStateProperty<T>? property) =>
    property ?? fail('The theme does not set this property');

void main() {
  testWidgets('every kind of button takes the card corner', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: withCardCornerButtons(ThemeData()),
        home: Scaffold(
          body: Column(
            children: [
              ElevatedButton(onPressed: () {}, child: const Text('elevated')),
              FilledButton(onPressed: () {}, child: const Text('filled')),
              OutlinedButton(onPressed: () {}, child: const Text('outlined')),
              TextButton(onPressed: () {}, child: const Text('text')),
            ],
          ),
        ),
      ),
    );

    for (final label in ['elevated', 'filled', 'outlined', 'text']) {
      final material = tester.widget<Material>(
        find
            .ancestor(of: find.text(label), matching: find.byType(Material))
            .first,
      );
      // Compared by corner alone: an outlined button's shape also carries its
      // outline.
      expect(
        (material.shape as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(kCardCornerRadius),
        reason: '$label button',
      );
    }
  });

  testWidgets('a button that sets its own shape keeps it', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: withCardCornerButtons(ThemeData()),
        home: Scaffold(
          body: ElevatedButton(
            style: ElevatedButton.styleFrom(
              shape: const RoundedRectangleBorder(),
            ),
            onPressed: () {},
            child: const Text('keypad'),
          ),
        ),
      ),
    );

    final material = tester.widget<Material>(
      find
          .ancestor(of: find.text('keypad'), matching: find.byType(Material))
          .first,
    );
    expect(material.shape, const RoundedRectangleBorder());
  });

  testWidgets('the shared panel colour is far more transparent in dark mode', (
    tester,
  ) async {
    late Color light;
    late Color dark;
    for (final brightness in [Brightness.light, Brightness.dark]) {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(platformBrightness: brightness),
          child: Builder(
            builder: (context) {
              final colour = appPanelColor(context);
              if (brightness == Brightness.light) {
                light = colour;
              } else {
                dark = colour;
              }
              return const SizedBox.shrink();
            },
          ),
        ),
      );
    }

    expect(light, kPanelLightColor);
    expect(dark, kPanelDarkColor);
    expect(dark.a, lessThan(light.a / 2));
  });

  testWidgets('text on the see-through panel is light in dark mode only', (
    tester,
  ) async {
    Future<Color?> panelTextColour(Brightness brightness) async {
      Color? colour;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(platformBrightness: brightness),
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                colour = appPanelTextTheme(context).titleMedium?.color;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      return colour;
    }

    final light = await panelTextColour(Brightness.light);
    final dark = await panelTextColour(Brightness.dark);

    expect(dark, Colors.white);
    expect(light, isNot(Colors.white), reason: 'the theme keeps its own text');
  });

  testWidgets('inner panels are dark in dark mode and untouched in light', (
    tester,
  ) async {
    Future<Color?> innerColour(Brightness brightness) async {
      Color? colour;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(platformBrightness: brightness),
          child: Builder(
            builder: (context) {
              colour = appInnerPanelColor(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      return colour;
    }

    expect(await innerColour(Brightness.light), isNull);
    expect(await innerColour(Brightness.dark), kInnerPanelDarkColor);
  });

  group('withNavGreenControls', () {
    Color? resolve(WidgetStateProperty<Color?>? property, WidgetState state) =>
        property?.resolve({state});

    for (final (brightness, green, onGreen) in [
      (Brightness.light, kControlGreenLight, kOnControlGreenLight),
      (Brightness.dark, kControlGreenDark, kOnControlGreenDark),
    ]) {
      test('switches, boxes and radios are the nav green, $brightness', () {
        final theme = withNavGreenControls(
          ThemeData(brightness: brightness, useMaterial3: true),
        );

        expect(
          resolve(theme.switchTheme.trackColor, WidgetState.selected),
          green,
        );
        expect(
          resolve(theme.switchTheme.thumbColor, WidgetState.selected),
          onGreen,
        );
        expect(
          resolve(theme.checkboxTheme.fillColor, WidgetState.selected),
          green,
        );
        expect(
          resolve(theme.radioTheme.fillColor, WidgetState.selected),
          green,
        );
        // The filled button is the same green, with the same dark text.
        final filled =
            theme.filledButtonTheme.style ?? fail('No filled button style');
        expect(_required(filled.backgroundColor).resolve({}), green);
        expect(_required(filled.foregroundColor).resolve({}), onGreen);
        expect(
          _required(filled.backgroundColor).resolve({WidgetState.disabled}),
          isNull,
        );
        // Off, they keep the theme's own look.
        expect(
          resolve(theme.switchTheme.trackColor, WidgetState.disabled),
          isNull,
        );
        // A ticked filter chip is the same green, tick and label included.
        expect(theme.chipTheme.selectedColor, green);
        expect(theme.chipTheme.checkmarkColor, onGreen);
        expect(theme.chipTheme.secondaryLabelStyle?.color, onGreen);
      });

      test(
        'a disabled control is not green even when it is on, $brightness',
        () {
          final theme = withNavGreenControls(
            ThemeData(brightness: brightness, useMaterial3: true),
          );
          final onAndDisabled = {WidgetState.selected, WidgetState.disabled};

          expect(
            _required(theme.switchTheme.trackColor).resolve(onAndDisabled),
            isNull,
          );
          expect(
            _required(theme.switchTheme.thumbColor).resolve(onAndDisabled),
            isNull,
          );
          expect(
            _required(theme.checkboxTheme.fillColor).resolve(onAndDisabled),
            isNull,
          );
          expect(
            _required(theme.checkboxTheme.checkColor).resolve(onAndDisabled),
            isNull,
          );
          expect(
            _required(theme.radioTheme.fillColor).resolve(onAndDisabled),
            isNull,
          );
          // Enabled, the tick keeps its colour on the green.
          expect(
            _required(theme.checkboxTheme.checkColor)
                .resolve({WidgetState.selected}),
            onGreen,
          );
        },
      );
    }
  });
}
