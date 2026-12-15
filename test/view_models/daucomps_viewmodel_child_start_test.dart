import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/view_models/comp_child_view_models.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _MockStatsViewModel extends Mock implements StatsViewModel {}

class _MockTipsViewModel extends Mock implements TipsViewModel {}

class _MockTippersViewModel extends Mock implements TippersViewModel {}

/// One child view model the fake built, with what it was built for and the
/// listeners still attached to it.
class _Built {
  _Built(this.kind, this.comp);

  final String kind;
  final DAUComp comp;
  final List<VoidCallback> listeners = [];
  bool disposed = false;
}

/// Builds mock child view models and records each one.
class _Children {
  final List<String> steps = [];
  final List<_Built> built = [];

  T _wire<T extends ChangeNotifier>(T listenable, String kind, DAUComp comp) {
    final record = _Built(kind, comp);
    built.add(record);
    steps.add(kind);
    when(() => listenable.addListener(any())).thenAnswer(
      (invocation) => record.listeners.add(
        invocation.positionalArguments.first as VoidCallback,
      ),
    );
    when(() => listenable.removeListener(any())).thenAnswer(
      (invocation) => record.listeners.remove(
        invocation.positionalArguments.first as VoidCallback,
      ),
    );
    when(listenable.dispose).thenAnswer((_) => record.disposed = true);
    return listenable;
  }

  GamesViewModel games(DAUComp comp) {
    final games = _MockGamesViewModel();
    when(() => games.selectedDAUComp).thenReturn(comp);
    when(() => games.loadedGames).thenReturn(null);
    return _wire(games, 'games', comp);
  }

  StatsViewModel stats(DAUComp comp) =>
      _wire(_MockStatsViewModel(), 'stats', comp);

  TipsViewModel tips(DAUComp comp) => _wire(_MockTipsViewModel(), 'tips', comp);
}

/// Hands [DAUCompsViewModel] the recorded mocks.
class _FakeChildViewModels implements CompChildViewModels {
  const _FakeChildViewModels(this.children, this.tippersViewModel);

  final _Children children;
  final TippersViewModel tippersViewModel;

  @override
  TippersViewModel tippers() => tippersViewModel;

  @override
  GamesViewModel games(DAUComp comp, DAUCompsViewModel comps) =>
      children.games(comp);

  @override
  StatsViewModel stats(
    DAUComp comp,
    GamesViewModel games,
    TippersViewModel tippers,
  ) => children.stats(comp);

  @override
  TipsViewModel tips(
    DAUComp comp,
    GamesViewModel games,
    TippersViewModel tippers,
  ) => children.tips(comp);
}

DAUComp _comp(String dbkey) => DAUComp(
  dbkey: dbkey,
  name: dbkey,
  aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
  nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
  daurounds: const <DAURound>[],
);

void main() {
  late _Children children;
  late List<Completer<void>> userLinks;
  late TippersViewModel tippers;

  DAUCompsViewModel newViewModel() => DAUCompsViewModel(
    null,
    skipInit: true,
    children: _FakeChildViewModels(children, tippers),
  )..completeInitialDAUCompLoadForTest();

  setUp(() {
    children = _Children();
    userLinks = [];
    final linkedTippers = tippers = _MockTippersViewModel();
    // Each start waits on its own link, so a test decides which finishes first.
    when(() => linkedTippers.isUserLinked).thenAnswer((_) {
      final link = Completer<void>();
      userLinks.add(link);
      children.steps.add('await link');
      return link.future;
    });
  });

  test('builds games before the user link wait, then stats and tips for the '
      'same comp', () async {
    final viewModel = newViewModel();
    final compA = _comp('comp-a');

    final shown = viewModel.changeDisplayedDAUComp(compA, true);
    await pumpEventQueue();
    expect(children.steps, ['games', 'await link']);

    userLinks.single.complete();
    await shown;

    expect(children.steps, ['games', 'await link', 'stats', 'tips']);
    expect(children.built.map((b) => b.comp), everyElement(same(compA)));
    expect(viewModel.gamesViewModel?.selectedDAUComp, same(compA));
    viewModel.dispose();
  });

  test('a comp change during the tippers wait ends with games, stats and tips '
      'all on the new comp', () async {
    final viewModel = newViewModel();
    final compA = _comp('comp-a');
    final compB = _comp('comp-b');

    final first = viewModel.changeDisplayedDAUComp(compA, true);
    await pumpEventQueue();
    final second = viewModel.changeDisplayedDAUComp(compB, true);
    await pumpEventQueue();
    expect(userLinks, hasLength(2));

    // The newer start finishes its wait first.
    userLinks[1].complete();
    await second;
    userLinks[0].complete();
    await first;

    final attached = children.built.where((b) => b.listeners.isNotEmpty);
    expect(
      attached.map((b) => b.kind),
      unorderedEquals(['games', 'stats', 'tips']),
    );
    expect(attached.map((b) => b.comp), everyElement(same(compB)));
    expect(viewModel.selectedDAUComp, same(compB));
    viewModel.dispose();
  });

  test('after two starts overlap, no view model for the old comp is left '
      'running', () async {
    final viewModel = newViewModel();
    var notifications = 0;
    viewModel.addListener(() => notifications++);
    final compA = _comp('comp-a');
    final compB = _comp('comp-b');

    final first = viewModel.changeDisplayedDAUComp(compA, true);
    await pumpEventQueue();
    final second = viewModel.changeDisplayedDAUComp(compB, true);
    await pumpEventQueue();

    userLinks[0].complete();
    await first;
    userLinks[1].complete();
    await second;

    final oldComp = children.built.where((b) => identical(b.comp, compA));
    expect(oldComp, isNotEmpty);
    for (final built in oldComp) {
      expect(built.disposed, isTrue, reason: '${built.kind} still running');
      expect(built.listeners, isEmpty, reason: '${built.kind} still heard');
    }
    final newComp = children.built.where((b) => identical(b.comp, compB));
    expect(newComp.map((b) => b.disposed), everyElement(isFalse));

    notifications = 0;
    for (final built in oldComp) {
      for (final listener in built.listeners) {
        listener();
      }
    }
    expect(notifications, 0);
    viewModel.dispose();
  });

  test('disposing the comps view model during the tippers wait leaves '
      'nothing running', () async {
    final viewModel = newViewModel();
    final shown = viewModel.changeDisplayedDAUComp(_comp('comp-a'), true);
    await pumpEventQueue();

    viewModel.dispose();
    userLinks.single.complete();
    await shown;

    expect(children.steps, ['games', 'await link']);
    expect(children.built.single.disposed, isTrue);
    expect(children.built.single.listeners, isEmpty);
  });
}
