import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDatabaseEvent extends Mock implements DatabaseEvent {}

class MockDataSnapshot extends Mock implements DataSnapshot {}

class MockDatabaseReference extends Mock implements DatabaseReference {}

class MockTippersViewModel extends Mock implements TippersViewModel {}

void main() {
  late MockTippersViewModel tippersViewModel;
  late MockDatabaseReference database;
  late MockDatabaseReference statsRef;
  late MockDatabaseReference compRef;
  late MockDatabaseReference roundStatsRef;
  late MockDatabaseReference liveScoresRef;
  late MockDatabaseReference gameStatsRef;
  late MockDatabaseReference paidGameStatsRef;
  late StreamController<DatabaseEvent> roundStatsEvents;
  late DAUComp comp;
  late Tipper alice;
  late Tipper bob;

  setUp(() {
    tippersViewModel = MockTippersViewModel();
    database = MockDatabaseReference();
    statsRef = MockDatabaseReference();
    compRef = MockDatabaseReference();
    roundStatsRef = MockDatabaseReference();
    liveScoresRef = MockDatabaseReference();
    gameStatsRef = MockDatabaseReference();
    paidGameStatsRef = MockDatabaseReference();
    roundStatsEvents = StreamController.broadcast();

    comp = DAUComp(
      dbkey: 'comp-1',
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: <DAURound>[
        DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 4, 1),
          lastGameKickOffUTC: DateTime.utc(2026, 4, 2),
        ),
        DAURound(
          dAUroundNumber: 2,
          firstGameKickOffUTC: DateTime.utc(2026, 4, 8),
          lastGameKickOffUTC: DateTime.utc(2026, 4, 9),
        ),
      ],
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
    bob = Tipper(
      dbkey: 'tipper-2',
      authuid: 'auth-2',
      email: 'bob@example.com',
      logon: 'bob@example.com',
      name: 'Bob',
      tipperRole: TipperRole.tipper,
      compsPaidFor: <DAUComp>[comp],
    );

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

    when(() => tippersViewModel.initialLoadComplete).thenAnswer((_) async {});
    when(() => tippersViewModel.selectedTipper).thenReturn(alice);
    when(() => tippersViewModel.tippers).thenReturn(<Tipper>[alice, bob]);
    when(() => tippersViewModel.addListener(any())).thenReturn(null);
    when(() => tippersViewModel.removeListener(any())).thenReturn(null);
    when(() => tippersViewModel.findTipper(any()))
        .thenAnswer((invocation) async {
          switch (invocation.positionalArguments.single as String) {
            case 'tipper-1':
              return alice;
            case 'tipper-2':
              return bob;
            default:
              return null;
          }
        });
  });

  tearDown(() async {
    await roundStatsEvents.close();
  });

  test(
    'calculates comp rank change from round 22 while round 23 is underway',
    () async {
      final now = DateTime.now().toUtc();
      comp.daurounds = List.generate(23, (index) {
        final roundNumber = index + 1;
        final isCurrentRound = roundNumber == 23;
        return DAURound(
          dAUroundNumber: roundNumber,
          firstGameKickOffUTC: isCurrentRound
              ? now.subtract(const Duration(hours: 1))
              : now.subtract(Duration(days: 24 - roundNumber)),
          lastGameKickOffUTC: isCurrentRound
              ? now.add(const Duration(hours: 1))
              : now.subtract(Duration(days: 23 - roundNumber, hours: 7)),
        );
      });

      final viewModel = StatsViewModel(
        comp,
        null,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _settleBackgroundStats();

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Map<String, Map<String, int>>>{
              '22': <String, Map<String, int>>{
                'tipper-1': _roundStatsJson(roundNumber: 22, total: 10),
                'tipper-2': _roundStatsJson(roundNumber: 22, total: 3),
              },
              '23': <String, Map<String, int>>{
                'tipper-1': _roundStatsJson(roundNumber: 23, total: 6),
                'tipper-2': _roundStatsJson(roundNumber: 23, total: 20),
              },
            },
          ),
        ),
      );
      await _settleBackgroundStats();

      final aliceEntry = viewModel.standings.compLeaderboard.singleWhere(
        (entry) => entry.tipper == alice,
      );
      final bobEntry = viewModel.standings.compLeaderboard.singleWhere(
        (entry) => entry.tipper == bob,
      );

      expect(aliceEntry.previousRank, 1);
      expect(aliceEntry.rank, 2);
      expect(aliceEntry.rankChange, -1);
      expect(bobEntry.previousRank, 2);
      expect(bobEntry.rank, 1);
      expect(bobEntry.rankChange, 1);

      viewModel.dispose();
    },
  );

  test(
    'leaves rank change unknown when round one has no previous round',
    () async {
      final viewModel = StatsViewModel(
        comp,
        null,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _settleBackgroundStats();

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Map<String, Map<String, int>>>{
              '1': <String, Map<String, int>>{
                'tipper-1': _roundStatsJson(roundNumber: 1, total: 10),
                'tipper-2': _roundStatsJson(roundNumber: 1, total: 3),
              },
            },
          ),
        ),
      );
      await _settleBackgroundStats();

      final aliceEntry = viewModel.standings.compLeaderboard.singleWhere(
        (entry) => entry.tipper == alice,
      );
      final bobEntry = viewModel.standings.compLeaderboard.singleWhere(
        (entry) => entry.tipper == bob,
      );

      expect(aliceEntry.rank, 1);
      expect(aliceEntry.previousRank, isNull);
      expect(aliceEntry.rankChange, isNull);
      expect(bobEntry.rank, 2);
      expect(bobEntry.previousRank, isNull);
      expect(bobEntry.rankChange, isNull);

      viewModel.dispose();
    },
  );

  test(
    'compares the latest scored round with the previous overlapping round',
    () async {
      final now = DateTime.now().toUtc();
      comp.daurounds = List.generate(23, (index) {
        final roundNumber = index + 1;
        return DAURound(
          dAUroundNumber: roundNumber,
          firstGameKickOffUTC: switch (roundNumber) {
            22 => now.subtract(const Duration(hours: 5)),
            23 => now.subtract(const Duration(hours: 1)),
            _ => now.subtract(Duration(days: 24 - roundNumber)),
          },
          lastGameKickOffUTC: switch (roundNumber) {
            22 => now.subtract(const Duration(hours: 2)),
            23 => now.add(const Duration(hours: 1)),
            _ => now.subtract(Duration(days: 23 - roundNumber, hours: 7)),
          },
        );
      });

      final viewModel = StatsViewModel(
        comp,
        null,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _settleBackgroundStats();

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Map<String, Map<String, int>>>{
              '21': <String, Map<String, int>>{
                'tipper-1': _roundStatsJson(roundNumber: 21, total: 10),
                'tipper-2': _roundStatsJson(roundNumber: 21, total: 3),
              },
              '22': <String, Map<String, int>>{
                'tipper-1': _roundStatsJson(roundNumber: 22, total: 0),
                'tipper-2': _roundStatsJson(roundNumber: 22, total: 20),
              },
              '23': <String, Map<String, int>>{
                'tipper-1': _roundStatsJson(roundNumber: 23, total: 20),
                'tipper-2': _roundStatsJson(roundNumber: 23, total: 0),
              },
            },
          ),
        ),
      );
      await _settleBackgroundStats();

      final aliceEntry = viewModel.standings.compLeaderboard.singleWhere(
        (entry) => entry.tipper == alice,
      );
      final bobEntry = viewModel.standings.compLeaderboard.singleWhere(
        (entry) => entry.tipper == bob,
      );

      expect(aliceEntry.previousRank, 2);
      expect(aliceEntry.rank, 1);
      expect(aliceEntry.rankChange, 1);
      expect(bobEntry.previousRank, 1);
      expect(bobEntry.rank, 2);
      expect(bobEntry.rankChange, -1);

      viewModel.dispose();
    },
  );

  test(
    'ignores unscored structural tail rounds when calculating rank change',
    () async {
      final now = DateTime.now().toUtc();
      comp.daurounds = List.generate(26, (index) {
        final roundNumber = index + 1;
        return DAURound(
          dAUroundNumber: roundNumber,
          firstGameKickOffUTC: roundNumber >= 24
              ? now.add(Duration(days: roundNumber - 19))
              : now.subtract(Duration(days: 24 - roundNumber)),
          lastGameKickOffUTC: roundNumber >= 24
              ? now.add(Duration(days: roundNumber - 18))
              : now.subtract(Duration(days: 23 - roundNumber, hours: 7)),
        );
      });

      final viewModel = StatsViewModel(
        comp,
        null,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _settleBackgroundStats();

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Map<String, Map<String, int>>>{
              '22': <String, Map<String, int>>{
                'tipper-1': _roundStatsJson(roundNumber: 22, total: 10),
                'tipper-2': _roundStatsJson(roundNumber: 22, total: 3),
              },
              '23': <String, Map<String, int>>{
                'tipper-1': _roundStatsJson(roundNumber: 23, total: 0),
                'tipper-2': _roundStatsJson(roundNumber: 23, total: 20),
              },
              for (final roundNumber in <int>[24, 25, 26])
                '$roundNumber': <String, Map<String, int>>{
                  'tipper-1': _roundStatsJson(
                    roundNumber: roundNumber,
                    total: 0,
                    hasScoring: false,
                  ),
                  'tipper-2': _roundStatsJson(
                    roundNumber: roundNumber,
                    total: 0,
                    hasScoring: false,
                  ),
                },
            },
          ),
        ),
      );
      await _settleBackgroundStats();

      final aliceEntry = viewModel.standings.compLeaderboard.singleWhere(
        (entry) => entry.tipper == alice,
      );
      final bobEntry = viewModel.standings.compLeaderboard.singleWhere(
        (entry) => entry.tipper == bob,
      );

      expect(aliceEntry.previousRank, 1);
      expect(aliceEntry.rank, 2);
      expect(aliceEntry.rankChange, -1);
      expect(bobEntry.previousRank, 2);
      expect(bobEntry.rank, 1);
      expect(bobEntry.rankChange, 1);

      viewModel.dispose();
    },
  );

  test(
    'a tip alone, before any game is scored, leaves the leaderboard empty',
    () async {
      // The backend writes a tipper's round row as soon as they tip, all zeros
      // until a game in the round has a score.
      final viewModel = StatsViewModel(
        comp,
        null,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _settleBackgroundStats();

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Map<String, Map<String, int>>>{
              '1': <String, Map<String, int>>{
                'tipper-1': _roundStatsJson(
                  roundNumber: 1,
                  total: 0,
                  hasScoring: false,
                ),
              },
            },
          ),
        ),
      );
      await _settleBackgroundStats();

      expect(viewModel.standings.compLeaderboard, isEmpty);
      viewModel.dispose();
    },
  );

  test(
    'a game scored live, with no official score yet, fills the leaderboard',
    () async {
      // Backend scoring counts a crowdsourced live score like an official one,
      // so the round has max points even while every tipper is on zero.
      final viewModel = StatsViewModel(
        comp,
        null,
        tippersViewModel,
        database: database,
        signedIn: () => Stream.value(true),
      );
      await _settleBackgroundStats();

      roundStatsEvents.add(
        _databaseEvent(
          _snapshot(
            exists: true,
            value: <String, Map<String, Map<String, int>>>{
              '1': <String, Map<String, int>>{
                'tipper-1': _roundStatsJson(roundNumber: 1, total: 0),
              },
            },
          ),
        ),
      );
      await _settleBackgroundStats();

      expect(viewModel.standings.compLeaderboard.single.tipper, alice);
      viewModel.dispose();
    },
  );

  test('a round nobody has tipped yet has an empty leaderboard, even when a '
      'later round has stats', () async {
    // A tip in round 2 writes stats for round 2 only; round 1 has none.
    final viewModel = StatsViewModel(
      comp,
      null,
      tippersViewModel,
      database: database,
      signedIn: () => Stream.value(true),
    );
    await _settleBackgroundStats();

    roundStatsEvents.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <String, Map<String, Map<String, int>>>{
            '2': <String, Map<String, int>>{
              'tipper-1': _roundStatsJson(
                roundNumber: 2,
                total: 0,
                hasScoring: false,
              ),
            },
          },
        ),
      ),
    );
    await _settleBackgroundStats();

    expect(viewModel.standings.roundLeaderboard(1), isEmpty);
    expect(viewModel.standings.roundLeaderboard(2).keys, [alice]);
    viewModel.dispose();
  });

  test('ranks each round by its own points, and a tipper missing from the '
      'previous round gets no rank change', () async {
    final viewModel = StatsViewModel(
      comp,
      null,
      tippersViewModel,
      database: database,
      signedIn: () => Stream.value(true),
    );
    await _settleBackgroundStats();

    roundStatsEvents.add(
      _databaseEvent(
        _snapshot(
          exists: true,
          value: <Object?>[
            null,
            <String, Map<String, int>>{
              'tipper-2': _roundStatsJson(roundNumber: 1, total: 3),
            },
            <String, Map<String, int>>{
              'tipper-1': _roundStatsJson(roundNumber: 2, total: 10),
              'tipper-2': _roundStatsJson(roundNumber: 2, total: 6),
            },
          ],
        ),
      ),
    );
    await _settleBackgroundStats();

    final roundOne = viewModel.standings.roundLeaderboard(1);
    final roundTwo = viewModel.standings.roundLeaderboard(2);
    expect(roundOne.containsKey(alice), isFalse);
    expect(roundOne[bob]?.rank, 1);
    expect(roundTwo[alice]?.rank, 1);
    expect(roundTwo[bob]?.rank, 2);
    expect(roundTwo[bob]?.rankChange, -1);
    expect(roundTwo[alice]?.rankChange, 0);

    viewModel.dispose();
  });
}

Future<void> _settleBackgroundStats() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(.zero);
  }
}

MockDatabaseEvent _databaseEvent(DataSnapshot snapshot) {
  final event = MockDatabaseEvent();
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

MockDataSnapshot _snapshot({required bool exists, required Object value}) {
  final snapshot = MockDataSnapshot();
  when(() => snapshot.exists).thenReturn(exists);
  when(() => snapshot.value).thenReturn(value);
  return snapshot;
}

Map<String, int> _roundStatsJson({
  required int roundNumber,
  required int total,
  bool hasScoring = true,
}) {
  return RoundStats(
    roundNumber: roundNumber,
    aflPoints: 0,
    aflMaxPoints: hasScoring ? 1 : 0,
    aflMarginTips: 0,
    aflMarginUPS: 0,
    nrlPoints: total,
    nrlMaxPoints: hasScoring ? total + 1 : 0,
    nrlMarginTips: 0,
    nrlMarginUPS: 0,
    rank: 0,
    rankChange: 0,
    nrlTipsOutstanding: 0,
    aflTipsOutstanding: 0,
  ).toJson();
}
