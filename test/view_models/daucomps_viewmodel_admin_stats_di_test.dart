import 'package:daufootytipping/view_models/daucomps_collaborators.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/services/selection_init_coordinator.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class MockGamesViewModel extends Mock implements GamesViewModel {}

class MockStatsViewModel extends Mock implements StatsViewModel {}

class FakeSelectionInitCoordinator extends SelectionInitCoordinator {
  const FakeSelectionInitCoordinator({
    required this.gamesViewModel,
    this.statsViewModel,
  });

  final GamesViewModel gamesViewModel;
  final StatsViewModel? statsViewModel;

  @override
  Future<SelectionInitResult> initializeUser({
    required DAUComp selectedComp,
    required GamesViewModel Function() createGamesViewModel,
    required Future<void> Function() awaitTippersReady,
    required StatsViewModel Function(DAUComp, GamesViewModel)
    createStatsViewModel,
    required TipsViewModel Function(GamesViewModel) createTipsViewModel,
  }) async {
    return SelectionInitResult(
      gamesViewModel: gamesViewModel,
      statsViewModel: statsViewModel,
      tipsViewModel: null,
    );
  }

  @override
  Future<SelectionInitResult> initializeAdmin({
    required GamesViewModel Function() createGamesViewModel,
  }) async {
    return SelectionInitResult(
      gamesViewModel: gamesViewModel,
      statsViewModel: null,
      tipsViewModel: null,
    );
  }
}

void main() {
  late MockGamesViewModel userGamesViewModel;
  late MockGamesViewModel adminGamesViewModel;
  late MockStatsViewModel userStatsViewModel;

  setUp(() async {
    await di.reset();

    userGamesViewModel = MockGamesViewModel();
    adminGamesViewModel = MockGamesViewModel();
    userStatsViewModel = MockStatsViewModel();

    for (final games in [userGamesViewModel, adminGamesViewModel]) {
      when(() => games.addListener(any())).thenAnswer((_) {});
      when(() => games.removeListener(any())).thenAnswer((_) {});
      when(() => games.dispose()).thenAnswer((_) {});
    }
    when(() => userStatsViewModel.addListener(any())).thenAnswer((_) {});
    when(() => userStatsViewModel.removeListener(any())).thenAnswer((_) {});
    when(() => userStatsViewModel.dispose()).thenAnswer((_) {});
  });

  tearDown(() async {
    await di.reset();
  });

  test('admin mode holds its own games view model without building or registering StatsViewModel', () async {
    final userVm = DAUCompsViewModel(
      null,
      false,
      skipInit: true,
      collaborators: DauCompsCollaborators(
        selectionInit: FakeSelectionInitCoordinator(
          gamesViewModel: userGamesViewModel,
          statsViewModel: userStatsViewModel,
        ),
      ),
    )..completeInitialDAUCompLoadForTest();
    di.registerSingleton<DAUCompsViewModel>(userVm);

    final comp = DAUComp(
      dbkey: 'comp-2024',
      name: 'DAU Footy Tipping 2024',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );
    await userVm.changeDisplayedDAUComp(comp, true);

    final adminVm = DAUCompsViewModel(
      null,
      true,
      skipInit: true,
      collaborators: DauCompsCollaborators(
        selectionInit: FakeSelectionInitCoordinator(
          gamesViewModel: adminGamesViewModel,
        ),
      ),
    );

    await adminVm.changeDisplayedDAUComp(comp, false);

    expect(di.isRegistered<StatsViewModel>(), isFalse);
    expect(
      identical(di<DAUCompsViewModel>().statsViewModel, userStatsViewModel),
      isTrue,
    );
    expect(adminVm.statsViewModel, isNull);
    expect(identical(adminVm.gamesViewModel, adminGamesViewModel), isTrue);
  });
}
