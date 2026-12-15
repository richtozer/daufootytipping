import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDatabaseReference extends Mock implements DatabaseReference {}

class MockDatabaseEvent extends Mock implements DatabaseEvent {}

class MockDataSnapshot extends Mock implements DataSnapshot {}

class MockTippersViewModel extends Mock implements TippersViewModel {}

class MockGamesViewModel extends Mock implements GamesViewModel {}

void main() {
  late MockDatabaseReference database;
  late MockDatabaseReference statsRef;
  late MockDatabaseReference compRef;
  late MockDatabaseReference roundStatsRef;
  late MockDatabaseReference liveScoresRef;
  late MockDatabaseReference gameStatsRef;
  late MockDatabaseReference paidGameStatsRef;
  late StreamController<DatabaseEvent> roundStatsEvents;
  late MockTippersViewModel tippersViewModel;
  late MockGamesViewModel gamesViewModel;
  late DAUComp comp;
  late DAURound round;
  late Game game;
  late Tipper alice;

  setUp(() {
    database = MockDatabaseReference();
    statsRef = MockDatabaseReference();
    compRef = MockDatabaseReference();
    roundStatsRef = MockDatabaseReference();
    liveScoresRef = MockDatabaseReference();
    gameStatsRef = MockDatabaseReference();
    paidGameStatsRef = MockDatabaseReference();
    roundStatsEvents = StreamController.broadcast();
    tippersViewModel = MockTippersViewModel();
    gamesViewModel = MockGamesViewModel();

    round = DAURound(
      dAUroundNumber: 1,
      firstGameKickOffUTC: DateTime.utc(2030, 1, 1),
      lastGameKickOffUTC: DateTime.utc(2030, 1, 2),
    );
    comp = DAUComp(
      dbkey: 'comp-1',
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: <DAURound>[round],
    );
    alice = Tipper(
      dbkey: 'tipper-1',
      authuid: 'auth-1',
      email: 'alice@example.com',
      logon: 'alice@example.com',
      name: 'Alice',
      tipperRole: TipperRole.tipper,
      compsPaidFor: <DAUComp>[comp],
    );
    game = Game(
      dbkey: 'nrl-01-001',
      league: League.nrl,
      homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
      awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
      location: 'Stadium',
      startTimeUTC: DateTime.utc(2030, 1, 1, 12),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
    );
    round.games = [game];

    when(() => database.child(p.statsPathRoot)).thenReturn(statsRef);
    when(() => statsRef.child('comp-1')).thenReturn(compRef);
    when(() => compRef.child(p.roundStatsBackendRoot))
        .thenReturn(roundStatsRef);
    when(() => compRef.child(p.liveScoresBackendRoot))
        .thenReturn(liveScoresRef);
    when(() => compRef.child(p.gameStatsBackendRoot)).thenReturn(gameStatsRef);
    when(() => gameStatsRef.child('paid')).thenReturn(paidGameStatsRef);
    when(() => roundStatsRef.onValue)
        .thenAnswer((_) => roundStatsEvents.stream);
    when(() => liveScoresRef.onValue).thenAnswer((_) => const Stream.empty());
    when(() => paidGameStatsRef.onValue)
        .thenAnswer((_) => const Stream.empty());

    when(() => gamesViewModel.addListener(any())).thenReturn(null);
    when(() => gamesViewModel.removeListener(any())).thenReturn(null);

    when(() => tippersViewModel.initialLoadComplete).thenAnswer((_) async {});
    when(() => tippersViewModel.selectedTipper).thenReturn(alice);
    when(() => tippersViewModel.tippers).thenReturn(<Tipper>[alice]);
    when(() => tippersViewModel.addListener(any())).thenReturn(null);
    when(() => tippersViewModel.removeListener(any())).thenReturn(null);
    when(() => tippersViewModel.findTipper('tipper-1')).thenAnswer((_) async {
      return alice;
    });
  });

  tearDown(() async {
    await roundStatsEvents.close();
  });

  test(
    'backend round stats map keys are converted to zero-based indexes',
    () async {
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _pump();

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Object?>{
              '1': <String, Object?>{
                'tipper-1': RoundStats(
                  roundNumber: 1,
                  aflPoints: 2,
                  aflMaxPoints: 4,
                  aflMarginTips: 1,
                  aflMarginUPS: 0,
                  nrlPoints: 6,
                  nrlMaxPoints: 8,
                  nrlMarginTips: 2,
                  nrlMarginUPS: 1,
                  rank: 1,
                  rankChange: 0,
                  nrlTipsOutstanding: 0,
                  aflTipsOutstanding: 0,
                ).toJson(),
              },
            },
          ),
        ),
      );
      await _pump();

      expect(viewModel.standings.roundLeaderboard(1), contains(alice));
      expect(viewModel.standings.roundLeaderboard(2), isEmpty);

      final roundStats = viewModel.standings.scoringRoundStats(
        round.dAUroundNumber,
        alice,
      );
      expect(roundStats.aflPoints, 2);
      expect(roundStats.nrlPoints, 6);

      viewModel.dispose();
    },
  );

  test(
    'backend round stats list keys are converted to zero-based indexes',
    () async {
      final roundTwo = DAURound(
        dAUroundNumber: 2,
        firstGameKickOffUTC: DateTime.utc(2030, 1, 8),
        lastGameKickOffUTC: DateTime.utc(2030, 1, 9),
      );
      comp.daurounds = [round, roundTwo];

      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _pump();

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <Object?>[
              null,
              <String, Object?>{
                'tipper-1': RoundStats(
                  roundNumber: 1,
                  aflPoints: 2,
                  aflMaxPoints: 4,
                  aflMarginTips: 1,
                  aflMarginUPS: 0,
                  nrlPoints: 6,
                  nrlMaxPoints: 8,
                  nrlMarginTips: 2,
                  nrlMarginUPS: 1,
                  rank: 1,
                  rankChange: 0,
                  nrlTipsOutstanding: 0,
                  aflTipsOutstanding: 0,
                ).toJson(),
              },
              <String, Object?>{
                'tipper-1': RoundStats(
                  roundNumber: 2,
                  aflPoints: 4,
                  aflMaxPoints: 6,
                  aflMarginTips: 1,
                  aflMarginUPS: 1,
                  nrlPoints: 8,
                  nrlMaxPoints: 10,
                  nrlMarginTips: 2,
                  nrlMarginUPS: 2,
                  rank: 1,
                  rankChange: 0,
                  nrlTipsOutstanding: 0,
                  aflTipsOutstanding: 0,
                ).toJson(),
              },
            ],
          ),
        ),
      );
      await _pump();

      expect(viewModel.standings.roundLeaderboard(1), contains(alice));
      expect(viewModel.standings.roundLeaderboard(2), contains(alice));
      expect(viewModel.standings.roundLeaderboard(3), isEmpty);

      final roundOneStats = viewModel.standings.scoringRoundStats(
        round.dAUroundNumber,
        alice,
      );
      final roundTwoStats = viewModel.standings.scoringRoundStats(
        roundTwo.dAUroundNumber,
        alice,
      );
      expect(roundOneStats.roundNumber, 1);
      expect(roundOneStats.aflPoints, 2);
      expect(roundTwoStats.roundNumber, 2);
      expect(roundTwoStats.aflPoints, 4);

      viewModel.dispose();
    },
  );

  test(
    'a round with no stats for a tipper gives zero stats and no history entry',
    () async {
      final roundTwo = DAURound(
        dAUroundNumber: 2,
        firstGameKickOffUTC: DateTime.utc(2030, 1, 8),
        lastGameKickOffUTC: DateTime.utc(2030, 1, 9),
      );
      comp.daurounds = [round, roundTwo];
      final bob = Tipper(
        dbkey: 'tipper-2',
        authuid: 'auth-2',
        email: 'bob@example.com',
        name: 'Bob',
        tipperRole: TipperRole.tipper,
        compsPaidFor: <DAUComp>[comp],
      );
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _pump();

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Object?>{
              '1': <String, Object?>{'tipper-1': _roundStatsJson(aflPoints: 2)},
            },
          ),
        ),
      );
      await _pump();

      final roundTwoStats = viewModel.standings.scoringRoundStats(
        roundTwo.dAUroundNumber,
        alice,
      );
      expect(roundTwoStats.roundNumber, 2);
      expect(roundTwoStats.aflPoints, 0);
      expect(roundTwoStats.rank, 0);
      final bobRoundOneStats = viewModel.standings.scoringRoundStats(
        round.dAUroundNumber,
        bob,
      );
      expect(bobRoundOneStats.roundNumber, 1);
      expect(bobRoundOneStats.aflPoints, 0);
      expect(
        viewModel.standings
            .tipperRoundPoints(alice)
            .map((stats) => stats.aflPoints),
        <int>[2],
      );
      expect(viewModel.standings.tipperRoundPoints(bob), isEmpty);

      viewModel.dispose();
    },
  );

  test(
    'round stats that are neither a list nor a map load as no rounds',
    () async {
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _pump();

      roundStatsEvents.add(
        _databaseEvent(_snapshot(exists: true, value: 'not round stats')),
      );
      await _pump();

      expect(viewModel.standings.roundLeaderboard(1), isEmpty);
      expect(viewModel.standings.tipperRoundPoints(alice), isEmpty);

      viewModel.dispose();
    },
  );

  test(
    'clears removed rounds when backend shrinks or deletes round_stats',
    () async {
      final roundTwo = DAURound(
        dAUroundNumber: 2,
        firstGameKickOffUTC: DateTime.utc(2030, 1, 8),
        lastGameKickOffUTC: DateTime.utc(2030, 1, 9),
      );
      comp.daurounds = [round, roundTwo];
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _pump();

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Object?>{
              '1': <String, Object?>{'tipper-1': _roundStatsJson(aflPoints: 2)},
              '2': <String, Object?>{
                'tipper-1': RoundStats(
                  roundNumber: 2,
                  aflPoints: 4,
                  aflMaxPoints: 4,
                  aflMarginTips: 0,
                  aflMarginUPS: 0,
                  nrlPoints: 0,
                  nrlMaxPoints: 0,
                  nrlMarginTips: 0,
                  nrlMarginUPS: 0,
                  rank: 1,
                  rankChange: 0,
                  nrlTipsOutstanding: 0,
                  aflTipsOutstanding: 0,
                ).toJson(),
              },
            },
          ),
        ),
      );
      await _pump();

      expect(viewModel.standings.compLeaderboard.single.total, 6);
      expect(viewModel.standings.roundWinners.keys, [0, 1]);
      expect(viewModel.standings.roundLeaderboard(2), contains(alice));

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Object?>{
              '1': <String, Object?>{'tipper-1': _roundStatsJson(aflPoints: 2)},
            },
          ),
        ),
      );
      await _pump();

      expect(viewModel.standings.compLeaderboard.single.total, 2);
      expect(viewModel.standings.roundWinners.keys, [0]);
      expect(viewModel.standings.roundLeaderboard(2), isEmpty);
      expect(
        viewModel.standings.tipperRoundPoints(alice).map((s) => s.roundNumber),
        [1],
      );
      expect(viewModel.standings.scoringRoundStats(2, alice).aflPoints, 0);

      roundStatsEvents.add(
        _databaseEvent(_snapshot(exists: false, value: null)),
      );
      await _pump();

      expect(viewModel.standings.compLeaderboard, isEmpty);
      expect(viewModel.standings.roundWinners, isEmpty);
      expect(viewModel.standings.roundLeaderboard(1), isEmpty);
      expect(viewModel.standings.tipperRoundPoints(alice), isEmpty);
      expect(viewModel.standings.scoringRoundStats(1, alice).roundNumber, 0);

      viewModel.dispose();
    },
  );
}

Future<void> _pump() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(.zero);
  }
}

Map<String, Object?> _roundStatsJson({required int aflPoints}) {
  return RoundStats(
    roundNumber: 1,
    aflPoints: aflPoints,
    aflMaxPoints: 4,
    aflMarginTips: 0,
    aflMarginUPS: 0,
    nrlPoints: 0,
    nrlMaxPoints: 0,
    nrlMarginTips: 0,
    nrlMarginUPS: 0,
    rank: 1,
    rankChange: 0,
    nrlTipsOutstanding: 0,
    aflTipsOutstanding: 0,
  ).toJson();
}

MockDatabaseEvent _databaseEvent(DataSnapshot snapshot) {
  final event = MockDatabaseEvent();
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

MockDataSnapshot _snapshot({required bool exists, required Object? value}) {
  final snapshot = MockDataSnapshot();
  when(() => snapshot.exists).thenReturn(exists);
  when(() => snapshot.value).thenReturn(value);
  return snapshot;
}
