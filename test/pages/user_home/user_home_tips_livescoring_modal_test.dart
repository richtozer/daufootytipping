import 'dart:async';

import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_livescoring_modal.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockStatsViewModel extends Mock implements StatsViewModel {}

Tip _tip({Scoring? scoring}) => Tip(
  game: Game(
    dbkey: 'nrl-01-001',
    league: League.nrl,
    homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
    awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
    location: 'Stadium',
    startTimeUTC: DateTime.now().toUtc().subtract(const Duration(minutes: 30)),
    fixtureRoundNumber: 1,
    fixtureMatchNumber: 1,
    scoring: scoring ?? Scoring(),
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
  setUpAll(() => registerFallbackValue(_tip()));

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

  group('entering and saving a score', () {
    late _MockStatsViewModel stats;
    late Tip tip;

    setUp(() async {
      await di.reset();
      final comps = _MockDAUCompsViewModel();
      stats = _MockStatsViewModel();
      when(() => comps.statsViewModel).thenReturn(stats);
      di.registerSingleton<DAUCompsViewModel>(comps);
      tip = _tip();
    });
    tearDown(di.reset);

    /// Opens the modal on a page of its own, so closing it can be seen.
    Future<void> open(WidgetTester tester, {Tip? shown}) async {
      tester.view.physicalSize = const Size(600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) =>
                      Scaffold(body: LiveScoringModal(shown ?? tip)),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Finder teamButton(String team) => find.widgetWithText(ElevatedButton, team);

    String scoreOf(WidgetTester tester, String team) =>
        tester
            .widgetList<Text>(
              find.descendant(
                of: teamButton(team),
                matching: find.byType(Text),
              ),
            )
            .last
            .data ??
        fail('The $team button shows no score');

    Future<void> press(WidgetTester tester, Finder target) async {
      await tester.tap(target);
      await tester.pump();
    }

    Future<void> type(WidgetTester tester, String digits) async {
      for (final digit in digits.split('')) {
        await press(tester, _keyFinder(digit));
      }
    }

    Finder backspace() => find.byIcon(Icons.backspace);

    ElevatedButton submitButton(WidgetTester tester) => tester.widget(
      find.ancestor(
        of: find.text('Submit'),
        matching: find.byType(ElevatedButton),
      ),
    );

    testWidgets('a score keeps a single leading zero', (tester) async {
      await open(tester);
      await press(tester, teamButton('Home'));
      await type(tester, '00');
      expect(scoreOf(tester, 'Home'), '0');
      await type(tester, '53');
      expect(scoreOf(tester, 'Home'), '53');
    });

    testWidgets('typing over the score the game already has replaces it', (
      tester,
    ) async {
      await open(
        tester,
        shown: _tip(scoring: Scoring(homeTeamScore: 10, awayTeamScore: 6)),
      );
      expect(scoreOf(tester, 'Home'), '10');
      await press(tester, teamButton('Home'));
      // The starting score cannot be backspaced, only typed over.
      await press(tester, backspace());
      expect(scoreOf(tester, 'Home'), '10');
      await type(tester, '4');
      expect(scoreOf(tester, 'Home'), '4');
    });

    testWidgets('backspace takes the last digit, down to 0', (tester) async {
      await open(tester);
      await press(tester, teamButton('Home'));
      await type(tester, '12');
      await press(tester, backspace());
      expect(scoreOf(tester, 'Home'), '1');
      await press(tester, backspace());
      expect(scoreOf(tester, 'Home'), '0');
      await press(tester, backspace());
      expect(scoreOf(tester, 'Home'), '0');

      await press(tester, teamButton('Away'));
      await type(tester, '45');
      await press(tester, backspace());
      expect(scoreOf(tester, 'Away'), '4');
      expect(scoreOf(tester, 'Home'), '0');
    });

    testWidgets('backspace is grey and does nothing until a team is chosen', (
      tester,
    ) async {
      await open(tester);
      expect(tester.widget<Icon>(backspace()).color, Colors.grey);
      await press(tester, backspace());
      expect(scoreOf(tester, 'Home'), '0');
      await press(tester, teamButton('Away'));
      expect(tester.widget<Icon>(backspace()).color, Colors.lightGreen);
    });

    testWidgets('the chosen team is highlighted and takes the digits', (
      tester,
    ) async {
      await open(tester);
      Color? background(String team) => tester
          .widget<ElevatedButton>(teamButton(team))
          .style
          ?.backgroundColor
          ?.resolve({});
      expect(background('Home'), isNull);
      expect(background('Away'), isNull);

      await press(tester, teamButton('Away'));
      expect(background('Away'), Colors.lightGreen[200]);
      expect(background('Home'), isNull);
      await type(tester, '7');
      expect(scoreOf(tester, 'Away'), '7');
      expect(scoreOf(tester, 'Home'), '0');

      await press(tester, teamButton('Home'));
      expect(background('Home'), Colors.lightGreen[200]);
      expect(background('Away'), isNull);
    });

    testWidgets('Submit stays off until a score changes, then saves and '
        'closes', (tester) async {
      when(
        () => stats.submitLiveScores(
          tip: any(named: 'tip'),
          homeScore: any(named: 'homeScore'),
          awayScore: any(named: 'awayScore'),
          originalHomeScore: any(named: 'originalHomeScore'),
          originalAwayScore: any(named: 'originalAwayScore'),
        ),
      ).thenAnswer((_) async {});
      await open(tester);
      expect(submitButton(tester).onPressed, isNull);

      await press(tester, teamButton('Away'));
      await type(tester, '7');
      expect(submitButton(tester).onPressed, isNotNull);
      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();

      verify(
        () => stats.submitLiveScores(
          tip: tip,
          homeScore: '0',
          awayScore: '7',
          originalHomeScore: '0',
          originalAwayScore: '0',
        ),
      ).called(1);
      expect(find.byType(LiveScoringModal), findsNothing);
    });

    testWidgets('while saving, Submit shows a spinner and is off', (
      tester,
    ) async {
      final saving = Completer<void>();
      when(
        () => stats.submitLiveScores(
          tip: any(named: 'tip'),
          homeScore: any(named: 'homeScore'),
          awayScore: any(named: 'awayScore'),
          originalHomeScore: any(named: 'originalHomeScore'),
          originalAwayScore: any(named: 'originalAwayScore'),
        ),
      ).thenAnswer((_) => saving.future);
      await open(tester);
      await press(tester, teamButton('Home'));
      await type(tester, '3');
      await press(tester, find.text('Submit'));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Submit'), findsNothing);
      final button = tester.widget<ElevatedButton>(
        find.ancestor(
          of: find.byType(CircularProgressIndicator),
          matching: find.byType(ElevatedButton),
        ),
      );
      expect(button.onPressed, isNull);

      saving.complete();
      await tester.pumpAndSettle();
      expect(find.byType(LiveScoringModal), findsNothing);
    });

    testWidgets('a refused save says why and leaves the modal open', (
      tester,
    ) async {
      when(
        () => stats.submitLiveScores(
          tip: any(named: 'tip'),
          homeScore: any(named: 'homeScore'),
          awayScore: any(named: 'awayScore'),
          originalHomeScore: any(named: 'originalHomeScore'),
          originalAwayScore: any(named: 'originalAwayScore'),
        ),
      ).thenAnswer(
        (_) async => throw FirebaseException(
          plugin: 'firebase_database',
          code: 'permission-denied',
        ),
      );
      await open(tester);
      await press(tester, teamButton('Home'));
      await type(tester, '3');
      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();

      expect(find.textContaining('may not have started yet'), findsOneWidget);
      expect(find.byType(LiveScoringModal), findsOneWidget);
      expect(submitButton(tester).onPressed, isNotNull);
    });

    void stubSave(Future<void> Function() answer) => when(
      () => stats.submitLiveScores(
        tip: any(named: 'tip'),
        homeScore: any(named: 'homeScore'),
        awayScore: any(named: 'awayScore'),
        originalHomeScore: any(named: 'originalHomeScore'),
        originalAwayScore: any(named: 'originalAwayScore'),
      ),
    ).thenAnswer((_) => answer());

    for (final fails in [false, true]) {
      testWidgets('a save that ${fails ? 'fails' : 'finishes'} after Cancel '
          'does nothing more', (tester) async {
        final saving = Completer<void>();
        stubSave(() => saving.future);
        await open(tester);
        await press(tester, teamButton('Home'));
        await type(tester, '3');
        await press(tester, find.text('Submit'));
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.byType(LiveScoringModal), findsNothing);

        if (fails) {
          saving.completeError(Exception('late'));
        } else {
          saving.complete();
        }
        await tester.pumpAndSettle();
        // The page under the modal is still there, and nothing is shown.
        expect(find.text('open'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('typing the starting score back turns Submit off again', (
      tester,
    ) async {
      await open(
        tester,
        shown: _tip(scoring: Scoring(homeTeamScore: 10, awayTeamScore: 6)),
      );
      await press(tester, teamButton('Home'));
      await type(tester, '1');
      expect(submitButton(tester).onPressed, isNotNull);
      await type(tester, '0');
      expect(scoreOf(tester, 'Home'), '10');
      expect(submitButton(tester).onPressed, isNull);
    });

    testWidgets('Submit sends the starting scores alongside the new ones', (
      tester,
    ) async {
      stubSave(() async {});
      final shown = _tip(scoring: Scoring(homeTeamScore: 10, awayTeamScore: 6));
      await open(tester, shown: shown);
      await press(tester, teamButton('Away'));
      await type(tester, '12');
      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();

      verify(
        () => stats.submitLiveScores(
          tip: shown,
          homeScore: '10',
          awayScore: '12',
          originalHomeScore: '10',
          originalAwayScore: '6',
        ),
      ).called(1);
    });

    testWidgets('going back to a team carries on its score', (tester) async {
      await open(tester);
      await press(tester, teamButton('Home'));
      await type(tester, '1');
      await press(tester, teamButton('Away'));
      await type(tester, '2');
      await press(tester, teamButton('Home'));
      await type(tester, '4');
      expect(scoreOf(tester, 'Home'), '14');
      expect(scoreOf(tester, 'Away'), '2');
    });

    testWidgets('Cancel closes without saving', (tester) async {
      await open(tester);
      await press(tester, teamButton('Home'));
      await type(tester, '3');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byType(LiveScoringModal), findsNothing);
      verifyNever(
        () => stats.submitLiveScores(
          tip: any(named: 'tip'),
          homeScore: any(named: 'homeScore'),
          awayScore: any(named: 'awayScore'),
          originalHomeScore: any(named: 'originalHomeScore'),
          originalAwayScore: any(named: 'originalAwayScore'),
        ),
      );
    });
  });

  test('any other failure to save is shown as it is', () {
    expect(
      liveScoreSaveFailureMessage(Exception('boom')),
      'Unable to save live scores: Exception: boom',
    );
  });
}
