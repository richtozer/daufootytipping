import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/services/selection_init_coordinator.dart';
import 'package:daufootytipping/services/startup_profiling.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';

/// Callbacks that build the child view models for a user session.
class DauCompUserVmBuilders {
  const DauCompUserVmBuilders({
    required this.createGamesViewModel,
    required this.tippers,
    required this.createStatsViewModel,
    required this.createTipsViewModel,
  });

  final GamesViewModel Function(DAUComp comp) createGamesViewModel;
  final TippersViewModel Function() tippers;
  final StatsViewModel Function(
    DAUComp comp,
    GamesViewModel gamesVm,
    TippersViewModel tippersVm,
  )
  createStatsViewModel;
  final TipsViewModel Function(
    DAUComp comp,
    GamesViewModel gamesVm,
    TippersViewModel tippersVm,
  )
  createTipsViewModel;
}

/// Runs user-mode child view model initialization wrapped in [StartupProfiling]
/// trace events.
class DauCompUserVmInitializer {
  const DauCompUserVmInitializer(this._selectionInit);

  final SelectionInitCoordinator _selectionInit;

  /// Awaits [initialLoadComplete], initializes child view models for the
  /// comp [selectedComp] returns via [SelectionInitCoordinator], invokes
  /// [onInitialized] before finishing the outer trace, and records startup
  /// trace events.
  ///
  /// [selectedComp] is read afresh after each wait, since a comps snapshot can
  /// replace the comp object meanwhile.
  Future<SelectionInitResult> initialize({
    required DAUComp? Function() selectedComp,
    required Future<void> initialLoadComplete,
    required DauCompUserVmBuilders builders,
    required void Function(SelectionInitResult result) onInitialized,
  }) {
    DAUComp requireComp() =>
        selectedComp() ??
        (throw StateError('No comp is selected to build view models for'));
    Map<String, Object?> compArgs() => {
      'compDbKey': selectedComp()?.dbkey ?? 'unknown',
    };
    return StartupProfiling.trackAsync(
      'startup.initialize_user_view_models',
      () async {
        await initialLoadComplete;
        final res = await StartupProfiling.trackAsync(
          'startup.selection_init_initialize_user',
          () => _selectionInit.initializeUser(
            selectedComp: requireComp(),
            createGamesViewModel: () => StartupProfiling.trackSync(
              'startup.create_games_view_model',
              () => builders.createGamesViewModel(requireComp()),
            ),
            awaitTippersReady: () async {
              // Do not block startup on loading the full tippers list.
              await StartupProfiling.trackAsync(
                'startup.await_user_linked',
                () => builders.tippers().isUserLinked,
              );
            },
            createStatsViewModel: (comp, gamesVm) => StartupProfiling.trackSync(
              'startup.create_stats_view_model',
              () => builders.createStatsViewModel(
                comp,
                gamesVm,
                builders.tippers(),
              ),
            ),
            createTipsViewModel: (gamesVm) => StartupProfiling.trackSync(
              'startup.create_tips_view_model',
              () => builders.createTipsViewModel(
                requireComp(),
                gamesVm,
                builders.tippers(),
              ),
            ),
          ),
          arguments: compArgs(),
        );
        onInitialized(res);
        StartupProfiling.instant(
          'startup.user_view_models_ready',
          arguments: compArgs(),
        );
        return res;
      },
      arguments: compArgs(),
    );
  }
}
