import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';

class MockGamesViewModel extends Mock implements GamesViewModel {}

void main() {
  group('DAUCompsViewModel links rounds on a games change', () {
    late DAUCompsViewModel vm;
    late MockGamesViewModel mockGamesVM;
    late DAUComp comp;
    late List<DAURound> rounds;

    final nrlHome = Team(dbkey: 'nrl-h', name: 'NRL H', league: League.nrl);
    final nrlAway = Team(dbkey: 'nrl-a', name: 'NRL A', league: League.nrl);
    Game nrlGame(String dbkey, String kickoff) => Game(
      dbkey: dbkey,
      league: League.nrl,
      homeTeam: nrlHome,
      awayTeam: nrlAway,
      location: 'Suncorp',
      startTimeUTC: DateTime.parse(kickoff),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
    );

    setUp(() {
      vm = DAUCompsViewModel(null, skipInit: true);
      addTearDown(vm.dispose);
      mockGamesVM = MockGamesViewModel();
      vm.gamesViewModel = mockGamesVM;
      rounds = [
        DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.parse('2025-01-01T00:00:00Z'),
          lastGameKickOffUTC: DateTime.parse('2025-01-01T23:59:59Z'),
        ),
        DAURound(
          dAUroundNumber: 2,
          firstGameKickOffUTC: DateTime.parse('2025-01-08T00:00:00Z'),
          lastGameKickOffUTC: DateTime.parse('2025-01-08T23:59:59Z'),
        ),
      ];
      comp = DAUComp(
        dbkey: 'comp123',
        name: 'Comp',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl.json'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl.json'),
        daurounds: rounds,
      );
      vm.setSelectedCompForTest(comp);
      when(() => mockGamesVM.selectedDAUComp).thenReturn(comp);
    });

    test('puts each loaded game in its round, then notifies once', () {
      final round1Game = nrlGame('nrl-01-001', '2025-01-01T10:00:00Z');
      final round2Game = nrlGame('nrl-02-001', '2025-01-08T10:00:00Z');
      when(() => mockGamesVM.loadedGames).thenReturn([round1Game, round2Game]);
      var notifyCount = 0;
      vm.addListener(() => notifyCount++);

      vm.gamesViewModelUpdatedForTest();

      expect(rounds[0].games, [round1Game]);
      expect(rounds[1].games, [round2Game]);
      expect(vm.gamesLinked, isTrue);
      expect(notifyCount, 1);
    });

    test('links nothing until the games have loaded', () {
      when(() => mockGamesVM.loadedGames).thenReturn(null);

      vm.gamesViewModelUpdatedForTest();
      expect(vm.gamesLinked, isFalse, reason: 'its rounds are still empty');

      when(() => mockGamesVM.loadedGames).thenReturn(const <Game>[]);
      vm.gamesViewModelUpdatedForTest();
      expect(vm.gamesLinked, isTrue);
    });

    test('ignores games loaded for another comp', () {
      when(() => mockGamesVM.selectedDAUComp).thenReturn(
        DAUComp(
          dbkey: 'other-comp',
          name: 'Other',
          aflFixtureJsonURL: Uri.parse('https://example.com/afl.json'),
          nrlFixtureJsonURL: Uri.parse('https://example.com/nrl.json'),
          daurounds: const [],
        ),
      );
      when(() => mockGamesVM.loadedGames)
          .thenReturn([nrlGame('nrl-01-001', '2025-01-01T10:00:00Z')]);

      vm.gamesViewModelUpdatedForTest();

      expect(vm.gamesLinked, isFalse);
      expect(rounds[0].games, isEmpty);
    });
  });
}
