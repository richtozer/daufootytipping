import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/services/daucomp_round_queries.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockTipsViewModel extends Mock implements TipsViewModel {}

void main() {
  group('RoundGamesCache', () {
    final nrlHome = Team(dbkey: 'nrl-h', name: 'NRL H', league: League.nrl);
    final nrlAway = Team(dbkey: 'nrl-a', name: 'NRL A', league: League.nrl);
    final aflHome = Team(dbkey: 'afl-h', name: 'AFL H', league: League.afl);
    final aflAway = Team(dbkey: 'afl-a', name: 'AFL A', league: League.afl);

    Game game(String key, League league, DateTime start, int match) => Game(
      dbkey: key,
      league: league,
      homeTeam: league == League.nrl ? nrlHome : aflHome,
      awayTeam: league == League.nrl ? nrlAway : aflAway,
      location: 'Venue',
      startTimeUTC: start,
      fixtureRoundNumber: 1,
      fixtureMatchNumber: match,
    );

    test(
      'splits, sorts, caches defensive copies, and invalidates on clear',
      () {
        final cache = RoundGamesCache();
        final gNrlLate = game(
          'nrl-01-002',
          League.nrl,
          DateTime.utc(2026, 3, 2),
          2,
        );
        final gNrlEarly = game(
          'nrl-01-001',
          League.nrl,
          DateTime.utc(2026, 3, 1),
          1,
        );
        final gAfl = game(
          'afl-01-001',
          League.afl,
          DateTime.utc(2026, 3, 3),
          1,
        );

        final round = DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 1),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 4),
          games: [gNrlLate, gAfl, gNrlEarly],
        );

        final first = cache.groupGamesIntoLeagues(round);
        expect(first[League.nrl], [gNrlEarly, gNrlLate]);
        expect(first[League.afl], [gAfl]);

        first[League.nrl]?.clear();
        final second = cache.groupGamesIntoLeagues(round);
        expect(second[League.nrl], [gNrlEarly, gNrlLate]);

        round.games = [gAfl];
        final afterChange = cache.groupGamesIntoLeagues(round);
        expect(afterChange[League.nrl], isEmpty);
        expect(afterChange[League.afl], [gAfl]);

        cache.clear();
        final afterClear = cache.groupGamesIntoLeagues(round);
        expect(afterClear[League.afl], [gAfl]);
      },
    );
  });

  group('Outstanding tips round queries', () {
    late _MockTipsViewModel tipsVm;

    DAURound round(int number, RoundState state) => DAURound(
      dAUroundNumber: number,
      firstGameKickOffUTC: DateTime.utc(2030, 1, 5, 12),
      lastGameKickOffUTC: DateTime.utc(2030, 1, 7, 12),
    )..roundState = state;

    DAUComp comp(List<DAURound> rounds) => DAUComp(
      dbkey: 'c1',
      name: 'Comp',
      aflFixtureJsonURL: Uri.parse('https://afl'),
      nrlFixtureJsonURL: Uri.parse('https://nrl'),
      daurounds: rounds,
    );

    setUp(() {
      tipsVm = _MockTipsViewModel();
    });

    test('currentRoundOutstandingTipsCount handles null, ended, active, and negative totals', () {
      expect(
        currentRoundOutstandingTipsCount(comp: null, tipsViewModel: tipsVm),
        0,
      );
      expect(
        currentRoundOutstandingTipsCount(
          comp: comp([round(1, RoundState.started)]),
          tipsViewModel: null,
        ),
        0,
      );
      expect(
        currentRoundOutstandingTipsCount(
          comp: comp([round(1, RoundState.allGamesEnded)]),
          tipsViewModel: tipsVm,
        ),
        0,
      );

      final active = round(1, RoundState.started);
      when(
        () => tipsVm.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
          active,
          League.nrl,
        ),
      ).thenReturn(2);
      when(
        () => tipsVm.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
          active,
          League.afl,
        ),
      ).thenReturn(3);
      expect(
        currentRoundOutstandingTipsCount(
          comp: comp([active]),
          tipsViewModel: tipsVm,
        ),
        5,
      );

      when(
        () => tipsVm.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
          active,
          League.nrl,
        ),
      ).thenReturn(-4);
      when(
        () => tipsVm.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
          active,
          League.afl,
        ),
      ).thenReturn(1);
      expect(
        currentRoundOutstandingTipsCount(
          comp: comp([active]),
          tipsViewModel: tipsVm,
        ),
        0,
      );
    });

    test('appBadgeOutstandingTipsCount sums rounds inside 48-hour window', () {
      final r1 = round(1, RoundState.notStarted);
      final nowInside = DateTime.utc(2030, 1, 4, 0);
      final nowOutside = DateTime.utc(2030, 1, 1, 0);

      when(
        () => tipsVm.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
          r1,
          League.nrl,
        ),
      ).thenReturn(1);
      when(
        () => tipsVm.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
          r1,
          League.afl,
        ),
      ).thenReturn(2);

      expect(
        appBadgeOutstandingTipsCount(
          comp: comp([r1]),
          tipsViewModel: tipsVm,
          now: nowOutside,
        ),
        0,
      );
      expect(
        appBadgeOutstandingTipsCount(
          comp: comp([r1]),
          tipsViewModel: tipsVm,
          now: nowInside,
        ),
        3,
      );
    });

    test('refreshTimesForRounds returns the badge activation lead time, and '
        'each game\'s kickoff and tipping deadline', () {
      DateTime deadline(DateTime kickoff) =>
          kickoff.add(const Duration(minutes: 2));
      expect(refreshTimesForRounds(null, tippingDeadline: deadline), isEmpty);
      final g = Game(
        dbkey: 'nrl-01-001',
        league: League.nrl,
        homeTeam: Team(dbkey: 'h', name: 'H', league: League.nrl),
        awayTeam: Team(dbkey: 'a', name: 'A', league: League.nrl),
        location: 'Venue',
        startTimeUTC: DateTime.utc(2030, 1, 5, 14),
        fixtureRoundNumber: 1,
        fixtureMatchNumber: 1,
      );
      final r = DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: DateTime.utc(2030, 1, 5, 12),
        lastGameKickOffUTC: DateTime.utc(2030, 1, 6, 12),
        games: [g],
      );
      expect(refreshTimesForRounds([r], tippingDeadline: deadline), [
        DateTime.utc(2030, 1, 3),
        DateTime.utc(2030, 1, 5, 14),
        DateTime.utc(2030, 1, 5, 14, 2),
      ]);
    });
  });
}
