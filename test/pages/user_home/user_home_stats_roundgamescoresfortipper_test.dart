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
import 'package:daufootytipping/pages/user_home/user_home_stats_roundgamescoresfortipper.dart';
import 'package:daufootytipping/services/server_clock.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../../support/app_controls_test_app.dart';

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _MockTipsViewModel extends Mock implements TipsViewModel {}

final Tipper _tipper = Tipper(
  dbkey: 'tipper-1',
  compsPaidFor: <DAUComp>[],
  authuid: 'auth-1',
  email: 'tipper@example.com',
  name: 'Test Tipper',
  tipperRole: TipperRole.tipper,
);

void main() {
  setUpAll(() => registerFallbackValue(<Game>[]));

  late StreamController<Duration> clockOffsets;
  late _MockTipsViewModel tips;

  setUp(() async {
    await di.reset();
    registerAppControlsViewModel();
    // Synchronous, so a new offset is in force as soon as it is added.
    clockOffsets = StreamController<Duration>(sync: true);
    di.registerSingleton<ServerClock>(ServerClock(clockOffsets.stream));

    // One NRL game, kicking off an hour from now: still open for tipping.
    final game = Game(
      dbkey: 'game-1',
      league: League.nrl,
      homeTeam: Team(dbkey: 'home', name: 'Home', league: League.nrl),
      awayTeam: Team(dbkey: 'away', name: 'Away', league: League.nrl),
      location: 'Test Ground',
      startTimeUTC: DateTime.now().toUtc().add(const Duration(hours: 1)),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
      scoring: Scoring(homeTeamScore: 12, awayTeamScore: 6),
    );
    final round = DAURound(
      dAUroundNumber: 1,
      firstGameKickOffUTC: game.startTimeUTC,
      lastGameKickOffUTC: game.startTimeUTC,
      games: [game],
    );
    final comp = DAUComp(
      dbkey: 'comp-1',
      name: 'Test Competition',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: [round],
    );
    final comps = _MockDAUCompsViewModel();
    when(() => comps.addListener(any())).thenAnswer((_) {});
    when(() => comps.removeListener(any())).thenAnswer((_) {});
    when(() => comps.selectedDAUComp).thenReturn(comp);
    when(() => comps.gamesViewModel).thenReturn(_MockGamesViewModel());
    when(() => comps.groupGamesIntoLeagues(round)).thenAnswer(
      (_) => {
        League.nrl: [game],
        League.afl: <Game>[],
      },
    );
    di.registerSingleton<DAUCompsViewModel>(comps);

    tips = _MockTipsViewModel();
    when(() => tips.addListener(any())).thenAnswer((_) {});
    when(() => tips.removeListener(any())).thenAnswer((_) {});
    when(() => tips.dispose()).thenAnswer((_) {});
    when(() => tips.initialLoadCompleted).thenAnswer((_) async {});
    when(() => tips.watchGames(any())).thenAnswer((_) async {});
    when(() => tips.findTip(game, _tipper)).thenAnswer(
      (_) async => Tip(
        game: game,
        tipper: _tipper,
        tip: GameResult.a,
        submittedTimeUTC: DateTime.utc(2024),
      ),
    );
  });

  tearDown(() async {
    await clockOffsets.close();
    await di.reset();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StatRoundGameScoresForTipper(
          _tipper,
          1,
          createTipsViewModel: (_, _) => tips,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a game shows once its tipping deadline passes', (tester) async {
    await pumpPage(tester);
    expect(find.text('Games show here once they kick off'), findsOneWidget);
    expect(find.textContaining('Home v Away'), findsNothing);

    // A day on, the game has kicked off, though nothing else has changed.
    clockOffsets.add(const Duration(days: 1));
    await tester.pump(const Duration(days: 1));
    await tester.pumpAndSettle();

    expect(find.text('Games show here once they kick off'), findsNothing);
    expect(find.textContaining('Home v Away'), findsOneWidget);
  });

  testWidgets('the heading shows the tipper at 60pt, tagged with the round', (
    tester,
  ) async {
    await pumpPage(tester);
    final avatar = find.byType(CircleAvatar);
    expect(avatar, findsOneWidget);
    final hero = find.ancestor(of: avatar, matching: find.byType(Hero));
    expect(tester.widget<Hero>(hero).tag, '1-tipper-1');
    expect(tester.getSize(avatar), const Size(60, 60));
  });
}
