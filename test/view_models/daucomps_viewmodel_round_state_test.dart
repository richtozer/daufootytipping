import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';

class MockGamesViewModel extends Mock implements GamesViewModel {}

void main() {
  group('DAUCompsViewModel round state after linking', () {
    late DAUCompsViewModel vm;
    late MockGamesViewModel mockGamesVM;
    late Team home;
    late Team away;

    setUp(() {
      vm = DAUCompsViewModel(null, skipInit: true);
      mockGamesVM = MockGamesViewModel();
      vm.gamesViewModel = mockGamesVM;
      addTearDown(vm.dispose);
      home = Team(dbkey: 'nrl-h', name: 'H', league: League.nrl);
      away = Team(dbkey: 'nrl-a', name: 'A', league: League.nrl);
    });

    /// Shows a comp holding only [round], and links [games] into it as a
    /// games change does.
    void link(DAURound round, List<Game> games) {
      final comp = DAUComp(
        dbkey: 'c',
        name: 'Comp',
        aflFixtureJsonURL: Uri.parse('https://afl'),
        nrlFixtureJsonURL: Uri.parse('https://nrl'),
        daurounds: [round],
      );
      vm.setSelectedCompForTest(comp);
      when(() => mockGamesVM.selectedDAUComp).thenReturn(comp);
      when(() => mockGamesVM.loadedGames).thenReturn(games);
      vm.gamesViewModelUpdatedForTest();
    }

    Game g(DateTime start, {Scoring? scoring}) => Game(
      dbkey: 'nrl-01-001',
      league: League.nrl,
      homeTeam: home,
      awayTeam: away,
      location: 'X',
      startTimeUTC: start.toUtc(),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
      scoring: scoring,
    );

    test('allGamesEnded when all games have official scores and >2h past', () {
      final round = DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: DateTime.now().toUtc().subtract(
          const Duration(days: 1),
        ),
        lastGameKickOffUTC: DateTime.now().toUtc().subtract(
          const Duration(hours: 10),
        ),
      );
      link(round, [
        g(
          DateTime.now().toUtc().subtract(const Duration(hours: 5)),
          scoring: Scoring(homeTeamScore: 12, awayTeamScore: 3),
        ),
      ]);
      expect(round.roundState, RoundState.allGamesEnded);
    });

    test('started when any game started but no official result', () {
      final round = DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: DateTime.now().toUtc().subtract(
          const Duration(days: 1),
        ),
        lastGameKickOffUTC: DateTime.now().toUtc().add(const Duration(days: 1)),
      );
      // game started 1 hour ago, no official scores
      link(round, [
        g(DateTime.now().toUtc().subtract(const Duration(hours: 1))),
      ]);
      expect(round.roundState, RoundState.started);
    });

    test('noGames when round has no games', () {
      final round = DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: DateTime.now().toUtc().add(
          const Duration(days: 3),
        ),
        lastGameKickOffUTC: DateTime.now().toUtc().add(const Duration(days: 4)),
      );
      link(round, const []);
      expect(round.roundState, RoundState.noGames);
    });
  });
}
