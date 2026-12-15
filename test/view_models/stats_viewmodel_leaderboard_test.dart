import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockDatabaseReference extends Mock implements DatabaseReference {}

class _MockDatabaseEvent extends Mock implements DatabaseEvent {}

class _MockDataSnapshot extends Mock implements DataSnapshot {}

class _MockTippersViewModel extends Mock implements TippersViewModel {}

class _MockGamesViewModel extends Mock implements GamesViewModel {}

Tipper _tipper(String key, {DAUComp? paidFor}) => Tipper(
  dbkey: key,
  authuid: 'auth-$key',
  email: '$key@example.com',
  logon: '$key@example.com',
  name: key,
  tipperRole: TipperRole.tipper,
  compsPaidFor: paidFor == null ? <DAUComp>[] : <DAUComp>[paidFor],
);

/// A round's stats for one tipper: [afl] and [nrl] points out of a scored
/// game in each league.
Map<String, Object?> _stats(int roundNumber, {int afl = 0, int nrl = 0}) =>
    RoundStats(
      roundNumber: roundNumber,
      aflPoints: afl,
      aflMaxPoints: 4,
      aflMarginTips: afl,
      aflMarginUPS: 0,
      nrlPoints: nrl,
      nrlMaxPoints: 4,
      nrlMarginTips: 0,
      nrlMarginUPS: nrl,
      rank: 0,
      rankChange: 0,
      nrlTipsOutstanding: 0,
      aflTipsOutstanding: 0,
    ).toJson();

DatabaseEvent _roundPointsEvent(Map<String, Object?> rounds) {
  final snapshot = _MockDataSnapshot();
  final event = _MockDatabaseEvent();
  when(() => snapshot.exists).thenReturn(true);
  when(() => snapshot.value).thenReturn(rounds);
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

/// The comp leaderboard and round winners built from every tipper's round
/// stats: ranks shared by ties, the rank change since the round before, round
/// wins, and only the tippers whose paid status matches the viewer's.
void main() {
  late StatsViewModel viewModel;
  late StreamController<DatabaseEvent> roundStatsEvents;

  setUp(() async {
    final comp = DAUComp(
      dbkey: 'comp-1',
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: <DAURound>[
        DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2030, 1, 1),
          lastGameKickOffUTC: DateTime.utc(2030, 1, 2),
        ),
        DAURound(
          dAUroundNumber: 2,
          firstGameKickOffUTC: DateTime.utc(2030, 1, 8),
          lastGameKickOffUTC: DateTime.utc(2030, 1, 9),
        ),
      ],
    );
    final tippers = <Tipper>[
      for (final key in ['viewer', 'bob', 'alice', 'zed'])
        _tipper(key, paidFor: comp),
      _tipper('free'),
    ];
    final database = _MockDatabaseReference();
    final statsRef = _MockDatabaseReference();
    final compRef = _MockDatabaseReference();
    final roundStatsRef = _MockDatabaseReference();
    final liveScoresRef = _MockDatabaseReference();
    final gameStatsRef = _MockDatabaseReference();
    final paidGameStatsRef = _MockDatabaseReference();
    roundStatsEvents = StreamController.broadcast();
    final tippersViewModel = _MockTippersViewModel();
    final gamesViewModel = _MockGamesViewModel();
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
    when(() => tippersViewModel.selectedTipper).thenReturn(tippers.first);
    when(() => tippersViewModel.tippers).thenReturn(tippers);
    when(() => tippersViewModel.addListener(any())).thenReturn(null);
    when(() => tippersViewModel.removeListener(any())).thenReturn(null);

    viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => Stream.value(true),
      database: database,
    );
    await _pump();
    roundStatsEvents.add(
      _roundPointsEvent({
        '1': {
          'viewer': _stats(1, afl: 2, nrl: 3),
          'alice': _stats(1, afl: 5),
          'bob': _stats(1, nrl: 3),
          'zed': _stats(1, afl: 1),
          'free': _stats(1, afl: 9),
        },
        '2': {
          'viewer': _stats(2, nrl: 1),
          'alice': _stats(2, afl: 2),
          'bob': _stats(2, afl: 4),
          'zed': _stats(2, nrl: 4),
          'free': _stats(2, nrl: 9),
        },
        // A finals round past the comp's rounds counts for nothing.
        '3': {'viewer': _stats(3, afl: 50)},
      }),
    );
    await _pump();
  });

  tearDown(() async {
    viewModel.dispose();
    await roundStatsEvents.close();
  });

  test('ranks the leaderboard with ties sharing a rank, then by name', () {
    expect(
      [
        for (final entry in viewModel.standings.compLeaderboard)
          (
            entry.tipper.name,
            entry.rank,
            entry.total,
            entry.aFL,
            entry.nRL,
            entry.previousRank,
            entry.rankChange,
          ),
      ],
      [
        ('alice', 1, 7, 7, 0, 1, 0),
        ('bob', 1, 7, 4, 3, 3, 2),
        ('viewer', 3, 6, 2, 4, 1, -2),
        ('zed', 4, 5, 1, 4, 4, 0),
      ],
    );
  });

  test('ranks each round with ties sharing a rank, and the change since '
      'the round before', () {
    Map<String, (int, int)> roundRanks(int roundNumber) => {
      for (final entry
          in viewModel.standings.roundLeaderboard(roundNumber).entries)
        entry.key.name: (entry.value.rank, entry.value.rankChange),
    };

    expect(roundRanks(1), {
      'viewer': (1, 0),
      'alice': (1, 0),
      'bob': (3, 0),
      'zed': (4, 0),
    });
    expect(roundRanks(2), {
      'bob': (1, 2),
      'zed': (1, 3),
      'alice': (3, -2),
      'viewer': (4, -3),
    });
  });

  test('adds up margins and upsets across the rounds', () {
    final alice = viewModel.standings.compLeaderboard.first;

    expect(
      (alice.aflMargins, alice.aflUPS, alice.nrlMargins, alice.nrlUPS),
      (7, 0, 0, 0),
    );
    final viewer = viewModel.standings.compLeaderboard[2];
    expect(
      (viewer.aflMargins, viewer.aflUPS, viewer.nrlMargins, viewer.nrlUPS),
      (2, 0, 0, 4),
    );
  });

  test('names every tipper on the top score as a round winner', () {
    expect(
      {
        for (final round in viewModel.standings.roundWinners.entries)
          round.key: {
            for (final winner in round.value)
              (winner.tipper.name, winner.roundNumber, winner.total),
          },
      },
      {
        0: {('viewer', 1, 5), ('alice', 1, 5)},
        1: {('bob', 2, 4), ('zed', 2, 4)},
      },
    );
    expect(
      {
        for (final entry in viewModel.standings.compLeaderboard)
          entry.tipper.name: entry.numRoundsWon,
      },
      {'alice': 1, 'bob': 1, 'viewer': 1, 'zed': 1},
    );
  });
}

Future<void> _pump() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(.zero);
  }
}
