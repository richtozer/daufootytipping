import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/services/daucomp_round_linker.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockGamesViewModel extends Mock implements GamesViewModel {}

void main() {
  group('DauCompRoundLinker', () {
    test(
      'populates round.games and returns unassigned and split round games',
      () async {
        final gamesVm = _MockGamesViewModel();
        final nrlHome = Team(dbkey: 'nrl-h', name: 'NRL H', league: League.nrl);
        final nrlAway = Team(dbkey: 'nrl-a', name: 'NRL A', league: League.nrl);
        final g1 = Game(
          dbkey: 'nrl-01-001',
          league: League.nrl,
          homeTeam: nrlHome,
          awayTeam: nrlAway,
          location: 'Suncorp',
          startTimeUTC: DateTime.utc(2026, 3, 1, 10),
          fixtureRoundNumber: 1,
          fixtureMatchNumber: 1,
        );
        final gUnassigned = Game(
          dbkey: 'nrl-02-001',
          league: League.nrl,
          homeTeam: nrlHome,
          awayTeam: nrlAway,
          location: 'Suncorp',
          startTimeUTC: DateTime.utc(2026, 3, 2, 10),
          fixtureRoundNumber: 2,
          fixtureMatchNumber: 1,
        );
        final round1 = DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 1, 0),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 1, 23),
        );
        final comp = DAUComp(
          dbkey: 'comp-2026',
          name: 'Comp',
          aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
          nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
          daurounds: [round1],
        );

        when(() => gamesVm.getGamesForRound(round1))
            .thenAnswer((_) async => [g1]);
        when(() => gamesVm.getGames())
            .thenAnswer((_) async => [g1, gUnassigned]);

        const linker = DauCompRoundLinker();
        final result = await linker.link(
          allRounds: [round1],
          selectedComp: comp,
          gamesViewModel: gamesVm,
        );

        expect(round1.games, [g1]);
        expect(result.unassignedGames.map((g) => g.dbkey), ['nrl-02-001']);
        expect(result.splitRoundGames, isEmpty);
      },
    );
  });
}
