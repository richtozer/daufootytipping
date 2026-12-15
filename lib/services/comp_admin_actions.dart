import 'dart:developer';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/admin_comp_functions.dart';
import 'package:daufootytipping/services/admin_function_endpoints.dart';
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:flutter/foundation.dart';

/// The admin comp jobs: saving a comp, downloading its fixture and rescoring
/// it. Notifies when a fixture download starts or ends.
class CompAdminActions extends ChangeNotifier {
  /// Calls the admin backend through [functions] and writes comps to [repo].
  /// Fixture links are checked by [urlHealthChecker], or by the backend.
  CompAdminActions({
    required AdminCompFunctions functions,
    required DauCompsRepository repo,
    UrlHealthChecker? urlHealthChecker,
  }) : _functions = functions,
       _attributeStore = DauCompAttributeStore(repo),
       _urlHealthChecker =
           urlHealthChecker ??
           UrlHealthChecker(remoteChecker: functions.checkFixtureUrlActive);

  /// Reads the admin function addresses from [config].
  factory CompAdminActions.forConfig(ConfigViewModel config) =>
      CompAdminActions(
        functions: AdminCompFunctions(
          AdminFunctionEndpoints(
            baseURLProvider: () => config.cloudFunctionsBaseURL,
            rescoreURLProvider: () => config.adminScoringRescoreURL,
            rescoreURLLoader: config.loadAdminScoringRescoreURL,
            checkFixtureUrlURLProvider: () => config.adminCheckFixtureUrlURL,
            checkFixtureUrlURLLoader: config.loadAdminCheckFixtureUrlURL,
          ),
        ),
        repo: FirebaseDauCompsRepository(),
      );

  final AdminCompFunctions _functions;
  final DauCompAttributeStore _attributeStore;
  final UrlHealthChecker _urlHealthChecker;
  late final DauCompSaver _saver = DauCompSaver(
    DauCompSaveContext(
      urlHealthChecker: _urlHealthChecker,
      storage: DauCompSaveStorage(
        createNewComp: _attributeStore.newDAUComp,
        saveBatch: _attributeStore.saveBatch,
        updateCompAttribute: _attributeStore.updateCompAttribute,
        updateRoundAttribute: _attributeStore.updateRoundAttribute,
      ),
      downloadFixtures: downloadFixtures,
    ),
  );

  bool _isDownloading = false;
  bool _disposed = false;

  /// Whether a fixture download is running.
  bool get isDownloading => _isDownloading;

  /// Saves [draft] against [baseline] to [existingComp], or creates a comp
  /// from [draft] when [existingComp] is null, then calls [onCompSaved] and
  /// downloads the fixture when its dates moved or [forceDownload] is set.
  Future<CompSaveOutcome> save({
    required CompDraft baseline,
    required CompDraft draft,
    required DAUComp? existingComp,
    List<DAURound> baseRounds = const [],
    Future<void> Function(String compDbKey)? onCompSaved,
    bool forceDownload = false,
  }) => _saver.processAndSave(
    baseline: baseline,
    draft: draft,
    existingComp: existingComp,
    baseRounds: baseRounds,
    onCompSaved: onCompSaved,
    forceDownload: forceDownload,
  );

  /// Downloads [comp]'s fixture on the backend, which rescores as it goes.
  Future<String> downloadFixtures(DAUComp comp) async {
    if (_isDownloading) {
      log('CompAdminActions.downloadFixtures() is already downloading');
      return 'Fixture data is already downloading';
    }
    try {
      return await _functions.downloadFixtures(
        comp.dbkey,
        onStarted: () => _setDownloading(true),
      );
    } finally {
      _setDownloading(false);
    }
  }

  /// Rescores [comp] on the backend.
  Future<String> rescore(DAUComp comp) => _functions.rescore(comp.dbkey);

  void _setDownloading(bool downloading) {
    if (_isDownloading == downloading) {
      return;
    }
    _isDownloading = downloading;
    // A download can finish after the page that started it has closed.
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
