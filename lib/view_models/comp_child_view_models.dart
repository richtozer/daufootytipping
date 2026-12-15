import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:watch_it/watch_it.dart';

/// Builds the child view models [DAUCompsViewModel] shows a comp with. Tests
/// pass their own to hand back fakes.
class CompChildViewModels {
  const CompChildViewModels();

  /// The app's tippers, whose link to the signed-in user stats and tips wait on.
  TippersViewModel tippers() => di<TippersViewModel>();

  /// The games of [comp], which [comps] lists.
  GamesViewModel games(DAUComp comp, DAUCompsViewModel comps) =>
      GamesViewModel(comp, comps);

  /// The standings of [comp]'s tippers.
  StatsViewModel stats(
    DAUComp comp,
    GamesViewModel games,
    TippersViewModel tippers,
  ) => StatsViewModel(comp, games, tippers);

  /// The selected tipper's tips in [comp].
  TipsViewModel tips(
    DAUComp comp,
    GamesViewModel games,
    TippersViewModel tippers,
  ) => TipsViewModel.forTipper(comp, games, tippers.selectedTipper);
}
