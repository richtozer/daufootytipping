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
import 'package:flutter/foundation.dart';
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
  late MockDatabaseReference freeGameStatsRef;
  late StreamController<DatabaseEvent> roundStatsEvents;
  late MockTippersViewModel tippersViewModel;
  late MockGamesViewModel gamesViewModel;
  late DAUComp comp;
  late Tipper viewer;
  late Tipper originalTipper;
  late VoidCallback tippersListener;

  setUp(() {
    database = MockDatabaseReference();
    statsRef = MockDatabaseReference();
    compRef = MockDatabaseReference();
    roundStatsRef = MockDatabaseReference();
    liveScoresRef = MockDatabaseReference();
    gameStatsRef = MockDatabaseReference();
    paidGameStatsRef = MockDatabaseReference();
    freeGameStatsRef = MockDatabaseReference();
    roundStatsEvents = StreamController.broadcast();
    tippersViewModel = MockTippersViewModel();
    gamesViewModel = MockGamesViewModel();

    comp = DAUComp(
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
      ],
    );
    viewer = _tipper('viewer', paidFor: comp);
    originalTipper = _tipper('new-tipper');

    when(() => database.child(p.statsPathRoot)).thenReturn(statsRef);
    when(() => statsRef.child('comp-1')).thenReturn(compRef);
    when(() => compRef.child(p.roundStatsBackendRoot))
        .thenReturn(roundStatsRef);
    when(() => compRef.child(p.liveScoresBackendRoot))
        .thenReturn(liveScoresRef);
    when(() => compRef.child(p.gameStatsBackendRoot)).thenReturn(gameStatsRef);
    when(() => gameStatsRef.child('paid')).thenReturn(paidGameStatsRef);
    when(() => gameStatsRef.child('free')).thenReturn(freeGameStatsRef);
    when(() => roundStatsRef.onValue)
        .thenAnswer((_) => roundStatsEvents.stream);
    when(() => liveScoresRef.onValue).thenAnswer((_) => const Stream.empty());
    when(() => paidGameStatsRef.onValue)
        .thenAnswer((_) => const Stream.empty());
    when(() => freeGameStatsRef.onValue)
        .thenAnswer((_) => const Stream.empty());
    when(() => gamesViewModel.addListener(any())).thenReturn(null);
    when(() => gamesViewModel.removeListener(any())).thenReturn(null);
    when(() => tippersViewModel.initialLoadComplete).thenAnswer((_) async {});
    when(() => tippersViewModel.selectedTipper).thenReturn(viewer);
    when(() => tippersViewModel.tippers)
        .thenReturn(<Tipper>[viewer, originalTipper]);
    when(() => tippersViewModel.findTipper('new-tipper'))
        .thenAnswer((_) async => originalTipper);
    when(() => tippersViewModel.addListener(any())).thenAnswer((invocation) {
      tippersListener = invocation.positionalArguments.single as VoidCallback;
    });
    when(() => tippersViewModel.removeListener(any())).thenReturn(null);
  });

  tearDown(() async {
    await roundStatsEvents.close();
  });

  test(
    'moves existing stats into paid cohort when tipper becomes paid',
    () async {
      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        signedIn: () => Stream.value(true),
        database: database,
      );
      await _pump();

      roundStatsEvents.add(_roundPointsEvent());
      await _pump();
      expect(viewModel.standings.compLeaderboard, isEmpty);

      final paidTipper = _tipper('new-tipper', paidFor: comp);
      when(() => tippersViewModel.tippers)
          .thenReturn(<Tipper>[viewer, paidTipper]);

      tippersListener();
      await _pump();

      expect(
        viewModel.standings.compLeaderboard.map((entry) => entry.tipper),
        contains(same(paidTipper)),
      );

      viewModel.dispose();
    },
  );

  test(
    'moves existing stats into free cohort when tipper becomes free',
    () async {
      viewer = _tipper('viewer');
      originalTipper = _tipper('new-tipper', paidFor: comp);
      when(() => tippersViewModel.selectedTipper).thenReturn(viewer);
      when(() => tippersViewModel.tippers)
          .thenReturn(<Tipper>[viewer, originalTipper]);
      when(() => tippersViewModel.findTipper('new-tipper'))
          .thenAnswer((_) async => originalTipper);

      final viewModel = StatsViewModel(
        comp,
        gamesViewModel,
        tippersViewModel,
        signedIn: () => Stream.value(true),
        database: database,
      );
      await _pump();

      roundStatsEvents.add(_roundPointsEvent());
      await _pump();
      expect(viewModel.standings.compLeaderboard, isEmpty);

      final freeTipper = _tipper('new-tipper');
      when(() => tippersViewModel.tippers)
          .thenReturn(<Tipper>[viewer, freeTipper]);

      tippersListener();
      await _pump();

      expect(
        viewModel.standings.compLeaderboard.map((entry) => entry.tipper),
        contains(same(freeTipper)),
      );

      viewModel.dispose();
    },
  );

  test('keeps stats that arrive before a new tipper snapshot', () async {
    when(() => tippersViewModel.tippers).thenReturn(<Tipper>[viewer]);
    when(() => tippersViewModel.findTipper('new-tipper'))
        .thenAnswer((_) async => null);

    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => Stream.value(true),
      database: database,
    );
    await _pump();

    roundStatsEvents.add(_roundPointsEvent());
    await _pump();
    expect(viewModel.standings.compLeaderboard, isEmpty);

    final paidTipper = _tipper('new-tipper', paidFor: comp);
    when(() => tippersViewModel.tippers)
        .thenReturn(<Tipper>[viewer, paidTipper]);

    tippersListener();
    await _pump();

    expect(
      viewModel.standings.compLeaderboard.map((entry) => entry.tipper),
      contains(same(paidTipper)),
    );

    viewModel.dispose();
  });

  test('a paid-status change arriving mid-update ends with the leaderboard in the right cohort', () async {
    final freeViewer = _tipper('viewer');
    final paidViewer = _tipper('viewer', paidFor: comp);
    final paidTipper = _tipper('paid-tipper', paidFor: comp);
    final freeTipper = _tipper('free-tipper');

    var currentViewer = freeViewer;
    var shouldFlipOnRead = false;
    var flipped = false;
    final observedCohorts = <List<Tipper>>[];
    final settled = Completer<void>();

    when(() => tippersViewModel.selectedTipper).thenAnswer((_) {
      if (shouldFlipOnRead && !flipped) {
        flipped = true;
        scheduleMicrotask(() {
          currentViewer = paidViewer;
          when(() => tippersViewModel.tippers)
              .thenReturn(<Tipper>[paidViewer, paidTipper, freeTipper]);
          tippersListener();
        });
      }
      return currentViewer;
    });
    when(() => tippersViewModel.tippers)
        .thenReturn(<Tipper>[freeViewer, paidTipper, freeTipper]);

    final viewModel = StatsViewModel(
      comp,
      gamesViewModel,
      tippersViewModel,
      signedIn: () => Stream.value(true),
      database: database,
    );
    await _pump();

    viewModel.addListener(() {
      final tippers = [
        for (final entry in viewModel.standings.compLeaderboard) entry.tipper,
      ];
      observedCohorts.add(tippers);
      if (tippers.length == 1 &&
          identical(tippers.single, paidTipper) &&
          !settled.isCompleted) {
        settled.complete();
      }
    });

    shouldFlipOnRead = true;
    roundStatsEvents.add(
      _roundPointsEventForKeys(const ['paid-tipper', 'free-tipper']),
    );
    await settled.future.timeout(const Duration(seconds: 2));

    expect(observedCohorts, [
      [same(freeTipper)],
      [same(paidTipper)],
    ]);
    expect(viewModel.standings.compLeaderboard.map((entry) => entry.tipper), [
      same(paidTipper),
    ]);

    viewModel.dispose();
  });
}

Future<void> _pump() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(.zero);
  }
}

DatabaseEvent _roundPointsEvent() =>
    _roundPointsEventForKeys(const ['new-tipper']);

DatabaseEvent _roundPointsEventForKeys(List<String> tipperKeys) {
  final snapshot = MockDataSnapshot();
  final event = MockDatabaseEvent();
  final roundEntry = <String, Object?>{
    for (final key in tipperKeys)
      key: RoundStats(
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
  };
  when(() => snapshot.exists).thenReturn(true);
  when(() => snapshot.value).thenReturn(<String, Object?>{'1': roundEntry});
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

Tipper _tipper(String key, {DAUComp? paidFor}) {
  return Tipper(
    dbkey: key,
    authuid: 'auth-$key',
    email: '$key@example.com',
    logon: '$key@example.com',
    name: key,
    tipperRole: TipperRole.tipper,
    compsPaidFor: paidFor == null ? <DAUComp>[] : <DAUComp>[paidFor],
  );
}
