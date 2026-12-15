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

void main() {
  late MockDatabaseReference root;
  late MockDatabaseReference statsRoot;
  late MockDatabaseReference compRoot;
  late MockDatabaseReference gameStatsRoot;
  late MockDatabaseReference freeStatsRoot;
  late MockDatabaseReference paidStatsRoot;
  late MockDatabaseReference roundStatsRoot;
  late MockDatabaseReference liveScoresRoot;
  late MockTippersViewModel tippersViewModel;
  late StreamController<DatabaseEvent> freeStatsEvents;
  late StreamController<DatabaseEvent> paidStatsEvents;
  late StreamController<DatabaseEvent> roundStatsEvents;
  late VoidCallback tippersListener;
  late DAUComp comp;
  late Game game;
  late Tipper viewer;
  late List<Tipper> currentTippers;

  setUp(() {
    root = MockDatabaseReference();
    statsRoot = MockDatabaseReference();
    compRoot = MockDatabaseReference();
    gameStatsRoot = MockDatabaseReference();
    freeStatsRoot = MockDatabaseReference();
    paidStatsRoot = MockDatabaseReference();
    roundStatsRoot = MockDatabaseReference();
    liveScoresRoot = MockDatabaseReference();
    tippersViewModel = MockTippersViewModel();
    freeStatsEvents = StreamController.broadcast();
    paidStatsEvents = StreamController.broadcast();
    roundStatsEvents = StreamController.broadcast();

    const compKey = 'comp-1';
    comp = DAUComp(
      dbkey: compKey,
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: [
        DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2030, 1, 1),
          lastGameKickOffUTC: DateTime.utc(2030, 1, 2),
        ),
      ],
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
    viewer = _tipper(paidFor: null);
    currentTippers = [viewer];

    when(() => root.child(p.statsPathRoot)).thenReturn(statsRoot);
    when(() => statsRoot.child(compKey)).thenReturn(compRoot);
    when(() => compRoot.child(p.roundStatsBackendRoot))
        .thenReturn(roundStatsRoot);
    when(() => compRoot.child(p.liveScoresBackendRoot))
        .thenReturn(liveScoresRoot);
    when(() => compRoot.child(p.gameStatsBackendRoot))
        .thenReturn(gameStatsRoot);
    when(() => gameStatsRoot.child('free')).thenReturn(freeStatsRoot);
    when(() => gameStatsRoot.child('paid')).thenReturn(paidStatsRoot);
    when(() => roundStatsRoot.onValue)
        .thenAnswer((_) => roundStatsEvents.stream);
    when(() => liveScoresRoot.onValue)
        .thenAnswer((_) => const Stream<DatabaseEvent>.empty());
    when(() => freeStatsRoot.onValue).thenAnswer((_) => freeStatsEvents.stream);
    when(() => paidStatsRoot.onValue).thenAnswer((_) => paidStatsEvents.stream);

    when(() => tippersViewModel.initialLoadComplete).thenAnswer((_) async {});
    when(() => tippersViewModel.selectedTipper).thenAnswer((_) => viewer);
    when(() => tippersViewModel.tippers).thenAnswer((_) => currentTippers);
    when(() => tippersViewModel.addListener(any())).thenAnswer((invocation) {
      tippersListener = invocation.positionalArguments.single as VoidCallback;
    });
    when(() => tippersViewModel.removeListener(any())).thenReturn(null);
  });

  tearDown(() async {
    await freeStatsEvents.close();
    await paidStatsEvents.close();
    await roundStatsEvents.close();
  });

  test(
    'switches the game stats listener when the viewer cohort changes',
    () async {
      final auth = StreamController<bool>.broadcast();
      var signedIn = false;
      final viewModel = StatsViewModel(
        comp,
        null,
        tippersViewModel,
        database: root,
        signedIn: () async* {
          yield signedIn;
          yield* auth.stream;
        },
      );
      await _settleAsyncWork();

      expect(freeStatsEvents.hasListener, isFalse);
      signedIn = true;
      auth.add(true);
      await _settleAsyncWork();

      expect(freeStatsEvents.hasListener, isTrue);
      expect(paidStatsEvents.hasListener, isFalse);
      freeStatsEvents.add(
        _event(
          exists: true,
          value: <String, Object?>{
            'nrl-01-001': <String, Object?>{
              'pctTipA': 0.0,
              'pctTipB': 1.0,
              'pctTipC': 0.0,
              'pctTipD': 0.0,
              'pctTipE': 0.0,
              'avgScore': 1.0,
              'avgScoreTipCount': 1,
            },
          },
        ),
      );
      await _settleAsyncWork();
      expect(viewModel.gameStatsEntryFor(game)?.averagePoints, 1.0);

      viewer = _tipper(paidFor: comp);
      currentTippers = [viewer];
      tippersListener();
      await _settleAsyncWork();

      expect(freeStatsEvents.hasListener, isFalse);
      expect(paidStatsEvents.hasListener, isTrue);
      expect(viewModel.gameStatsEntryFor(game), isNull);

      signedIn = false;
      auth.add(false);
      await _settleAsyncWork();
      expect(paidStatsEvents.hasListener, isFalse);
      signedIn = true;
      auth.add(true);
      await _settleAsyncWork();
      expect(paidStatsEvents.hasListener, isTrue);

      viewModel.dispose();
      await auth.close();
    },
  );

  test('publishes paid standings and cleared free game stats together on first notification', () async {
    final cancelCompleter = Completer<void>();
    final delayedFreeEvents = StreamController<DatabaseEvent>.broadcast(
      onCancel: () => cancelCompleter.future,
    );
    when(() => freeStatsRoot.onValue)
        .thenAnswer((_) => delayedFreeEvents.stream);

    final paidTipper = _tipper(dbkey: 'paid-1', name: 'Paid', paidFor: comp);
    final freeTipper = _tipper(dbkey: 'free-1', name: 'Free', paidFor: null);
    currentTippers = [viewer, paidTipper, freeTipper];

    final viewModel = StatsViewModel(
      comp,
      null,
      tippersViewModel,
      database: root,
      signedIn: () => Stream.value(true),
    );
    await _settleAsyncWork();

    roundStatsEvents.add(
      _event(
        exists: true,
        value: <String, Object?>{
          '1': <String, Object?>{
            'paid-1': _roundStatsJson(aflPoints: 4),
            'free-1': _roundStatsJson(aflPoints: 2),
          },
        },
      ),
    );
    delayedFreeEvents.add(
      _event(
        exists: true,
        value: <String, Object?>{
          'nrl-01-001': <String, Object?>{
            'pctTipA': 0.0,
            'pctTipB': 1.0,
            'pctTipC': 0.0,
            'pctTipD': 0.0,
            'pctTipE': 0.0,
            'avgScore': 1.5,
            'avgScoreTipCount': 10,
          },
        },
      ),
    );
    await _settleAsyncWork();

    expect(viewModel.standings.compLeaderboard.single.tipper, same(freeTipper));
    expect(viewModel.gameStatsEntryFor(game)?.averagePoints, 1.5);

    final observed = <({List<Tipper> leaderboardTippers, bool hasGameStats})>[];
    viewModel.addListener(() {
      observed.add((
        leaderboardTippers: [
          for (final entry in viewModel.standings.compLeaderboard) entry.tipper,
        ],
        hasGameStats: viewModel.gameStatsEntryFor(game) != null,
      ));
    });

    viewer = _tipper(paidFor: comp);
    currentTippers = [viewer, paidTipper, freeTipper];
    tippersListener();

    expect(observed, hasLength(1));
    expect(observed.single.leaderboardTippers, [same(paidTipper)]);
    expect(observed.single.hasGameStats, isFalse);

    cancelCompleter.complete();
    await _settleAsyncWork();

    expect(delayedFreeEvents.hasListener, isFalse);
    expect(paidStatsEvents.hasListener, isTrue);
    expect(observed, hasLength(1));

    viewModel.dispose();
    await delayedFreeEvents.close();
  });

  test(
    'does not replace complete stats with a partial listener entry',
    () async {
      final viewModel = StatsViewModel(
        comp,
        null,
        tippersViewModel,
        database: root,
        signedIn: () => Stream.value(true),
      );
      await _settleAsyncWork();
      freeStatsEvents.add(
        _event(
          exists: true,
          value: <String, Object?>{
            'nrl-01-001': <String, Object?>{
              'pctTipA': 0.0,
              'pctTipB': 0.625,
              'pctTipC': 0.0,
              'pctTipD': 0.375,
              'pctTipE': 0.0,
              'avgScore': 1.5,
              'avgScoreTipCount': 57,
            },
          },
        ),
      );
      await _settleAsyncWork();

      final completeEntry = viewModel.gameStatsEntryFor(game);
      expect(completeEntry, isNotNull);

      freeStatsEvents.add(
        _event(
          exists: true,
          value: <String, Object?>{
            'nrl-01-001': <String, Object?>{'avgScore': 0.0},
          },
        ),
      );
      await _settleAsyncWork();

      expect(viewModel.gameStatsEntryFor(game), same(completeEntry));

      viewModel.dispose();
    },
  );
}

DatabaseEvent _event({required bool exists, required Object value}) {
  final snapshot = MockDataSnapshot();
  final event = MockDatabaseEvent();
  when(() => snapshot.exists).thenReturn(exists);
  when(() => snapshot.value).thenReturn(value);
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

Map<String, Object?> _roundStatsJson({required int aflPoints}) => RoundStats(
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

Tipper _tipper({
  String dbkey = 'tipper-1',
  String name = 'Tipper One',
  required DAUComp? paidFor,
}) {
  return Tipper(
    dbkey: dbkey,
    authuid: 'auth-$dbkey',
    email: '$dbkey@example.com',
    logon: '$dbkey@example.com',
    name: name,
    tipperRole: TipperRole.tipper,
    compsPaidFor: paidFor == null ? <DAUComp>[] : <DAUComp>[paidFor],
  );
}

Future<void> _settleAsyncWork() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(.zero);
  }
}
