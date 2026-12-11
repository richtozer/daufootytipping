import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_functions/admin_actions.dart';
import 'package:dart_functions/app_badge_counts.dart';
import 'package:dart_functions/auth_bypass_guard.dart';
import 'package:dart_functions/errors.dart';
import 'package:dart_functions/fixture_download/fixture_downloader.dart';
import 'package:dart_functions/http/secret_command.dart';
import 'package:dart_functions/identity/callables.dart';
import 'package:dart_functions/rtdb/emulator_admin_client.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dart_functions/runtime_config.dart';
import 'package:dart_functions/scoring/scoring_commands.dart';
import 'package:dau_shared/dau_shared.dart';
import 'package:firebase_functions/firebase_functions.dart';
import 'package:http/http.dart' as http;

const _adminCallableOptions = CallableOptions(
  region: Region(SupportedRegion.asiaSoutheast1),
  timeoutSeconds: TimeoutSeconds(300),
  enforceAppCheck: EnforceAppCheck(true),
);
const _backendScoringCommandOptions = HttpsOptions(
  region: Region(SupportedRegion.asiaSoutheast1),
  timeoutSeconds: TimeoutSeconds(300),
);
const _scheduledFixtureDownloadOptions = HttpsOptions(
  region: Region(SupportedRegion.asiaSoutheast1),
  timeoutSeconds: TimeoutSeconds(300),
);
const _appBadgeCountOptions = HttpsOptions(
  region: Region(SupportedRegion.asiaSoutheast1),
  timeoutSeconds: TimeoutSeconds(120),
  invoker: Invoker.public(),
);

void main() async {
  // Before anything is registered or served: a deployed function must not be
  // able to run with token verification switched off.
  assertNoDebugFeaturesOutsideEmulator(Platform.environment);
  await runFunctions(_registerFunctions);
}

/// Registers every function this worker serves.
///
/// The name: values below are the DEPLOYED endpoint ids and are declared
/// verbatim in hyphenated form. firebase_functions 0.7 lowercases the name
/// as-is (0.6 kebab-cased camelCase for you), so renaming these to camelCase
/// would silently rename every deployed function and break the Flutter client
/// and the TypeScript functions that call these by name.
void _registerFunctions(Firebase firebase) {
  final adminApp = firebase.adminApp;
  Future<RestDatabase> openDatabase() => _openDatabase(() => adminApp.client);

  firebase.https.onCall(
    name: adminFixtureDownloadEndpoint,
    options: _adminCallableOptions,
    (request, response) => _adminFixtureDownload(request, openDatabase),
  );
  firebase.https.onCall(
    name: adminScoringRescoreEndpoint,
    options: _adminCallableOptions,
    (request, response) => _adminScoringRescore(request, openDatabase),
  );
  firebase.https.onCall(
    name: adminCheckFixtureUrlEndpoint,
    options: _adminCallableOptions,
    (request, response) => _adminCheckFixtureUrl(request, openDatabase),
  );

  // The identity callables, listed in identity/callables.dart. In identity
  // mode `off` every one of them refuses.
  registerIdentityCallables(firebase, openDatabase: openDatabase);

  firebase.https.onRequest(
    name: backendScoringCommandEndpoint,
    options: _backendScoringCommandOptions,
    (request) => _handleBackendScoringCommandRequest(request, openDatabase),
  );
  firebase.https.onRequest(
    name: scheduledFixtureDownloadEndpoint,
    options: _scheduledFixtureDownloadOptions,
    (request) => _handleScheduledFixtureDownloadRequest(request, openDatabase),
  );
  firebase.https.onRequest(
    name: appBadgeCountEndpoint,
    options: _appBadgeCountOptions,
    (request) => handleAppBadgeCountRequest(request, openDatabase),
  );
}

Future<CallableResult<Map<String, Object?>>> _adminFixtureDownload(
  CallableRequest<Object?> request,
  DatabaseOpener openDatabase,
) async {
  logFunction('adminFixtureDownload: callable invoked');
  final auth = request.auth;
  if (auth == null) {
    logFunction('adminFixtureDownload: missing callable auth');
    throw UnauthenticatedError('User must be authenticated');
  }
  final uid = auth.uid;
  logFunction('adminFixtureDownload: auth uid=$uid');

  final db = await openDatabase();
  try {
    final compKey = extractAdminFixtureDownloadCompKey(request.data);
    logFunction('adminFixtureDownload: compKey=$compKey');
    if (compKey == null || compKey.isEmpty) {
      throw InvalidArgumentError('Missing required parameter: compKey');
    }
    final resultMsg = await fixtureDownloader(db).downloadForAdministrator(
      authUid: uid,
      compKey: compKey,
      now: DateTime.now().toUtc(),
    );
    return CallableResult({'success': true, 'message': resultMsg});
  } on HttpResponseException catch (e) {
    logFunction('adminFixtureDownload: callable error: $e');
    rethrow;
  } catch (e, stackTrace) {
    logFunction('adminFixtureDownload: unexpected failure: $e\n$stackTrace');
    rethrow;
  }
}

