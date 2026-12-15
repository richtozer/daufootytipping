import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/services/tipping_policy.dart';

import 'package:daufootytipping/services/configured_realtime_database.dart';
import 'package:daufootytipping/services/startup_app_check.dart';
import 'package:daufootytipping/services/startup_profiling.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/services/identity_service.dart'
    show identityFunctionsUrlPatternKey;

/// The startup config read could not reach the database: it timed out, or App
/// Check kept refusing it. From the device this looks the same as having no
/// signal, so the user is told about the connection rather than shown an error.
class ConfigConnectionFailure implements Exception {
  const ConfigConnectionFailure(this.lastError);

  /// The last error the config listener reported, if any. For the log only.
  final Object? lastError;

  @override
  String toString() => lastError == null
      ? 'Config load could not reach the database.'
      : 'Config load could not reach the database. Last error: $lastError';
}

/// The initial config load timed out after config did arrive, but without
/// the keys the app needs to start.
class ConfigMissingKeysFailure implements Exception {
  const ConfigMissingKeysFailure(this.missingKeys);

  /// The config keys that were missing. For the log only.
  final List<String> missingKeys;

  @override
  String toString() =>
      'Config arrived without required keys: ${missingKeys.join(', ')}.';
}

class ConfigViewModel extends ChangeNotifier {
  final DatabaseReference _db;
  StreamSubscription<DatabaseEvent>? _configStream;
  final Duration _initialLoadTimeout;
  final Duration _retryableStartupReconnectDelay;
  final int _maxRetryableStartupReconnectAttempts;
  Timer? _retryableStartupReconnectTimer;
  int _retryableStartupReconnectAttempts = 0;
  Object? _lastInitialLoadError;

  String? _activeDAUComp;
  String? get activeDAUComp => _activeDAUComp;

  String? _minAppVersion;
  String? get minAppVersion => _minAppVersion;

  bool? _createLinkedTipper;
  bool? get createLinkedTipper => _createLinkedTipper;

  int _tipGracePeriodSeconds = defaultTipGracePeriodSeconds;
  int get tipGracePeriodSeconds => _tipGracePeriodSeconds;

  String? _googleClientId;
  String? get googleClientId => _googleClientId;

  String? _cloudFunctionsBaseURL;
  String? get cloudFunctionsBaseURL => _cloudFunctionsBaseURL;

  String? _adminScoringRescoreURL;
  String? get adminScoringRescoreURL => _adminScoringRescoreURL;

  Future<String?> loadAdminScoringRescoreURL() async {
    final cachedValue = _adminScoringRescoreURL;
    if (cachedValue != null) {
      return cachedValue;
    }

    // AppConfig is listened to, so read the key with readOnce.
    final snapshot = await readOnce(_db.child(p.adminScoringRescoreURLKey));
    final loadedValue = _parseOptionalString(snapshot.value);
    if (loadedValue != null && loadedValue != _adminScoringRescoreURL) {
      _adminScoringRescoreURL = loadedValue;
      notifyListeners();
    }
    return loadedValue;
  }

  String? _adminCheckFixtureUrlURL;
  String? get adminCheckFixtureUrlURL => _adminCheckFixtureUrlURL;

  /// Optional: a replacement for the identity callables' address pattern
  /// (`https://{name}-....a.run.app`). Absent in production; the built-in default is used.
  String? _identityFunctionsUrlPattern;
  String? get identityFunctionsUrlPattern => _identityFunctionsUrlPattern;

  Future<String?> loadAdminCheckFixtureUrlURL() async {
    final cachedValue = _adminCheckFixtureUrlURL;
    if (cachedValue != null) {
      return cachedValue;
    }

    // AppConfig is listened to, so read the key with readOnce.
    final snapshot = await readOnce(_db.child(p.adminCheckFixtureUrlURLKey));
    final loadedValue = _parseOptionalString(snapshot.value);
    if (loadedValue != null && loadedValue != _adminCheckFixtureUrlURL) {
      _adminCheckFixtureUrlURL = loadedValue;
      notifyListeners();
    }
    return loadedValue;
  }

  Completer<void> _initialLoadCompleter = Completer();

  Future<void> get initialLoadComplete => _initialLoadCompleter.future;

  /// The config the app needs to start, or null until all of it has arrived.
  ({String activeCompKey, bool createLinkedTipper})? get bootstrapConfig {
    if ((_activeDAUComp, _createLinkedTipper) case (
      final String activeCompKey,
      final bool createLinkedTipper,
    )) {
      return (
        activeCompKey: activeCompKey,
        createLinkedTipper: createLinkedTipper,
      );
    }
    return null;
  }

