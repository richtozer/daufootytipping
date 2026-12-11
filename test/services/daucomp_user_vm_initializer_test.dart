import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/services/daucomp_user_vm_initializer.dart';
import 'package:daufootytipping/services/selection_init_coordinator.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _MockStatsViewModel extends Mock implements StatsViewModel {}

class _MockTipsViewModel extends Mock implements TipsViewModel {}

class _MockTippersViewModel extends Mock implements TippersViewModel {}

void main() {
  group('DauCompUserVmInitializer', () {
    test(
      'awaits initial load, initializes view models, and invokes onInitialized',
      () async {
        final gamesVm = _MockGamesViewModel();
        final statsVm = _MockStatsViewModel();
        final tipsVm = _MockTipsViewModel();
        final tippersVm = _MockTippersViewModel();
        final initialLoad = Completer<void>();
        final userLinked = Completer<void>();
        when(() => tippersVm.isUserLinked).thenAnswer((_) => userLinked.future);

        final comp = DAUComp(
          dbkey: 'comp-2026',
          name: 'Comp 2026',
          aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
          nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
          daurounds: const <DAURound>[],
        );

        SelectionInitResult? attached;
        const initializer = DauCompUserVmInitializer(
          SelectionInitCoordinator(),
        );
        final future = initializer.initialize(
          selectedComp: () => comp,
          initialLoadComplete: initialLoad.future,
          builders: DauCompUserVmBuilders(
            createGamesViewModel: (_) => gamesVm,
            tippers: () => tippersVm,
            createStatsViewModel: (_, _) => statsVm,
            createTipsViewModel: (_, _, _) => tipsVm,
          ),
          onInitialized: (result) => attached = result,
        );

        initialLoad.complete();
        userLinked.complete();
        final result = await future;

        expect(result.gamesViewModel, same(gamesVm));
        expect(result.statsViewModel, same(statsVm));
        expect(result.tipsViewModel, same(tipsVm));
        expect(attached, same(result));
      },
    );

    test(
      'builds the view models for the comp current after each wait',
      () async {
        final tippersVm = _MockTippersViewModel();
        final initialLoad = Completer<void>();
        final userLinked = Completer<void>();
        when(() => tippersVm.isUserLinked).thenAnswer((_) => userLinked.future);
        DAUComp compNamed(String name) => DAUComp(
          dbkey: 'comp-2026',
          name: name,
          aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
          nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
          daurounds: const <DAURound>[],
        );
        var comp = compNamed('Before load');
        final gamesComps = <DAUComp>[];
        final tipsComps = <DAUComp>[];

        const initializer = DauCompUserVmInitializer(
          SelectionInitCoordinator(),
        );
        final future = initializer.initialize(
          selectedComp: () => comp,
          initialLoadComplete: initialLoad.future,
          builders: DauCompUserVmBuilders(
            createGamesViewModel: (selected) {
              gamesComps.add(selected);
              return _MockGamesViewModel();
            },
            tippers: () => tippersVm,
            createStatsViewModel: (_, _) => _MockStatsViewModel(),
            createTipsViewModel: (selected, _, _) {
              tipsComps.add(selected);
              return _MockTipsViewModel();
            },
          ),
          onInitialized: (_) {},
        );

        comp = compNamed('After load');
        initialLoad.complete();
        await Future<void>.delayed(Duration.zero);
        comp = compNamed('After link');
        userLinked.complete();
        await future;

        expect(gamesComps.map((c) => c.name), ['After load']);
        expect(tipsComps.map((c) => c.name), ['After link']);
      },
    );
  });
}