Future<CallableResult<Map<String, Object?>>> _adminScoringRescore(
  CallableRequest<Object?> request,
  DatabaseOpener openDatabase,
) async {
  final auth = request.auth;
  if (auth == null) {
    throw UnauthenticatedError('User must be authenticated');
  }
  final compKey = extractAdminFixtureDownloadCompKey(request.data);
  if (compKey == null || compKey.isEmpty) {
    throw InvalidArgumentError('Missing required parameter: compKey');
  }
  final result = await executeAdminScoringRescore(
    authUid: auth.uid,
    compKey: compKey,
    db: await openDatabase(),
    now: DateTime.now().toUtc(),
  );
  return CallableResult({'success': true, 'message': result.message});
}

Future<CallableResult<Map<String, Object?>>> _adminCheckFixtureUrl(
  CallableRequest<Object?> request,
  DatabaseOpener openDatabase,
) async {
  logFunction('adminCheckFixtureUrl: callable invoked');
  final auth = request.auth;
  if (auth == null) {
    logFunction('adminCheckFixtureUrl: missing callable auth');
    throw UnauthenticatedError('User must be authenticated');
  }
  try {
    final url = extractAdminCheckFixtureUrlUrl(request.data);
    if (url == null || url.isEmpty) {
      throw InvalidArgumentError('Missing required parameter: url');
    }
    final active = await checkFixtureUrlActive(
      authUid: auth.uid,
      url: url,
      // The caller's administrator role is read from the database.
      db: await openDatabase(),
    );
    return CallableResult({'active': active});
  } on HttpResponseException catch (e) {
    logFunction('adminCheckFixtureUrl: callable error: $e');
    rethrow;
  } catch (e, stackTrace) {
    logFunction('adminCheckFixtureUrl: unexpected failure: $e\n$stackTrace');
    rethrow;
  }
}

Future<Response> _handleBackendScoringCommandRequest(
  Request request,
  DatabaseOpener openDatabase,
) => backendScoringCommandRequests.serve(
  request,
  expectedSecret: resolveBackendScoringCommandSecret(),
  run: () async {
    final payload = await readJsonObjectBody(request);
    final rawCommand = payload['command'];
    final commandJson = rawCommand is Map
        ? Map<String, dynamic>.from(rawCommand)
        : payload;
    final BackendScoringCommand command;
    try {
      command = BackendScoringCommand.fromJson(commandJson);
    } on ArgumentError catch (error) {
      throw InvalidArgumentError(error.message.toString());
    }
    final result = await executeBackendScoringCommand(
      db: await openDatabase(),
      command: command,
      now: DateTime.now().toUtc(),
    );
    return Response.ok(jsonEncode(result.toJson()), headers: jsonHeaders);
  },
);

Future<Response> _handleScheduledFixtureDownloadRequest(
  Request request,
  DatabaseOpener openDatabase,
) => scheduledFixtureDownloadRequests.serve(
  request,
  expectedSecret: resolveBackendScoringCommandSecret(),
  run: () async {
    final log = scheduledFixtureDownloadRequests.log;
    log('request authorized; opening database');
    final db = await openDatabase();
    log('database opened');
    final result = await fixtureDownloader(
      db,
    ).downloadScheduled(now: DateTime.now().toUtc());
    log('completed with status=${result.outcome.apiValue}');
    return Response.ok(
      jsonEncode(<String, Object?>{
        'success': true,
        'status': result.outcome.apiValue,
        'message': result.message,
      }),
      headers: jsonHeaders,
    );
  },
);

/// The database for one request, identity, scoring or fixture: a new
/// [RestDatabase] each time, so the writes it tracks are that request's own.
/// The emulator is reached with an owner token, production with the client
/// [adminClient] gives, which carries the admin app's credentials.
Future<RestDatabase> _openDatabase(
  Future<http.Client> Function() adminClient,
) async {
  final env = Platform.environment;
  final databaseUrl = resolveDatabaseUrl(environment: env);
  final emulatorHost = env['FIREBASE_DATABASE_EMULATOR_HOST'];
  if (emulatorHost != null && emulatorHost.isNotEmpty) {
    return RestDatabase(
      client: _emulatorClient ??= EmulatorAdminClient(http.Client()),
      databaseUrl: databaseUrl,
    );
  }
  final client = await adminClient();
  return RestDatabase(client: client, databaseUrl: databaseUrl);
}

/// Shared by every request in the emulator: one connection pool.
EmulatorAdminClient? _emulatorClient;
