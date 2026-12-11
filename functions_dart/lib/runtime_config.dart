/// Environment and database configuration helpers for the Dart functions worker.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_functions/rtdb/rest_database.dart';

const String _backendScoringCommandSecretEnvKey =
    'BACKEND_SCORING_COMMAND_SECRET';
const String _backendScoringCommandUrlEnvKey = 'BACKEND_SCORING_COMMAND_URL';
const String _appBadgeCommandSecretEnvKey = 'APP_BADGE_COMMAND_SECRET';
const String _defaultProjectId = 'dau-footy-tipping-f8a42';
const String _defaultFunctionRegion = 'asia-southeast1';
const String _defaultFunctionsEmulatorOrigin = 'http://127.0.0.1:9229';

/// Resolves the active Firebase/GCP project id from [environment].
String resolveProjectId({required Map<String, String> environment}) {
  return environment['GCLOUD_PROJECT'] ??
      environment['GOOGLE_CLOUD_PROJECT'] ??
      environment['GCP_PROJECT'] ??
      environment['FIREBASE_PROJECT'] ??
      _defaultProjectId;
}

/// Resolves the RTDB base URL for emulator or production from [environment].
String resolveDatabaseUrl({required Map<String, String> environment}) {
  final emulatorHost = environment['FIREBASE_DATABASE_EMULATOR_HOST'];
  if (emulatorHost != null && emulatorHost.isNotEmpty) {
    final namespace =
        environment['RTDB_EMULATOR_NAMESPACE'] ??
        environment['FIREBASE_DATABASE_EMULATOR_NAMESPACE'] ??
        '${resolveProjectId(environment: environment)}-default-rtdb';
    return 'http://$emulatorHost/?ns=$namespace';
  }

  final firebaseConfig = environment['FIREBASE_CONFIG'];
  if (firebaseConfig != null && firebaseConfig.isNotEmpty) {
    final configuredUrl = _readConfiguredDatabaseUrl(firebaseConfig);
    if (configuredUrl != null) {
      return configuredUrl;
    }
  }

  return 'https://dau-footy-tipping-f8a42-default-rtdb.asia-southeast1.firebasedatabase.app';
}

String? _readConfiguredDatabaseUrl(String firebaseConfig) {
  try {
    final decoded = json.decode(firebaseConfig);
    if (decoded is Map) {
      final configuredUrl = decoded['databaseURL'];
      if (configuredUrl is String && configuredUrl.isNotEmpty) {
        return configuredUrl;
      }
    }
  } on FormatException {
    // Not the error itself: its text quotes part of the config.
    stdout.writeln('Ignoring FIREBASE_CONFIG, which is not JSON.');
  }
  return null;
}

/// Reads the shared secret protecting backend scoring HTTP commands.
String? resolveBackendScoringCommandSecret({
  Map<String, String>? environment,
}) => _nonEmpty(
  (environment ?? Platform.environment)[_backendScoringCommandSecretEnvKey],
);

/// Reads the shared secret protecting app badge count HTTP requests.
String? resolveAppBadgeCommandSecret({Map<String, String>? environment}) =>
    _nonEmpty(
      (environment ?? Platform.environment)[_appBadgeCommandSecretEnvKey],
    );

String? _nonEmpty(String? value) =>
    value == null || value.isEmpty ? null : value;

/// Resolves the URL of the `backend-scoring-command` HTTP endpoint.
String? resolveBackendScoringCommandUrl({Map<String, String>? environment}) {
  final env = environment ?? Platform.environment;
  final localUrl = resolveLocalDartFunctionUrl(
    'backend-scoring-command',
    environment: env,
  );
  if (localUrl != null) {
    return localUrl;
  }

  return _nonEmpty(env[_backendScoringCommandUrlEnvKey]);
}

/// Whether the process is running inside the Firebase Functions emulator.
bool isRunningInFirebaseFunctionsEmulator({
  required Map<String, String> environment,
}) {
  final value = environment['FUNCTIONS_EMULATOR'];
  return value != null && value.isNotEmpty && value != 'false' && value != '0';
}

/// Builds the local emulator URL for [functionName], or null outside emulation.
String? resolveLocalDartFunctionUrl(
  String functionName, {
  required Map<String, String> environment,
}) {
  if (!isRunningInFirebaseFunctionsEmulator(environment: environment)) {
    return null;
  }

  return [
    _resolveFunctionsEmulatorOrigin(environment),
    _resolveFirebaseProjectId(environment),
    _resolveFirebaseFunctionRegion(environment),
    functionName,
  ].join('/');
}

String _resolveFirebaseProjectId(Map<String, String> environment) {
  return environment['GCLOUD_PROJECT'] ??
      environment['GOOGLE_CLOUD_PROJECT'] ??
      environment['GCP_PROJECT'] ??
      environment['FIREBASE_PROJECT'] ??
      _defaultProjectId;
}

String _resolveFirebaseFunctionRegion(Map<String, String> environment) {
  return environment['FUNCTION_REGION'] ??
      environment['FUNCTIONS_REGION'] ??
      _defaultFunctionRegion;
}

String _resolveFunctionsEmulatorOrigin(Map<String, String> environment) {
  final configuredOrigin =
      environment['LOCAL_FUNCTIONS_EMULATOR_ORIGIN'] ??
      environment['FUNCTIONS_EMULATOR_ORIGIN'] ??
      environment['FUNCTIONS_EMULATOR_HOST'];
  if (configuredOrigin != null && configuredOrigin.trim().isNotEmpty) {
    return _normalizeOrigin(configuredOrigin);
  }

  return _defaultFunctionsEmulatorOrigin;
}

String _normalizeOrigin(String value) {
  final trimmed = value.trim().replaceAll(RegExp(r'/+$'), '');
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    return trimmed;
  }

  return 'http://$trimmed';
}

/// Reads the raw JSON value stored at [path] in [db].
Future<Object?> readDatabaseValue(RestDatabase db, String path) async {
  final reference = db.ref(path);
  final snapshot = await reference.once();
  return snapshot.value;
}
