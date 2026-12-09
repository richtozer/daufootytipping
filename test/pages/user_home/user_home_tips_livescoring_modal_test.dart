import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_livescoring_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Tip _tip() => Tip(
  game: Game(
    dbkey: 'nrl-01-001',
    league: League.nrl,
    homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
    awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
    location: 'Stadium',
    startTimeUTC: DateTime.now().toUtc().subtract(const Duration(minutes: 30)),
    fixtureRoundNumber: 1,
    fixtureMatchNumber: 1,
    scoring: Scoring(),
  ),
  tipper: Tipper(
    dbkey: 'tipper-1',
    compsPaidFor: const [],
    authuid: 'auth-1',
    email: 'tipper@example.com',
    name: 'Tipper',
    tipperRole: TipperRole.tipper,
  ),
  tip: GameResult.a,
  submittedTimeUTC: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
);

Finder _keyFinder(String digit) =>
    find.byKey(ValueKey<String>('keypad-$digit'));

ElevatedButton _key(WidgetTester tester, String digit) =>
    tester.widget<ElevatedButton>(_keyFinder(digit));

void main() {
  testWidgets('the keypad stays off until a team is chosen, then enters its '
      'score', (tester) async {
    tester.view.physicalSize = const Size(600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: LiveScoringModal(_tip()))),
    );

    for (var digit = 0; digit <= 9; digit++) {
      expect(_key(tester, '$digit').onPressed, isNull, reason: 'key $digit');
    }

    await tester.tap(find.widgetWithText(ElevatedButton, 'Home'));
    await tester.pump();
    for (var digit = 0; digit <= 9; digit++) {
      expect(_key(tester, '$digit').onPressed, isNotNull, reason: 'key $digit');
    }

    await tester.tap(_keyFinder('2'));
    await tester.pump();
    await tester.tap(_keyFinder('1'));
    await tester.pump();

    expect(
      find.descendant(
        of: find.widgetWithText(ElevatedButton, 'Home'),
        matching: find.text('21'),
      ),
      findsOneWidget,
    );
  });
}
