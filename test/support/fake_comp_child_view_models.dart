import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/view_models/comp_child_view_models.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:mocktail/mocktail.dart';

class _MockStatsViewModel extends Mock implements StatsViewModel {}

class _MockTipsViewModel extends Mock implements TipsViewModel {}

/// Tippers whose user is already linked.
class _LinkedTippersViewModel extends Mock implements TippersViewModel {
  @override
  Future<void> get isUserLinked => Future.value();
}

/// Hands [DAUCompsViewModel] ready-made child view models instead of building
/// real ones: [gamesViewModel], and [stats] and [tips] or plain mocks.
class FakeCompChildViewModels implements CompChildViewModels {
  FakeCompChildViewModels(
    this.gamesViewModel, {
    StatsViewModel? stats,
    TipsViewModel? tips,
  }) : statsViewModel = stats ?? _MockStatsViewModel(),
       tipsViewModel = tips ?? _MockTipsViewModel();

  final GamesViewModel gamesViewModel;
  final StatsViewModel statsViewModel;
  final TipsViewModel tipsViewModel;
  final TippersViewModel _tippers = _LinkedTippersViewModel();

  /// The comp each games view model was asked for, in order.
  final List<DAUComp> gamesBuiltFor = [];

  @override
  TippersViewModel tippers() => _tippers;

  @override
  GamesViewModel games(DAUComp comp, DAUCompsViewModel comps) {
    gamesBuiltFor.add(comp);
    return gamesViewModel;
  }

  @override
  StatsViewModel stats(
    DAUComp comp,
    GamesViewModel games,
    TippersViewModel tippers,
  ) => statsViewModel;

  @override
  TipsViewModel tips(
    DAUComp comp,
    GamesViewModel games,
    TippersViewModel tippers,
  ) => tipsViewModel;
}
