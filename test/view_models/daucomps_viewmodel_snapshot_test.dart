import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/selection_init_coordinator.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _MockStatsViewModel extends Mock implements StatsViewModel {}

class _MockTipsViewModel extends Mock implements TipsViewModel {}

class _MockDatabaseEvent extends Mock implements DatabaseEvent {}

class _MockDataSnapshot extends Mock implements DataSnapshot {}

class _FakeDauCompsRepository implements DauCompsRepository {
  final StreamController<DatabaseEvent> events = StreamController();

  @override
  Stream<DatabaseEvent> streamDauComps(String daucompsPath) => events.stream;

  @override
  Future<void> update(Map<String, dynamic> updates) async {}

  @override
  Future<String> newCompKey(String daucompsPath) async => 'new-comp';
}

/// Hands back ready-made child view models instead of building real ones.
class _FakeSelectionInitCoordinator extends SelectionInitCoordinator {
  const _FakeSelectionInitCoordinator(this.result);

  final SelectionInitResult result;

  @override
  Future<SelectionInitResult> initializeUser({
    required DAUComp selectedComp,
    required GamesViewModel Function() createGamesViewModel,
    required Future<void> Function() awaitTippersReady,
    required StatsViewModel Function(DAUComp, GamesViewModel)
    createStatsViewModel,
    required TipsViewModel Function(GamesViewModel) createTipsViewModel,
  }) async => result;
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
    final viewModel = DAUCompsViewModel(
      'comp-a',
      repo: repo,
      selectionInit: _FakeSelectionInitCoordinator(
        SelectionInitResult(
          gamesViewModel: games,
          statsViewModel: null,
          tipsViewModel: null,
        ),
      ),
    );

    repo.events.add(
      event({'comp-a': compJson('Comp A'), 'comp-b': compJson('Comp B')}),
    );
    await viewModel.otherViewModelsLoadComplete;
    expect(viewModel.selectedDAUComp?.name, 'Comp A');
    expect(viewModel.daucomps, hasLength(2));

    // A renamed comp is a new object, so the selection follows it.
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
    // Linked once when the games attached, and again for the new comp object.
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
        selectionInit: _FakeSelectionInitCoordinator(
          SelectionInitResult(
            gamesViewModel: games,
            statsViewModel: null,
            tipsViewModel: null,
          ),
        ),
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

  test('a tipper\'s view models attach to the comps view model without registering stats in di', () async {
    final viewModel = DAUCompsViewModel(
      null,
      skipInit: true,
      selectionInit: _FakeSelectionInitCoordinator(
        SelectionInitResult(
          gamesViewModel: games,
          statsViewModel: stats,
          tipsViewModel: tips,
        ),
      ),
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
      selectionInit: _FakeSelectionInitCoordinator(
        SelectionInitResult(
          gamesViewModel: games,
          statsViewModel: stats,
          tipsViewModel: null,
        ),
      ),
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
