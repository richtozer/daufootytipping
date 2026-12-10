import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_submit.dart';
import 'package:daufootytipping/services/write_acknowledgement.dart';
import 'package:daufootytipping/view_models/gametip_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class MockGameTipViewModel extends Mock implements GameTipViewModel {}

class MockTippersViewModel extends Mock implements TippersViewModel {}

class FakeTip extends Fake implements Tip {}

void main() {
  late MockGameTipViewModel gameTipViewModel;
  late MockTippersViewModel tippersViewModel;

  setUpAll(() {
    registerFallbackValue(FakeTip());
  });

  tearDown(() async {
    await di.reset();
  });

  setUp(() {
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
      startTimeUTC: DateTime.now().toUtc().add(const Duration(hours: 4)),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
      scoring: Scoring(),
    );
    tippersViewModel = MockTippersViewModel();
    when(() => tippersViewModel.inGodMode).thenReturn(false);
    di.registerSingleton<TippersViewModel>(tippersViewModel);

    gameTipViewModel = MockGameTipViewModel();
    when(() => gameTipViewModel.currentTipper).thenReturn(tipper);
    when(() => gameTipViewModel.game).thenReturn(game);
    when(() => gameTipViewModel.tip).thenReturn(null);
  });

  Future<void> submit(
    WidgetTester tester, {
    GameResult option = GameResult.b,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => submitTip(context, gameTipViewModel, option),
              child: const Text('tip'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('tip'));
    await tester.pumpAndSettle();
  }

  Game startedSecondsAgo(int seconds) {
    final original = gameTipViewModel.game;
    final game = Game(
      dbkey: original.dbkey,
      league: original.league,
      homeTeam: original.homeTeam,
      awayTeam: original.awayTeam,
      location: original.location,
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
      startTimeUTC: DateTime.now().toUtc().subtract(Duration(seconds: seconds)),
    );
    when(() => gameTipViewModel.game).thenReturn(game);
    return game;
  }

  testWidgets(
    'accepts a new choice during grace but refuses after the deadline',
    (tester) async {
      startedSecondsAgo(60);
      when(() => gameTipViewModel.addTip(any())).thenAnswer((_) async {});
      await submit(tester);
      verify(() => gameTipViewModel.addTip(any())).called(1);
      startedSecondsAgo(121);
      await submit(tester);
      verifyNever(() => gameTipViewModel.addTip(any()));
      expect(find.text('Tipping for this game has closed.'), findsOneWidget);
    },
  );

  testWidgets('default Away can be explicitly submitted during grace', (
    tester,
  ) async {
    final game = startedSecondsAgo(60);
    when(() => gameTipViewModel.tip).thenReturn(
      Tip(
        game: game,
        tipper: gameTipViewModel.currentTipper,
        tip: GameResult.d,
        submittedTimeUTC: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      ),
    );
    when(() => gameTipViewModel.addTip(any())).thenAnswer((_) async {});
    await submit(tester, option: GameResult.d);
    verify(() => gameTipViewModel.addTip(any())).called(1);
  });

  testWidgets(
    'a tip the server has not confirmed says it is queued, not that it failed',
    (tester) async {
      when(
        () => gameTipViewModel.addTip(any()),
      ).thenAnswer((_) async => throw const WriteNotConfirmedException('tip'));

      await submit(tester);

      expect(
        find.textContaining('has not reached the server yet'),
        findsOneWidget,
      );
      expect(find.textContaining('Error submitting tip'), findsNothing);
    },
  );

  testWidgets(
    'the queued message does not promise delivery after kickoff, and says a failure will be reported',
    (tester) async {
      when(
        () => gameTipViewModel.addTip(any()),
      ).thenAnswer((_) async => throw const WriteNotConfirmedException('tip'));

      await submit(tester);

      expect(
        find.textContaining('only counts if it arrives in time'),
        findsOneWidget,
      );
      expect(
        find.textContaining('We will tell you if we cannot confirm it'),
        findsOneWidget,
      );
      expect(find.textContaining('restart the app'), findsNothing);
    },
  );

  testWidgets('a tip the server rejects is reported as an error', (
    tester,
  ) async {
    when(() => gameTipViewModel.addTip(any()))
        .thenAnswer((_) async => throw Exception('permission denied'));

    await submit(tester);

    expect(find.textContaining('Error submitting tip'), findsOneWidget);
    expect(find.textContaining('has not reached the server yet'), findsNothing);
  });

  group('in god mode', () {
    setUp(() {
      when(() => tippersViewModel.inGodMode).thenReturn(true);
      when(() => gameTipViewModel.addTip(any())).thenAnswer((_) async {});
    });

    testWidgets('asks first, then tips even after the deadline', (
      tester,
    ) async {
      startedSecondsAgo(3600);
      await submit(tester);

      expect(find.text('Warning: God Mode'), findsOneWidget);
      verifyNever(() => gameTipViewModel.addTip(any()));

      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();

      final tip =
          verify(() => gameTipViewModel.addTip(captureAny())).captured.single
              as Tip;
      expect(tip.tip, GameResult.b);
      expect(find.text('Tipping for this game has closed.'), findsNothing);
    });

    testWidgets('Cancel tips nothing', (tester) async {
      await submit(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Warning: God Mode'), findsNothing);
      verifyNever(() => gameTipViewModel.addTip(any()));
    });
  });
}
