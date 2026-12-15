import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_submit.dart';
import 'package:daufootytipping/services/tip_submitter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class MockTipSubmitter extends Mock implements TipSubmitter {}

void main() {
  late MockTipSubmitter submitter;
  final Tipper tipper = Tipper(
    dbkey: 'tipper-1',
    compsPaidFor: const [],
    authuid: 'auth-1',
    email: 'tipper@example.com',
    name: 'Tipper',
    tipperRole: TipperRole.tipper,
  );
  final Game game = Game(
    dbkey: 'nrl-01-001',
    league: League.nrl,
    homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
    awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
    location: 'Stadium',
    startTimeUTC: DateTime.utc(2030, 3, 1, 9),
    fixtureRoundNumber: 1,
    fixtureMatchNumber: 1,
  );
  final TipSubmission submission = TipSubmission(
    comp: DAUComp(
      dbkey: 'comp',
      name: 'Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: <DAURound>[],
    ),
    game: game,
    tipper: tipper,
    submittedBy: tipper,
    choice: GameResult.b,
    currentTip: null,
    godMode: false,
  );

  setUpAll(() => registerFallbackValue(submission));

  setUp(() {
    submitter = MockTipSubmitter();
    di.registerSingleton<TipSubmitter>(submitter);
  });

  tearDown(() async {
    await di.reset();
  });

  void answer(TipSubmissionResult result) {
    when(
      () =>
          submitter.submit(any(), confirmGodMode: any(named: 'confirmGodMode')),
    ).thenAnswer((_) async => result);
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => submitTip(context, submission),
              child: const Text('tip'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('tip'));
    await tester.pumpAndSettle();
  }

  testWidgets('says tipping has closed', (tester) async {
    answer(const TipTippingClosed());
    await submit(tester);
    expect(find.text('Tipping for this game has closed.'), findsOneWidget);
  });

  testWidgets('says an anonymous user may only look', (tester) async {
    answer(const TipReadOnly());
    await submit(tester);
    expect(find.textContaining('Read-only mode'), findsOneWidget);
  });

  testWidgets('names the tip already submitted', (tester) async {
    answer(
      TipAlreadySubmitted(
        Tip(
          tipper: tipper,
          game: game,
          tip: GameResult.b,
          submittedTimeUTC: DateTime.utc(2030, 2, 1),
        ),
      ),
    );
    await submit(tester);
    expect(
      find.text(
        'Your tip [${GameResult.b.nrlTooltip}] has already been submitted.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'a tip the server has not confirmed says it is queued, does not promise '
    'delivery, and says a failure will be reported',
    (tester) async {
      answer(const TipQueued());

      await submit(tester);

      expect(
        find.textContaining('has not reached the server yet'),
        findsOneWidget,
      );
      expect(
        find.textContaining('only counts if it arrives in time'),
        findsOneWidget,
      );
      expect(
        find.textContaining('We will tell you if we cannot confirm it'),
        findsOneWidget,
      );
      expect(find.textContaining('Error submitting tip'), findsNothing);
    },
  );

  testWidgets('a tip the server rejects is reported as an error', (
    tester,
  ) async {
    answer(TipFailed(Exception('permission denied')));

    await submit(tester);

    expect(find.textContaining('Error submitting tip'), findsOneWidget);
    expect(find.textContaining('has not reached the server yet'), findsNothing);
  });

  testWidgets('a refusal is still reported after the card has gone, as long '
      'as the page is there', (tester) async {
    final Completer<TipSubmissionResult> result = Completer();
    when(
      () =>
          submitter.submit(any(), confirmGodMode: any(named: 'confirmGodMode')),
    ).thenAnswer((_) => result.future);
    final ValueNotifier<bool> cardShown = ValueNotifier(true);
    addTearDown(cardShown.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: cardShown,
            builder: (context, shown, child) => shown
                ? Builder(
                    builder: (BuildContext context) => TextButton(
                      onPressed: () => submitTip(context, submission),
                      child: const Text('tip'),
                    ),
                  )
                : const SizedBox(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('tip'));
    await tester.pump();

    cardShown.value = false;
    await tester.pump();
    result.complete(TipFailed(Exception('permission denied')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Error submitting tip'), findsOneWidget);
  });

  testWidgets('a saved tip says nothing', (tester) async {
    answer(const TipSubmitted());
    await submit(tester);
    expect(find.byType(SnackBar), findsNothing);
  });

  group('in God Mode', () {
    late List<TipSubmissionResult> results;

    setUp(() {
      results = [];
      when(
        () => submitter.submit(
          any(),
          confirmGodMode: any(named: 'confirmGodMode'),
        ),
      ).thenAnswer((Invocation invocation) async {
        final Future<bool> Function() confirm =
            invocation.namedArguments[#confirmGodMode]
                as Future<bool> Function();
        final TipSubmissionResult result = await confirm()
            ? const TipSubmitted()
            : const TipCancelled();
        results.add(result);
        return result;
      });
    });

    testWidgets('asks first, and Submit confirms', (tester) async {
      await submit(tester);
      expect(find.text('Warning: God Mode'), findsOneWidget);

      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();

      expect(find.text('Warning: God Mode'), findsNothing);
      expect(results.single, isA<TipSubmitted>());
    });

    testWidgets('Cancel declines', (tester) async {
      await submit(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Warning: God Mode'), findsNothing);
      expect(results.single, isA<TipCancelled>());
    });
  });
}
