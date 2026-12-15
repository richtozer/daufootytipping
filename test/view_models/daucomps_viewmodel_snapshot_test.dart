import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../support/fake_comp_child_view_models.dart';

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _MockStatsViewModel extends Mock implements StatsViewModel {}

class _MockTipsViewModel extends Mock implements TipsViewModel {}

class _MockDatabaseEvent extends Mock implements DatabaseEvent {}

class _MockDataSnapshot extends Mock implements DataSnapshot {}

class _FakeDauCompsRepository implements DauCompsRepository {
  /// With [sync], a snapshot is handled inside [StreamController.add].
  _FakeDauCompsRepository({bool sync = false})
    : events = StreamController(sync: sync);

  final StreamController<DatabaseEvent> events;

  @override
  Stream<DatabaseEvent> streamDauComps(String daucompsPath) => events.stream;

  @override
  Future<void> update(Map<String, dynamic> updates) async {}

  @override
  Future<String> newCompKey(String daucompsPath) async => 'new-comp';
}

void main() {
  late _MockGamesViewModel games;
  late _MockStatsViewModel stats;
  late _MockTipsViewModel tips;

  Map<String, Object?> compJson(String name) => {
    p.compNameKey: name,
    p.aflFixtureJsonURLKey: 'https://example.com/afl',
    p.nrlFixtureJsonURLKey: 'https://example.com/nrl',
    p.combinedRoundsPath: [
      {
        p.roundStartDateKey: '2026-03-01T00:00:00Z',
        p.roundEndDateKey: '2026-03-02T00:00:00Z',
      },
    ],
  };

  DatabaseEvent event(Map<Object?, Object?>? comps) {
    final snapshot = _MockDataSnapshot();
    when(() => snapshot.exists).thenReturn(comps != null);
    when(() => snapshot.value).thenReturn(comps);
    final databaseEvent = _MockDatabaseEvent();
    when(() => databaseEvent.snapshot).thenReturn(snapshot);
    return databaseEvent;
  }

  setUp(() async {
    await di.reset();
    games = _MockGamesViewModel();
    stats = _MockStatsViewModel();
    tips = _MockTipsViewModel();
    for (final listenable in [games, stats, tips]) {
      when(() => listenable.addListener(any())).thenReturn(null);
      when(() => listenable.removeListener(any())).thenReturn(null);
      when(listenable.dispose).thenReturn(null);
    }
    when(() => games.loadedGames).thenReturn(const []);
    when(() => games.selectedDAUComp).thenReturn(
      DAUComp(
        dbkey: 'comp-a',
        name: 'Comp A',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
        daurounds: const [],
      ),
    );
  });

  tearDown(() async => di.reset());

  setUpAll(() {
    registerFallbackValue(
      DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: DateTime.utc(2026),
        lastGameKickOffUTC: DateTime.utc(2026),
      ),
    );
  });

  test('each comps snapshot keeps the selected comp current and relinks it only when it changes', () async {
    final repo = _FakeDauCompsRepository();
    final children = FakeCompChildViewModels(games);
    final viewModel = DAUCompsViewModel(
      'comp-a',
      repo: repo,
      children: children,
    );

    repo.events.add(
      event({'comp-a': compJson('Comp A'), 'comp-b': compJson('Comp B')}),
    );
    await viewModel.otherViewModelsLoadComplete;
    expect(viewModel.selectedDAUComp?.name, 'Comp A');
    expect(viewModel.daucomps, hasLength(2));

    // A renamed comp is a new object, so the selection follows it.
    final gamesAtEachNotify = <GamesViewModel?>[];
    void recordGames() => gamesAtEachNotify.add(viewModel.gamesViewModel);
    viewModel.addListener(recordGames);
    repo.events.add(
      event({
        'comp-a': compJson('Comp A renamed'),
        'comp-b': compJson('Comp B'),
      }),
    );
    await pumpEventQueue();
    expect(viewModel.selectedDAUComp?.name, 'Comp A renamed');
    expect(viewModel.activeDAUComp, same(viewModel.selectedDAUComp));
    expect(viewModel.gamesLinked, isTrue);
    // The child view models are rebuilt for the new comp object, and linked
    // each time they attach.
    expect(children.gamesBuiltFor.map((comp) => comp.name), [
      'Comp A',
      'Comp A renamed',
    ]);
    expect(children.gamesBuiltFor.last, same(viewModel.selectedDAUComp));
    // The rebuilt view models are announced once they are attached.
    expect(gamesAtEachNotify.last, same(games));
    viewModel.removeListener(recordGames);
    verify(() => games.loadedGames).called(2);

    repo.events.add(
      event({
        'comp-a': compJson('Comp A renamed'),
        // Only the other comp changes, so the selected one is not relinked.
        'comp-b': compJson('Comp B renamed'),
      }),
    );
    await pumpEventQueue();
    verifyNever(() => games.loadedGames);

    repo.events.add(event({'comp-b': compJson('Comp B')}));
    await pumpEventQueue();
    // A deleted comp's child view models stop with it.
    expect(viewModel.gamesViewModel, isNull);
    expect(viewModel.selectedDAUComp, isNull);
    expect(viewModel.activeDAUComp, isNull);
    expect(viewModel.daucomps.map((comp) => comp.dbkey), ['comp-b']);

    // No comps at all leaves none, rather than the last ones seen.
    repo.events.add(event(null));
    await pumpEventQueue();
    expect(viewModel.daucomps, isEmpty);

    viewModel.dispose();
    await repo.events.close();
  });

  test(
    'changing the active comp waits until the starting comp is shown',
    () async {
      final repo = _FakeDauCompsRepository();
      final viewModel = DAUCompsViewModel(
        'comp-a',
        repo: repo,
        children: FakeCompChildViewModels(games),
      );

      // Asked before the comps have even loaded.
      final changed = viewModel.changeActiveComp('comp-b');
      repo.events.add(
        event({'comp-a': compJson('Comp A'), 'comp-b': compJson('Comp B')}),
      );
      await changed;
      await pumpEventQueue();

      // The starting comp is shown first, so the change is the one that stays.
      expect(viewModel.selectedDAUComp?.dbkey, 'comp-b');
      expect(viewModel.activeDAUComp?.dbkey, 'comp-b');

      viewModel.dispose();
      await repo.events.close();
    },
  );

  group('a missing active comp is shown once a snapshot holds it', () {
    late _FakeDauCompsRepository repo;
    late DAUCompsViewModel viewModel;

    setUp(() {
      repo = _FakeDauCompsRepository();
      viewModel = DAUCompsViewModel(
        'comp-a',
        repo: repo,
        children: FakeCompChildViewModels(games),
      );
    });

    tearDown(() async {
      viewModel.dispose();
      await repo.events.close();
    });

    test('when the first snapshot lacks the starting comp', () async {
      repo.events.add(event({'comp-b': compJson('Comp B')}));
      await pumpEventQueue();
      expect(viewModel.selectedDAUComp, isNull);

      repo.events.add(
        event({'comp-a': compJson('Comp A'), 'comp-b': compJson('Comp B')}),
      );
      await viewModel.otherViewModelsLoadComplete;
      expect(viewModel.selectedDAUComp?.dbkey, 'comp-a');
      expect(viewModel.activeDAUComp, same(viewModel.selectedDAUComp));
      expect(viewModel.gamesViewModel, same(games));
    });

    test('when the comps are wiped and restored while it runs', () async {
      repo.events.add(event({'comp-a': compJson('Comp A')}));
      await viewModel.otherViewModelsLoadComplete;

      repo.events.add(event(null));
      await pumpEventQueue();
      expect(viewModel.selectedDAUComp, isNull);
      expect(viewModel.gamesViewModel, isNull);

      repo.events.add(event({'comp-a': compJson('Comp A')}));
      await pumpEventQueue();
      expect(viewModel.selectedDAUComp?.dbkey, 'comp-a');
      expect(viewModel.activeDAUComp, same(viewModel.selectedDAUComp));
      expect(viewModel.gamesViewModel, same(games));
    });

    test('when a comp made active is not yet in the comps', () async {
      repo.events.add(event({'comp-b': compJson('Comp B')}));
      await pumpEventQueue();

      await viewModel.changeActiveComp('comp-c');
      expect(viewModel.selectedDAUComp, isNull);

      repo.events.add(
        event({'comp-b': compJson('Comp B'), 'comp-c': compJson('Comp C')}),
      );
      await pumpEventQueue();
      expect(viewModel.selectedDAUComp?.dbkey, 'comp-c');
      expect(viewModel.activeDAUComp, same(viewModel.selectedDAUComp));
    });

    test('when a comp made active is not yet in the comps while another is '
        'shown', () async {
      repo.events.add(event({'comp-a': compJson('Comp A')}));
      await viewModel.otherViewModelsLoadComplete;

      await viewModel.changeActiveComp('comp-c');
      expect(viewModel.selectedDAUComp?.dbkey, 'comp-a');

      repo.events.add(
        event({'comp-a': compJson('Comp A'), 'comp-c': compJson('Comp C')}),
      );
      await pumpEventQueue();
      expect(viewModel.selectedDAUComp?.dbkey, 'comp-c');
      expect(viewModel.activeDAUComp, same(viewModel.selectedDAUComp));
    });

    test('when the active comp is deleted and restored while a past comp is '
        'viewed', () async {
      repo.events.add(
        event({'comp-a': compJson('Comp A'), 'comp-b': compJson('Comp B')}),
      );
      await viewModel.otherViewModelsLoadComplete;
      final pastComp = viewModel.daucomps.firstWhere(
        (c) => c.dbkey == 'comp-b',
      );
      await viewModel.changeDisplayedDAUComp(pastComp, false);

      repo.events.add(event({'comp-b': compJson('Comp B')}));
      await pumpEventQueue();
      expect(viewModel.activeDAUComp, isNull);

      repo.events.add(
        event({'comp-a': compJson('Comp A'), 'comp-b': compJson('Comp B')}),
      );
      await pumpEventQueue();
      expect(viewModel.activeDAUComp?.dbkey, 'comp-a');
    });
  });

  test('disposing before startup has shown the first comp builds nothing', () async {
    final repo = _FakeDauCompsRepository(sync: true);
    final children = FakeCompChildViewModels(games);
    final viewModel = DAUCompsViewModel(
      'comp-a',
      repo: repo,
      children: children,
    );

    // The snapshot is handled at once, so dispose lands before startup resumes.
    repo.events.add(event({'comp-a': compJson('Comp A')}));
    viewModel.dispose();
    await pumpEventQueue();

    expect(children.gamesBuiltFor, isEmpty);
    await repo.events.close();
  });

  test('a tipper\'s view models attach to the comps view model without registering stats in di', () async {
    final viewModel = DAUCompsViewModel(
      null,
      skipInit: true,
      children: FakeCompChildViewModels(games, stats: stats, tips: tips),
    )..completeInitialDAUCompLoadForTest();

    await viewModel.changeDisplayedDAUComp(
      DAUComp(
        dbkey: 'comp-a',
        name: 'Comp A',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
        daurounds: const [],
      ),
      true,
    );

    expect(di.isRegistered<StatsViewModel>(), isFalse);
    expect(viewModel.gamesViewModel, same(games));
    expect(viewModel.statsViewModel, same(stats));
    expect(viewModel.selectedTipperTipsViewModel, same(tips));
    for (final listenable in [games, stats, tips]) {
      verify(() => listenable.addListener(any())).called(1);
    }
  });

  test('a snapshot that adds a round to the shown comp relinks it and '
      'recomputes the standings', () async {
    final repo = _FakeDauCompsRepository();
    when(stats.roundsChanged).thenReturn(null);
    final viewModel = DAUCompsViewModel(
      'comp-a',
      repo: repo,
      children: FakeCompChildViewModels(games, stats: stats),
    );
    addTearDown(() async {
      viewModel.dispose();
      await repo.events.close();
    });

    repo.events.add(event({'comp-a': compJson('Comp A')}));
    await viewModel.otherViewModelsLoadComplete;
    final shownComp = viewModel.selectedDAUComp;
    verifyNever(stats.roundsChanged);

    final twoRounds = compJson('Comp A')
      ..[p.combinedRoundsPath] = [
        {
          p.roundStartDateKey: '2026-03-01T00:00:00Z',
          p.roundEndDateKey: '2026-03-02T00:00:00Z',
        },
        {
          p.roundStartDateKey: '2026-03-08T00:00:00Z',
          p.roundEndDateKey: '2026-03-09T00:00:00Z',
        },
      ];
    repo.events.add(event({'comp-a': twoRounds}));
    await pumpEventQueue();

    expect(viewModel.selectedDAUComp, same(shownComp));
    expect(shownComp?.daurounds, hasLength(2));
    verify(stats.roundsChanged).called(1);
  });
}
