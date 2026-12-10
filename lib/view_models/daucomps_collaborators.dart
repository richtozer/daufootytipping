import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/services/kickoff_refresh_scheduler.dart';
import 'package:daufootytipping/services/selection_init_coordinator.dart';
import 'package:daufootytipping/services/url_health_checker.dart';

/// What a DAUCompsViewModel otherwise builds for itself. Tests pass their own;
/// the app leaves each one out.
class DauCompsCollaborators {
  const DauCompsCollaborators({
    this.selectionInit,
    this.kickoffRefreshScheduler,
    this.urlHealthChecker,
    this.networkFixtureDownloader,
  });

  /// Sets up the games, tips and stats for the comp on show.
  final SelectionInitCoordinator? selectionInit;

  /// Refreshes the comp when the next game kicks off.
  final KickoffRefreshScheduler? kickoffRefreshScheduler;

  /// Checks a comp's fixture URLs before they are saved.
  final UrlHealthChecker? urlHealthChecker;

  /// Downloads a comp's fixture in place of the backend function.
  final Future<String> Function(DAUComp comp)? networkFixtureDownloader;
}