  /// The keys [bootstrapConfig] still needs.
  List<String> get _missingBootstrapKeys => [
    if (_activeDAUComp == null) p.currentDAUCompKey,
    if (_createLinkedTipper == null) p.createLinkedTipperKey,
  ];

  ConfigViewModel({
    DatabaseReference? db,
    Duration initialLoadTimeout = const Duration(seconds: 15),
    Duration retryableStartupReconnectDelay = const Duration(seconds: 2),
    int maxRetryableStartupReconnectAttempts = 3,
  }) : _db = db ?? configuredDatabaseRef(p.configPathRoot),
       _initialLoadTimeout = initialLoadTimeout,
       _retryableStartupReconnectDelay = retryableStartupReconnectDelay,
       _maxRetryableStartupReconnectAttempts =
           maxRetryableStartupReconnectAttempts {
    _beginInitialLoad();
  }

  /// Forgets every config value, as when the config node is gone.
  void _clearConfigValues() {
    _activeDAUComp = null;
    _minAppVersion = null;
    _createLinkedTipper = null;
    _tipGracePeriodSeconds = defaultTipGracePeriodSeconds;
    _googleClientId = null;
    _cloudFunctionsBaseURL = null;
    _adminScoringRescoreURL = null;
    _adminCheckFixtureUrlURL = null;
    _identityFunctionsUrlPattern = null;
  }

  void _beginInitialLoad({bool resetState = false}) {
    _retryableStartupReconnectTimer?.cancel();
    _retryableStartupReconnectAttempts = 0;
    _lastInitialLoadError = null;
    _configArrived = false;

    if (resetState) {
      _clearConfigValues();
    }

    _initialLoadCompleter = Completer();
    _listenToConfigChanges();
    _armInitialLoadTimeout(_initialLoadCompleter);
  }

  void _armInitialLoadTimeout(Completer<void> completer) {
    unawaited(
      completer.future.timeout(_initialLoadTimeout).catchError((_) {
        if (!identical(_initialLoadCompleter, completer) ||
            completer.isCompleted) {
          return;
        }

        // Config that arrived without the keys the app needs is a setup
        // problem, not a connection one.
        final Exception failure = _configArrived
            ? ConfigMissingKeysFailure(_missingBootstrapKeys)
            : ConfigConnectionFailure(_lastInitialLoadError);
        log('ConfigViewModel initial load failed: $failure');
        completer.completeError(failure);
        notifyListeners();
      }),
    );
  }

  void _listenToConfigChanges() {
    _configStream = _db.onValue.listen(
      _handleConfigEvent,
      onError: _handleConfigError,
    );
  }

  /// Whether a config snapshot has arrived since the initial load began.
  bool _configArrived = false;

  void _handleConfigEvent(DatabaseEvent event) {
    _configArrived = true;
    final bool isFirstLoad = !_initialLoadCompleter.isCompleted;
    final Stopwatch processingStopwatch = Stopwatch()..start();
    final Object? rawValue = event.snapshot.value;
    final int? payloadBytes = StartupProfiling.estimatePayloadBytes(rawValue);
    StartupProfiling.instant(
      'startup.config_snapshot_received',
      arguments: <String, Object?>{
        'exists': event.snapshot.exists,
        'payloadBytes': payloadBytes ?? -1,
        'firstLoad': isFirstLoad,
      },
    );

    if (event.snapshot.exists) {
      _processSnapshot(event.snapshot);
    } else {
      log(
        'ConfigViewModel._listenToConfigChanges() No config found in database',
      );
      // The config node is gone, so none of its values hold any more.
      _clearConfigValues();
    }

    if (!_initialLoadCompleter.isCompleted && bootstrapConfig != null) {
      _retryableStartupReconnectTimer?.cancel();
      _retryableStartupReconnectAttempts = 0;
      _initialLoadCompleter.complete();
    }
    processingStopwatch.stop();
    StartupProfiling.instant(
      'startup.config_snapshot_processed',
      arguments: <String, Object?>{
        'elapsedMs': processingStopwatch.elapsedMilliseconds,
        'firstLoad': isFirstLoad,
        'bootstrapReady': bootstrapConfig != null,
      },
    );
    notifyListeners();
  }

  void _handleConfigError(Object error) {
    _lastInitialLoadError = error;
    log('ConfigViewModel._listenToConfigChanges() Error: $error');

    // For network disconnection errors, attempt reconnection after delay
    if (error.toString().contains('network disconnect') ||
        error.toString().contains('U3.e')) {
      log(
        'Network disconnection detected, attempting reconnection in 5 seconds',
      );
      Timer(const Duration(seconds: 5), () {
        if (!_initialLoadCompleter.isCompleted) {
          _reconnectDatabase();
        }
      });
    } else if (StartupAppCheckSupport.isRetryableProtectedResourceError(
      error,
    )) {
      _scheduleRetryableStartupReconnect(error);
    } else if (!_initialLoadCompleter.isCompleted) {
      // For other errors, complete with error immediately
      _initialLoadCompleter.completeError(error);
      notifyListeners();
    }
  }

