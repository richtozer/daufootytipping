import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/services/daucomp_round_linker.dart';
import 'package:test/test.dart';

void main() {
  group('DauCompRoundLinker', () {
    test(
      'populates round.games and returns unassigned and split round games',
      () {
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
          startTimeUTC: DateTime.utc(2026, 2, 28, 10),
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

        const linker = DauCompRoundLinker();
        final result = linker.link(
          allRounds: [round1],
          comp: comp,
          allGames: [g1, gUnassigned],
        );

        expect(round1.games, [g1]);
        expect(result.unassignedGames.map((g) => g.dbkey), ['nrl-02-001']);
        expect(result.splitRoundGames, isEmpty);
      },
    );

    test(
      'link uses the supplied draft rounds and league cutoffs synchronously',
      () {
        final nrlHome = Team(dbkey: 'nrl-h', name: 'NRL H', league: League.nrl);
        final nrlAway = Team(dbkey: 'nrl-a', name: 'NRL A', league: League.nrl);
        final movedGame = Game(
          dbkey: 'nrl-02-001',
          league: League.nrl,
          homeTeam: nrlHome,
          awayTeam: nrlAway,
          location: 'Suncorp',
          startTimeUTC: DateTime.utc(2026, 3, 7, 10),
          fixtureRoundNumber: 2,
          fixtureMatchNumber: 1,
        );
        final afterCutoffGame = Game(
          dbkey: 'nrl-20-001',
          league: League.nrl,
          homeTeam: nrlHome,
          awayTeam: nrlAway,
          location: 'Suncorp',
          startTimeUTC: DateTime.utc(2026, 9, 10, 10),
          fixtureRoundNumber: 20,
          fixtureMatchNumber: 1,
        );
        final earlyGameBeforeRound1 = Game(
          dbkey: 'nrl-00-001',
          league: League.nrl,
          homeTeam: nrlHome,
          awayTeam: nrlAway,
          location: 'Suncorp',
          startTimeUTC: DateTime.utc(2026, 2, 20, 10),
          fixtureRoundNumber: 0,
          fixtureMatchNumber: 1,
        );

        final round1 = DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 1, 0),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 2, 23),
        );
        final round2 = DAURound(
          dAUroundNumber: 2,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 8, 0),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 9, 23),
          adminOverrideRoundStartDate: DateTime.utc(2026, 3, 7),
        );
        final draftComp = DAUComp(
          dbkey: 'comp-2026',
          name: 'Comp',
          aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
          nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
          nrlRegularCompEndDateUTC: DateTime.utc(2026, 8, 31),
          daurounds: [round1, round2],
        );

        const linker = DauCompRoundLinker();
        final result = linker.link(
          allRounds: [round1, round2],
          comp: draftComp,
          allGames: [movedGame, afterCutoffGame, earlyGameBeforeRound1],
          now: DateTime.utc(2026, 1, 1),
        );

        expect(round1.games, isEmpty);
        expect(round2.games, [movedGame]);
        expect(result.unassignedGames.map((g) => g.dbkey), ['nrl-00-001']);
        expect(result.splitRoundGames, isEmpty);
      },
    );
  });
}
