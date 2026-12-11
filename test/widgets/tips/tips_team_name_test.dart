import 'package:daufootytipping/widgets/tips/adaptive_tips_card.dart';
import 'package:daufootytipping/widgets/tips/tips_team_name.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/load_tips_fonts.dart';

void main() {
  setUpAll(loadTipsFonts);

  const style = TextStyle(fontFamily: 'Roboto', fontSize: 16);

  Future<Text> pumpName(
    WidgetTester tester,
    String name, {
    required double height,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 120,
            height: height,
            child: TipsTeamName(TextSpan(text: name, style: style)),
          ),
        ),
      ),
    );
    return tester.widget<Text>(find.byType(Text));
  }

  testWidgets('a name that fits is never cut short', (tester) async {
    final text = await pumpName(tester, 'Bulldogs', height: 100);
    expect(text.maxLines, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a finals placeholder ends where the height does', (
    tester,
  ) async {
    // Three lines at this width, with room for two.
    final text = await pumpName(
      tester,
      '88th Highest-ranked WF Winner',
      height: 45,
    );
    expect(text.maxLines, 2);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(Text)).height, lessThanOrEqualTo(45));
  });

  testWidgets('keeps one line when not even that fits', (tester) async {
    final text = await pumpName(
      tester,
      '88th Highest-ranked WF Winner',
      height: 5,
    );
    expect(text.maxLines, 1);
  });

  testWidgets('a two-line name beside a one-line one keeps its two lines', (
    tester,
  ) async {
    const twoLines = TextSpan(text: 'Western Bulldogs', style: style);
    const oneLine = TextSpan(text: 'Swans', style: style);
    // Each name has the column's width less its 4 either side.
    double needed(TextSpan text) {
      final painter = TextPainter(
        text: text,
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 120 - 8);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    expect(needed(twoLines), greaterThan(needed(oneLine) * 1.5));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 120,
            // Just what the two names need, as the card is measured.
            height: needed(twoLines) + needed(oneLine) + 1,
            child: TipsNamesColumn(
              home: TipsNameLine.padded(twoLines),
              away: TipsNameLine.padded(oneLine),
            ),
          ),
        ),
      ),
    );

    final names = tester.widgetList<Text>(find.byType(Text)).toList();
    expect(names.map((text) => text.maxLines), [null, null]);
    expect(tester.takeException(), isNull);
  });

  /// The height [text] needs at the column's width, less its 4 either side.
  double needed(TextSpan text) {
    final painter = TextPainter(
      text: text,
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 120 - 8);
    final height = painter.height;
    painter.dispose();
    return height;
  }

  testWidgets('a real name beside a long placeholder keeps all it needs', (
    tester,
  ) async {
    const placeholder = TextSpan(
      text: 'Highest-ranked Qualifying Final Loser',
      style: style,
    );
    const real = TextSpan(text: 'Swans', style: style);
    expect(needed(placeholder), greaterThan(needed(real) * 2.5));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 120,
            // Room for two lines between them.
            height: 2 * needed(real) + 1,
            child: TipsNamesColumn(
              home: TipsNameLine.padded(placeholder),
              away: TipsNameLine.padded(real),
            ),
          ),
        ),
      ),
    );

    final names = tester.widgetList<Text>(find.byType(Text)).toList();
    expect(names.last.maxLines, isNull, reason: 'the real name, whole');
    expect(names.first.maxLines, 1, reason: 'the placeholder, cut short');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a line keeps its minimum height beside a long placeholder', (
    tester,
  ) async {
    const placeholder = TextSpan(
      text: 'Highest-ranked Qualifying Final Loser',
      style: style,
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 120,
            height: 70,
            child: TipsNamesColumn(
              home: const TipsNameLine(
                text: TextSpan(text: 'Swans', style: style),
                // A logo beside the name.
                minHeight: 30,
                child: SizedBox(key: Key('logoLine'), height: 30),
              ),
              away: TipsNameLine.padded(placeholder),
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byKey(const Key('logoLine'))).height,
      greaterThanOrEqualTo(30),
    );
  });

  group('TipsStackedTeams', () {
    Widget stackedHost(Widget child) {
      return MaterialApp(
        home: Scaffold(
          body: Center(child: SizedBox(width: 260, height: 120, child: child)),
        ),
      );
    }

    testWidgets(
      'places the V mark after the home name when home is shorter than away',
      (tester) async {
        await tester.pumpWidget(
          stackedHost(
            TipsStackedTeams(
              home: const TipsTeamDisplay('CATS', 'afl-cats'),
              away: const TipsTeamDisplay('BRISBANE LIONS', 'afl-lions'),
              editable: false,
              logo: (team) => Text('LOGO:${team.teamDbKey}'),
            ),
          ),
        );

        expect(find.text('LOGO:afl-cats'), findsOneWidget);
        expect(find.text('LOGO:afl-lions'), findsOneWidget);
        expect(find.text('V'), findsOneWidget);

        final catsPos = tester.getCenter(find.text('CATS'));
        final vPos = tester.getCenter(find.text('V'));
        final lionsPos = tester.getCenter(find.text('BRISBANE LIONS'));

        expect((vPos.dy - catsPos.dy).abs(), lessThan(4));
        expect(vPos.dx, greaterThan(catsPos.dx));
        expect(vPos.dy, lessThan(lionsPos.dy));
      },
    );

    testWidgets(
      'places the V mark before the away name when away is shorter than home',
      (tester) async {
        await tester.pumpWidget(
          stackedHost(
            TipsStackedTeams(
              home: const TipsTeamDisplay('BRISBANE LIONS', 'afl-lions'),
              away: const TipsTeamDisplay('CATS', 'afl-cats'),
              editable: false,
              logo: (team) => Text('LOGO:${team.teamDbKey}'),
            ),
          ),
        );

        final catsLogoPos = tester.getCenter(find.text('LOGO:afl-cats'));
        final catsPos = tester.getCenter(find.text('CATS'));
        final vPos = tester.getCenter(find.text('V'));
        final lionsPos = tester.getCenter(find.text('BRISBANE LIONS'));

        expect((vPos.dy - catsPos.dy).abs(), lessThan(4));
        expect(vPos.dx, lessThan(catsLogoPos.dx));
        expect(vPos.dy, greaterThan(lionsPos.dy));
      },
    );

    testWidgets('replaces logos and V with an edit icon when editable', (
      tester,
    ) async {
      await tester.pumpWidget(
        stackedHost(
          TipsStackedTeams(
            home: const TipsTeamDisplay('CATS', 'afl-cats', score: 80),
            away: const TipsTeamDisplay(
              'BRISBANE LIONS',
              'afl-lions',
              score: 72,
            ),
            editable: true,
            logo: (team) => Text('LOGO:${team.teamDbKey}'),
          ),
        ),
      );

      expect(find.byIcon(Icons.edit), findsOneWidget);
      expect(find.text('V'), findsNothing);
      expect(find.text('LOGO:afl-cats'), findsNothing);
      expect(find.text('LOGO:afl-lions'), findsNothing);
      expect(find.textContaining('CATS'), findsOneWidget);
      expect(find.textContaining('BRISBANE LIONS'), findsOneWidget);
    });
  });
}
