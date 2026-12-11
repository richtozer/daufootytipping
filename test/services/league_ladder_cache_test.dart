import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/services/league_ladder_cache.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/teams_viewmodel.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _MockTeamsViewModel extends Mock implements TeamsViewModel {}

void main() {
  group('LeagueLadderCache', () {
    late LeagueLadderCache cache;
    late _MockGamesViewModel mockGamesVM;
    late _MockTeamsViewModel mockTeamsVM;
    late DAUComp comp;

    Team team(String key) =>
        Team(dbkey: key, name: key.toUpperCase(), league: League.nrl);

    Game finishedGame(
      String key,
      Team home,
      Team away,
      DateTime start,
      int homeScore,
      int awayScore,
    ) => Game(
      dbkey: key,
      league: League.nrl,
      homeTeam: home,
      awayTeam: away,
      location: 'X',
      startTimeUTC: start.toUtc(),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
      scoring: Scoring(homeTeamScore: homeScore, awayTeamScore: awayScore),
    );

    setUp(() {
      cache = LeagueLadderCache();
      mockGamesVM = _MockGamesViewModel();
      mockTeamsVM = _MockTeamsViewModel();
      comp = DAUComp(
        dbkey: 'c1',
        name: 'Comp 1',
        aflFixtureJsonURL: Uri.parse('https://afl'),
        nrlFixtureJsonURL: Uri.parse('https://nrl'),
        daurounds: const <DAURound>[],
      );
      when(() => mockGamesVM.teamsViewModel).thenReturn(mockTeamsVM);
    });

    tearDown(() {
      cache.dispose();
    });

    test(
      'returns unavailable when selectedComp or gamesViewModel is null',
      () async {
        expect(
          cache.availability(League.nrl),
          LeagueLadderAvailability.unknown,
        );

        final noComp = await cache.getOrCalculate(
          league: League.nrl,
          selectedComp: null,
          gamesViewModel: mockGamesVM,
          isStillShowing: (_, _) => true,
        );
        expect(noComp, isNull);
        expect(
          cache.availability(League.nrl),
          LeagueLadderAvailability.unavailable,
        );

        cache.clear(league: League.nrl);
        expect(
          cache.availability(League.nrl),
          LeagueLadderAvailability.unknown,
        );

        final noGamesVm = await cache.getOrCalculate(
          league: League.nrl,
          selectedComp: comp,
          gamesViewModel: null,
          isStillShowing: (_, _) => true,
        );
        expect(noGamesVm, isNull);
        expect(
          cache.availability(League.nrl),
          LeagueLadderAvailability.unavailable,
        );
      },
    );

    test('caches calculated ladder, deduplicates concurrent calls, and clears cleanly', () async {
      final now = DateTime.now().toUtc();
      final a = team('nrl-a');
      final b = team('nrl-b');
      final games = [
        finishedGame(
          'nrl-01-001',
          a,
          b,
          now.subtract(const Duration(hours: 24)),
          12,
          8,
        ),
      ];
      final completer = Completer<List<Game>>();
      when(() => mockTeamsVM.groupedTeams).thenReturn({
        'nrl': [a, b],
      });
      when(() => mockGamesVM.getGames()).thenAnswer((_) => completer.future);

      final f1 = cache.getOrCalculate(
        league: League.nrl,
        selectedComp: comp,
        gamesViewModel: mockGamesVM,
        isStillShowing: (_, _) => true,
      );
      final f2 = cache.getOrCalculate(
        league: League.nrl,
        selectedComp: comp,
        gamesViewModel: mockGamesVM,
        isStillShowing: (_, _) => true,
      );
      completer.complete(games);

      final results = await Future.wait([f1, f2]);
      expect(results[0], isNotNull);
      expect(results[1], same(results[0]));
      expect(cache.availability(League.nrl), LeagueLadderAvailability.ready);
      verify(() => mockGamesVM.getGames()).called(1);

      final cached = await cache.getOrCalculate(
        league: League.nrl,
        selectedComp: comp,
        gamesViewModel: mockGamesVM,
        isStillShowing: (_, _) => true,
      );
      expect(cached, same(results[0]));
      verifyNever(() => mockGamesVM.getGames());

      cache.bumpRevision();
      expect(cache.revision.value, 1);

      cache.clear();
      expect(cache.availability(League.nrl), LeagueLadderAvailability.unknown);
    });

    test(
      'does not cache result when selected comp changed during calculation',
      () async {
        final now = DateTime.now().toUtc();
        final a = team('nrl-a');
        final b = team('nrl-b');
        final games = [
          finishedGame(
            'nrl-01-001',
            a,
            b,
            now.subtract(const Duration(hours: 24)),
            12,
            8,
          ),
        ];
        when(() => mockTeamsVM.groupedTeams).thenReturn({
          'nrl': [a, b],
        });
        when(() => mockGamesVM.getGames()).thenAnswer((_) async => games);

        var stillShowing = true;
        final completer = Completer<List<Game>>();
        when(() => mockGamesVM.getGames()).thenAnswer((_) => completer.future);

        final future = cache.getOrCalculate(
          league: League.nrl,
          selectedComp: comp,
          gamesViewModel: mockGamesVM,
          isStillShowing: (_, _) => stillShowing,
        );
        stillShowing = false;
        completer.complete(games);

        final ladder = await future;
        expect(ladder, isNotNull);
        expect(
          cache.availability(League.nrl),
          LeagueLadderAvailability.unknown,
        );
      },
    );
  });
}
