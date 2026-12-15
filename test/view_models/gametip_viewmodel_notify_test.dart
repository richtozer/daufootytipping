import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/crowdsourcedscore.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/services/tipping_deadline.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/gametip_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class MockTipsViewModel extends Mock implements TipsViewModel {}

class MockGamesViewModel extends Mock implements GamesViewModel {}

class FakeGame extends Fake implements Game {}

class FakeTipper extends Fake implements Tipper {}

class FakeTip extends Fake implements Tip {}

void main() {
  group('GameTipViewModel games updates', () {
    late MockTipsViewModel mockTipsViewModel;
    late MockGamesViewModel mockGamesViewModel;
    late Tipper tipper;
    late DAUComp currentComp;
    late Team homeTeam;
    late Team awayTeam;
    late VoidCallback gamesListener;
    late VoidCallback tipsListener;

    Game buildGame({
      required DateTime startTimeUTC,
      required int? homeScore,
      required int? awayScore,
    }) {
      return Game(
        dbkey: 'nrl-01-001',
        league: League.nrl,
        homeTeam: homeTeam,
        awayTeam: awayTeam,
        location: 'Stadium',
        startTimeUTC: startTimeUTC,
        fixtureRoundNumber: 1,
        fixtureMatchNumber: 1,
        scoring: Scoring(homeTeamScore: homeScore, awayTeamScore: awayScore),
      );
    }

    Future<void> settleAsyncWork() async {
      await Future<void>.delayed(.zero);
      await Future<void>.delayed(.zero);
      await Future<void>.delayed(.zero);
    }

    setUpAll(() {
      registerFallbackValue(FakeGame());
      registerFallbackValue(FakeTipper());
      registerFallbackValue(FakeTip());
    });

    setUp(() async {
      await di.reset();
      mockTipsViewModel = MockTipsViewModel();
      mockGamesViewModel = MockGamesViewModel();

      when(() => mockTipsViewModel.addListener(any())).thenAnswer((invocation) {
        tipsListener = invocation.positionalArguments[0] as VoidCallback;
      });
      when(() => mockTipsViewModel.removeListener(any())).thenReturn(null);
      when(() => mockGamesViewModel.removeListener(any())).thenReturn(null);
      when(() => mockGamesViewModel.addListener(any()))
          .thenAnswer((invocation) {
            gamesListener = invocation.positionalArguments[0] as VoidCallback;
          });

      when(() => mockTipsViewModel.gamesViewModel)
          .thenReturn(mockGamesViewModel);
      when(() => mockTipsViewModel.initialLoadCompleted)
          .thenAnswer((_) async {});
      when(() => mockTipsViewModel.findTip(any(), any()))
          .thenAnswer((_) async => null);
      when(() => mockTipsViewModel.getTipsForTipper(any())).thenReturn([]);

      homeTeam = Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl);
      awayTeam = Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl);
      tipper = Tipper(
        dbkey: 'tipper-1',
        compsPaidFor: const [],
        authuid: 'auth-1',
        email: 'tipper@example.com',
        name: 'Tipper',
        tipperRole: TipperRole.tipper,
      );
      currentComp = DAUComp(
        dbkey: 'comp-1',
        name: 'Comp',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
        daurounds: [
          DAURound(
            dAUroundNumber: 1,
            firstGameKickOffUTC: DateTime.now().toUtc().add(
              const Duration(days: 1),
            ),
            lastGameKickOffUTC: DateTime.now().toUtc().add(
              const Duration(days: 2),
            ),
          ),
        ],
      );
    });

    tearDown(() async {
      await di.reset();
    });

    test(
      'does not notify when the updated game scores and state are unchanged',
      () async {
        final currentGame = buildGame(
          startTimeUTC: DateTime.now().toUtc().subtract(
            const Duration(hours: 4),
          ),
          homeScore: 12,
          awayScore: 8,
        );
        when(() => mockGamesViewModel.findGame(currentGame.dbkey)).thenAnswer(
          (_) async => buildGame(
            startTimeUTC: currentGame.startTimeUTC,
            homeScore: 12,
            awayScore: 8,
          ),
        );

        final vm = GameTipViewModel(
          tipper,
          currentComp,
          currentGame,
          mockTipsViewModel,
        );
        var notifications = 0;
        vm.addListener(() {
          notifications++;
        });
        await settleAsyncWork();
        notifications = 0;

        gamesListener();
        await settleAsyncWork();

        expect(notifications, 0);
        expect(vm.homeTeamScore, 12);
        expect(vm.awayTeamScore, 8);

        vm.dispose();
      },
    );

    test('refreshes the card when tipping closes, even if the kickoff moved', () async {
      // Built with a kickoff hours away, so the deadline timer is first set for
      // then; the fixture is then moved to a moment that leaves 100 ms of grace.
      final currentGame = buildGame(
        startTimeUTC: DateTime.now().toUtc().add(const Duration(hours: 4)),
        homeScore: 0,
        awayScore: 0,
      );
      final movedGame = buildGame(
        startTimeUTC: DateTime.now().toUtc().subtract(
          const Duration(seconds: defaultTipGracePeriodSeconds) -
              const Duration(milliseconds: 100),
        ),
        homeScore: 0,
        awayScore: 0,
      );
      when(() => mockGamesViewModel.findGame(currentGame.dbkey))
          .thenAnswer((_) async => movedGame);
      final vm = GameTipViewModel(
        tipper,
        currentComp,
        currentGame,
        mockTipsViewModel,
      );
      var notifications = 0;
      vm.addListener(() => notifications++);
      await settleAsyncWork();

      gamesListener();
      await settleAsyncWork();
      notifications = 0;

      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(
        notifications,
        greaterThan(0),
        reason: 'the card must be rebuilt when the new deadline passes',
      );
      vm.dispose();
    });

    test('keeps the game it has when the fixture no longer has it', () async {
      final currentGame = buildGame(
        startTimeUTC: DateTime.now().toUtc().subtract(const Duration(hours: 4)),
        homeScore: 12,
        awayScore: 8,
      );
      when(() => mockGamesViewModel.findGame(currentGame.dbkey))
          .thenAnswer((_) async => null);

      final vm = GameTipViewModel(
        tipper,
        currentComp,
        currentGame,
        mockTipsViewModel,
      );
      var notifications = 0;
      vm.addListener(() => notifications++);
      await settleAsyncWork();
      notifications = 0;

      gamesListener();
      await settleAsyncWork();

      expect(vm.game, same(currentGame));
      expect(vm.homeTeamScore, 12);
      expect(notifications, 0);

      vm.dispose();
    });

    test('notifies when the updated game score changes', () async {
      final currentGame = buildGame(
        startTimeUTC: DateTime.now().toUtc().subtract(const Duration(hours: 4)),
        homeScore: 12,
        awayScore: 8,
      );
      when(() => mockGamesViewModel.findGame(currentGame.dbkey)).thenAnswer(
        (_) async => buildGame(
          startTimeUTC: currentGame.startTimeUTC,
          homeScore: 14,
          awayScore: 8,
        ),
      );

      final vm = GameTipViewModel(
        tipper,
        currentComp,
        currentGame,
        mockTipsViewModel,
      );
      var notifications = 0;
      vm.addListener(() {
        notifications++;
      });
      await settleAsyncWork();
      notifications = 0;

      gamesListener();
      await settleAsyncWork();

      expect(notifications, 1);
      expect(vm.homeTeamScore, 14);
      expect(vm.awayTeamScore, 8);

      vm.dispose();
    });

    test(
      'notifies when live scores mutate the current game in place',
      () async {
        final currentGame = buildGame(
          startTimeUTC: DateTime.now().toUtc().subtract(
            const Duration(hours: 1),
          ),
          homeScore: null,
          awayScore: null,
        );
        when(() => mockGamesViewModel.findGame(currentGame.dbkey))
            .thenAnswer((_) async => currentGame);

        final vm = GameTipViewModel(
          tipper,
          currentComp,
          currentGame,
          mockTipsViewModel,
        );
        var notifications = 0;
        vm.addListener(() {
          notifications++;
        });
        await settleAsyncWork();
        notifications = 0;

        (currentGame.scoring ?? fail('The current game has no scoring'))
            .crowdSourcedScores = [
          CrowdSourcedScore(
            DateTime.now().toUtc(),
            ScoringTeam.home,
            tipper.dbkey ?? fail('The tipper has no database key'),
            6,
            false,
          ),
          CrowdSourcedScore(
            DateTime.now().toUtc(),
            ScoringTeam.away,
            tipper.dbkey ?? fail('The tipper has no database key'),
            4,
            false,
          ),
        ];
        gamesListener();
        await settleAsyncWork();

        expect(notifications, 1);
        expect(vm.homeTeamScore, 6);
        expect(vm.awayTeamScore, 4);

        vm.dispose();
      },
    );

    test('syncs fixture scoring onto a tip loaded with a stale game', () async {
      final scoredGame = buildGame(
        startTimeUTC: DateTime.now().toUtc().subtract(const Duration(hours: 4)),
        homeScore: 14,
        awayScore: 8,
      );
      final staleTipGame = buildGame(
        startTimeUTC: scoredGame.startTimeUTC,
        homeScore: null,
        awayScore: null,
      );
      final staleTip = Tip(
        dbkey: scoredGame.dbkey,
        game: staleTipGame,
        tipper: tipper,
        tip: GameResult.b,
        submittedTimeUTC: DateTime.now().toUtc(),
      );
      when(() => mockTipsViewModel.findTip(any(), any()))
          .thenAnswer((_) async => staleTip);

      final vm = GameTipViewModel(
        tipper,
        currentComp,
        scoredGame,
        mockTipsViewModel,
      );
      await settleAsyncWork();

      expect(vm.tip?.game.scoring, same(scoredGame.scoring));
      expect(vm.tip?.getMaxPointsCalculated(), 2);

      vm.dispose();
    });

    test('does not notify when the streamed tip only differs by dbkey or milliseconds', () async {
      final currentGame = buildGame(
        startTimeUTC: DateTime.now().toUtc().add(const Duration(hours: 4)),
        homeScore: 0,
        awayScore: 0,
      );
      final optimisticTipTime = DateTime.now().toUtc();
      final optimisticTip = Tip(
        game: currentGame,
        tipper: tipper,
        tip: GameResult.b,
        submittedTimeUTC: optimisticTipTime,
      );
      final streamedTip = Tip(
        dbkey: currentGame.dbkey,
        game: currentGame,
        tipper: tipper,
        tip: GameResult.b,
        submittedTimeUTC: DateTime.fromMillisecondsSinceEpoch(
          (optimisticTipTime.millisecondsSinceEpoch ~/ 1000) * 1000,
          isUtc: true,
        ),
      );

      when(() => mockGamesViewModel.findGame(currentGame.dbkey))
          .thenAnswer((_) async => currentGame);
      when(() => mockTipsViewModel.findTip(any(), any()))
          .thenAnswer((_) async => optimisticTip);

      final vm = GameTipViewModel(
        tipper,
        currentComp,
        currentGame,
        mockTipsViewModel,
      );
      var notifications = 0;
      vm.addListener(() {
        notifications++;
      });

      await settleAsyncWork();
      expect(await vm.getTip(), optimisticTip);
      notifications = 0;

      when(() => mockTipsViewModel.findTip(any(), any()))
          .thenAnswer((_) async => streamedTip);

      tipsListener();
      await settleAsyncWork();

      expect(notifications, 0);
      expect(await vm.getTip(), optimisticTip);

      vm.dispose();
    });
  });
}