  void _scheduleRetryableStartupReconnect(Object error) {
    if (_initialLoadCompleter.isCompleted) {
      return;
    }

    if (_retryableStartupReconnectAttempts >=
        _maxRetryableStartupReconnectAttempts) {
      final ConfigConnectionFailure failure = ConfigConnectionFailure(error);
      log('ConfigViewModel initial load failed: $failure');
      _initialLoadCompleter.completeError(failure);
      notifyListeners();
      return;
    }

    _retryableStartupReconnectAttempts += 1;
    _retryableStartupReconnectTimer?.cancel();
    log(
      'Retryable startup error detected, retrying config stream in ${_retryableStartupReconnectDelay.inMilliseconds}ms '
      '(attempt $_retryableStartupReconnectAttempts/$_maxRetryableStartupReconnectAttempts).',
    );
    _retryableStartupReconnectTimer = Timer(
      _retryableStartupReconnectDelay,
      () {
        if (!_initialLoadCompleter.isCompleted) {
          _reconnectDatabase();
        }
      },
    );
  }

  void _reconnectDatabase() {
    try {
      unawaited(_configStream?.cancel());
      _listenToConfigChanges();
    } catch (e, stackTrace) {
      log('Failed to reconnect database: $e');
      if (!_initialLoadCompleter.isCompleted) {
        _initialLoadCompleter.completeError(e, stackTrace);
        notifyListeners();
      }
    }
  }

  Future<void> retryInitialLoad() async {
    if (!_initialLoadCompleter.isCompleted) {
      return;
    }

    await _configStream?.cancel();
    _beginInitialLoad(resetState: true);
    notifyListeners();
  }

  void _processSnapshot(DataSnapshot snapshot) {
    _tipGracePeriodSeconds = parseTipGracePeriodSeconds(
      _snapshotValue(snapshot, tipGracePeriodSecondsKey),
    );
    _activeDAUComp = _parseOptionalString(
      _snapshotValue(snapshot, p.currentDAUCompKey),
    );
    final minimum = _snapshotValue(snapshot, p.minAppVersionKey);
    // Only an absent key disables the gate. Preserve invalid input as an
    // invalid string so a bad RTDB edit cannot grant access.
    _minAppVersion = minimum == null
        ? null
        : (minimum is String ? minimum.trim() : '');
    _createLinkedTipper = _parseOptionalBool(
      _snapshotValue(snapshot, p.createLinkedTipperKey),
    );
    _googleClientId = _parseOptionalString(
      _snapshotValue(snapshot, p.googleClientIdKey),
    );
    _cloudFunctionsBaseURL = _parseOptionalString(
      _snapshotValue(snapshot, p.cloudFunctionsBaseURLKey),
    );
    _adminScoringRescoreURL = _parseOptionalString(
      _snapshotValue(snapshot, p.adminScoringRescoreURLKey),
    );
    _adminCheckFixtureUrlURL = _parseOptionalString(
      _snapshotValue(snapshot, p.adminCheckFixtureUrlURLKey),
    );
    _identityFunctionsUrlPattern = _parseOptionalString(
      _snapshotValue(snapshot, identityFunctionsUrlPatternKey),
    );
  }

  Object? _snapshotValue(DataSnapshot snapshot, String key) {
    final rawValue = snapshot.value;
    if (rawValue is Map && rawValue.containsKey(key)) {
      return rawValue[key];
    }
    return snapshot.child(key).value;
  }

  String? _parseOptionalString(Object? value) {
    if (value is! String) {
      return null;
    }
    final String trimmed = value.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'null') {
      return null;
    }
    return trimmed;
  }

  bool? _parseOptionalBool(Object? value) {
    if (value is bool) {
      return value;
    }
    if (value is num) {
      return value != 0;
    }
    if (value is String) {
      switch (value.trim().toLowerCase()) {
        case 'true':
        case '1':
          return true;
        case 'false':
        case '0':
          return false;
      }
    }
    return null;
  }

  Future<void> setConfigCurrentDAUComp(String value) async {
    await _db.child(p.currentDAUCompKey).set(value);
  }

  @override
  void dispose() {
    _retryableStartupReconnectTimer?.cancel();
    unawaited(_configStream?.cancel());
    super.dispose();
  }
}
