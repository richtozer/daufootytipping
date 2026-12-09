import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:firebase_functions/firebase_functions.dart';
import 'package:dart_functions/auth_bypass_guard.dart';
import 'package:dart_functions/comp_records.dart';
import 'package:dart_functions/errors.dart';
import 'package:dart_functions/fixture_download/fixture_downloader.dart';
import 'package:dart_functions/fixture_url_guard.dart';
import 'package:dart_functions/http/secret_command.dart';
import 'package:dart_functions/identity/admin_gate.dart';
import 'package:dart_functions/identity/backend_tippers.dart';
import 'package:dart_functions/identity/callables.dart';
import 'package:dart_functions/rtdb/emulator_admin_client.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dart_functions/scoring/scoring_command_claim.dart';
import 'package:dart_functions/scoring/scoring_commands.dart';
import 'package:dart_functions/scoring/scoring_games.dart';
import 'package:dart_functions/scoring/scoring_tips.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';


void logFunction(String message) {
  stdout.writeln('[adminFixtureDownload] $message');
}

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
    (request) => _handleAppBadgeCountRequest(request, openDatabase),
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
    final resultMsg = await _fixtureDownloader(db).downloadForAdministrator(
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

String? extractAdminFixtureDownloadCompKey(Object? data) {
  if (data is! Map) {
    return null;
  }
  final compKey = data['compKey'];
  return compKey is String ? compKey : null;
}

String? extractAdminCheckFixtureUrlUrl(Object? data) {
  if (data is! Map) {
    return null;
  }
  final url = data['url'];
  return url is String ? url : null;
}

String resolveProjectId({required Map<String, String> environment}) {
  final env = environment;
  return env['GCLOUD_PROJECT'] ??
      env['GOOGLE_CLOUD_PROJECT'] ??
      env['GCP_PROJECT'] ??
      env['FIREBASE_PROJECT'] ??
      'dau-footy-tipping-f8a42';
}

String resolveDatabaseUrl({required Map<String, String> environment}) {
  final env = environment;
  final emulatorHost = env['FIREBASE_DATABASE_EMULATOR_HOST'];
  if (emulatorHost != null && emulatorHost.isNotEmpty) {
    final namespace = env['RTDB_EMULATOR_NAMESPACE'] ??
        env['FIREBASE_DATABASE_EMULATOR_NAMESPACE'] ??
        '${resolveProjectId(environment: env)}-default-rtdb';
    return 'http://$emulatorHost/?ns=$namespace';
  }

  final firebaseConfig = env['FIREBASE_CONFIG'];
  if (firebaseConfig != null && firebaseConfig.isNotEmpty) {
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
  }

  return 'https://dau-footy-tipping-f8a42-default-rtdb.asia-southeast1.firebasedatabase.app';
}

const String _backendScoringCommandSecretEnvKey =
    'BACKEND_SCORING_COMMAND_SECRET';
const String _backendScoringCommandUrlEnvKey = 'BACKEND_SCORING_COMMAND_URL';
const String _appBadgeCommandSecretEnvKey = 'APP_BADGE_COMMAND_SECRET';
const String _defaultProjectId = 'dau-footy-tipping-f8a42';
const String _defaultFunctionRegion = 'asia-southeast1';
const String _defaultFunctionsEmulatorOrigin = 'http://127.0.0.1:9229';

String? resolveBackendScoringCommandSecret({
  Map<String, String>? environment,
}) =>
    _nonEmpty((environment ?? Platform.environment)[_backendScoringCommandSecretEnvKey]);

String? resolveAppBadgeCommandSecret({
  Map<String, String>? environment,
}) =>
    _nonEmpty((environment ?? Platform.environment)[_appBadgeCommandSecretEnvKey]);

String? _nonEmpty(String? value) =>
    value == null || value.isEmpty ? null : value;

String? resolveBackendScoringCommandUrl({
  Map<String, String>? environment,
}) {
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

bool isRunningInFirebaseFunctionsEmulator({
  required Map<String, String> environment,
}) {
  final env = environment;
  final value = env['FUNCTIONS_EMULATOR'];
  return value != null && value.isNotEmpty && value != 'false' && value != '0';
}

String? resolveLocalDartFunctionUrl(
  String functionName, {
  required Map<String, String> environment,
}) {
  final env = environment;
  if (!isRunningInFirebaseFunctionsEmulator(environment: env)) {
    return null;
  }

  return [
    _resolveFunctionsEmulatorOrigin(env),
    _resolveFirebaseProjectId(env),
    _resolveFirebaseFunctionRegion(env),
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
  final configuredOrigin = environment['LOCAL_FUNCTIONS_EMULATOR_ORIGIN'] ??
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

/// The backend scoring commands, sent by the TypeScript triggers.
const SecretCommandEndpoint backendScoringCommandRequests =
    SecretCommandEndpoint(
      logName: 'backendScoringCommand',
      secretHeader: 'x-backend-scoring-secret',
      secretLabel: 'Backend scoring command',
      requestLabel: 'backend scoring command',
    );

/// The scheduled fixture download, sent by the TypeScript scheduler with the
/// backend scoring secret.
const SecretCommandEndpoint scheduledFixtureDownloadRequests =
    SecretCommandEndpoint(
      logName: 'scheduledFixtureDownload',
      secretHeader: 'x-backend-scoring-secret',
      secretLabel: 'Backend command',
      requestLabel: 'scheduled fixture',
    );

/// The app badge counts, asked for by the TypeScript notification functions.
const SecretCommandEndpoint appBadgeCountRequests = SecretCommandEndpoint(
  logName: 'appBadgeCount',
  secretHeader: 'x-app-badge-secret',
  secretLabel: 'App badge command',
  requestLabel: 'app badge count',
);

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

Future<Response> _handleAppBadgeCountRequest(
  Request request,
  DatabaseOpener openDatabase,
) => appBadgeCountRequests.serve(
  request,
  expectedSecret: resolveAppBadgeCommandSecret(),
  run: () async {
    final payload = await readJsonObjectBody(request);
    final compKey = payload['compKey'];
    if (compKey is! String || compKey.trim().isEmpty) {
      throw InvalidArgumentError('compKey is required');
    }
    final requestedTipperIds = _parseRequestedAppBadgeTipperIds(
      payload['tipperIds'],
    );

    final db = await openDatabase();
    final comp = await loadComp(db, compKey);
    final results = calculateOutstandingTipCounts(
      comp: comp,
      games: await loadScoringGames(db, comp),
      allTippers: await loadBackendTippers(db),
      tipsByTipperRaw: await loadTipsByTipperRaw(db, compKey),
      now: DateTime.now().toUtc(),
      requestedTipperIds: requestedTipperIds,
    );
    return Response.ok(
      jsonEncode(<String, dynamic>{
        'compKey': compKey,
        'calculatedAt': DateTime.now().toUtc().toIso8601String(),
        'counts': results,
      }),
      headers: jsonHeaders,
    );
  },
);

Set<String>? _parseRequestedAppBadgeTipperIds(Object? rawTipperIds) {
  if (rawTipperIds == null) {
    return null;
  }
  if (rawTipperIds is! List) {
    throw InvalidArgumentError('tipperIds must be an array');
  }
  final result = <String>{};
  for (final rawTipperId in rawTipperIds) {
    if (rawTipperId is! String || rawTipperId.trim().isEmpty) {
      throw InvalidArgumentError('tipperIds must contain non-empty strings');
    }
    result.add(rawTipperId);
  }
  return result;
}

Map<String, int> calculateOutstandingTipCounts({
  required DAUComp comp,
  required List<Game> games,
  required List<Tipper> allTippers,
  required Map<String, dynamic> tipsByTipperRaw,
  required DateTime now,
  Set<String>? requestedTipperIds,
}) {
  for (final round in comp.daurounds) {
    round.games = games
        .where(
          (game) =>
              game.getDAURound(comp)?.dAUroundNumber == round.dAUroundNumber,
        )
        .toList();
  }
  const RoundsLinkingService().finalizeRoundsAndComputeUnassigned(
    rounds: comp.daurounds,
    allGames: games,
    nrlCutoff: comp.nrlRegularCompEndDateUTC,
    aflCutoff: comp.aflRegularCompEndDateUTC,
    now: now,
  );

  final badgeRounds = OutstandingTipsCalculator.appBadgeRoundsForTime(
    rounds: comp.daurounds,
    now: now,
  );

  final tippersById = <String, Tipper>{
    for (final tipper in allTippers)
      if (tipper.dbkey != null) tipper.dbkey!: tipper,
  };
  final result = <String, int>{};
  final targetTipperIds = requestedTipperIds ?? tippersById.keys.toSet();
  for (final tipperId in targetTipperIds) {
    final tipper = tippersById[tipperId];
    final eligible = tipper != null &&
        !tipper.isAnonymous &&
        tipper.paidForComp(comp);
    if (!eligible) {
      if (requestedTipperIds != null) {
        result[tipperId] = 0;
      }
      continue;
    }

    final submittedGameKeys = <String>{};
    final rawTips = tipsByTipperRaw[tipperId];
    if (rawTips is Map) {
      submittedGameKeys.addAll(rawTips.keys.map((key) => key.toString()));
    }
    var count = 0;
    for (final badgeRound in badgeRounds) {
      count += OutstandingTipsCalculator.countUpcomingUntippedGames(
        games: badgeRound.games,
        submittedGameKeys: submittedGameKeys,
        now: now,
      );
    }
    result[tipperId] = count;
  }
  return result;
}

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
    final result = await _fixtureDownloader(
      db,
    ).downloadScheduled(now: DateTime.now().toUtc());
    log('completed with status=${result.outcome.apiValue}');
    return Response.ok(
      jsonEncode(<String, dynamic>{
        'success': true,
        'status': result.outcome.apiValue,
        'message': result.message,
      }),
      headers: jsonHeaders,
    );
  },
);

/// The downloader production uses: real fetches, then the rescore and the
/// token cleanup.
FixtureDownloader _fixtureDownloader(RestDatabase db) => FixtureDownloader(
  db: db,
  fetchFixtureJson: _fetchFixtureJson,
  afterSuccessfulDownload: (comp, now) =>
      _afterSuccessfulFixtureDownload(db: db, comp: comp, now: now),
);

Future<void> _afterSuccessfulFixtureDownload({
  required RestDatabase db,
  required DAUComp comp,
  required DateTime now,
}) async {
  await _triggerBackendScoringAdminRescore(
    compKey: compKeyOf(comp),
    now: now,
  );
  await _deleteStaleTokens(db);
}

Future<void> _triggerBackendScoringAdminRescore({
  required String compKey,
  required DateTime now,
}) async {
  final commandUrl = resolveBackendScoringCommandUrl();
  if (commandUrl == null || commandUrl.isEmpty) {
    throw InternalError('Backend scoring command URL is not configured');
  }

  final commandSecret = resolveBackendScoringCommandSecret();
  if (commandSecret == null || commandSecret.isEmpty) {
    throw InternalError('Backend scoring command secret is not configured');
  }

  final sourceEventId =
      'fixture_download_${compKey}_${now.microsecondsSinceEpoch}';
  final command = BackendScoringCommand(
    commandType: BackendScoringCommandType.adminRescore,
    compKey: compKey,
    roundNumber: null,
    tipperId: null,
    gameKey: null,
    sourceEventId: sourceEventId,
    sourcePath: '/admin/fixtureDownload',
    scopeKey: 'comp:$compKey/all_rounds/all_tippers',
    commandId: buildBackendScoringCommandId(sourceEventId),
  );

  logFunction(
    'fixtureDownload: triggering backend scoring admin rescore '
    'for compKey=$compKey',
  );
  final response = await http.post(
    Uri.parse(commandUrl),
    headers: <String, String>{
      ...jsonHeaders,
      backendScoringCommandRequests.secretHeader: commandSecret,
    },
    body: jsonEncode(<String, dynamic>{
      'command': command.toJson(),
    }),
  );

  if (response.statusCode != 200) {
    throw InternalError(
      'Backend scoring command failed with HTTP ${response.statusCode}: ${response.body}',
    );
  }
  logFunction(
    'fixtureDownload: triggered backend scoring admin rescore '
    'for compKey=$compKey',
  );
}

Future<void> _deleteStaleTokens(RestDatabase db) async {
  try {
    final snapshot = await db.ref(paths.tokensPath).once();
    final rawTokens = snapshot.value;
    if (rawTokens is! Map) {
      return;
    }

    final nowMillis = DateTime.now().millisecondsSinceEpoch;
    final staleThreshold = nowMillis - const Duration(days: 30).inMilliseconds;
    var deletedCount = 0;

    for (final userEntry in rawTokens.entries) {
      final userKey = userEntry.key;
      final userTokens = userEntry.value;
      if (userKey is! String || userKey.isEmpty || userTokens is! Map) {
        continue;
      }

      for (final tokenEntry in userTokens.entries) {
        final tokenKey = tokenEntry.key;
        final tokenValue = tokenEntry.value;
        if (tokenKey is! String ||
            tokenKey.isEmpty ||
            tokenValue is! String ||
            tokenValue.isEmpty) {
          continue;
        }

        final tokenMillis =
            DateTime.tryParse(tokenValue)?.millisecondsSinceEpoch;
        if (tokenMillis != null && tokenMillis < staleThreshold) {
          await db
              .ref(paths.tokensPath)
              .child(userKey)
              .child(tokenKey)
              .remove();
          deletedCount += 1;
        }
      }
    }

    logFunction('token cleanup removed $deletedCount stale tokens');
  } catch (error, stackTrace) {
    logFunction('token cleanup failed: $error\n$stackTrace');
  }
}

Future<Object?> readDatabaseValue(RestDatabase db, String path) async {
  final reference = db.ref(path);
  final snapshot = await reference.once();
  return snapshot.value;
}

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

typedef BackendScoringCommandExecutor = Future<BackendScoringCommandResult>
    Function({
  required RestDatabase db,
  required BackendScoringCommand command,
  required DateTime now,
});

Future<BackendScoringCommandResult> executeAdminScoringRescore({
  required String authUid,
  required String compKey,
  required RestDatabase db,
  required DateTime now,
  BackendScoringCommandExecutor executeCommand = executeBackendScoringCommand,
  AdministratorCheck? requireAdministrator,
}) async {
  await (requireAdministrator ?? requireAdministratorIn(db))(authUid);

  final sourceEventId = 'admin_rescore_${compKey}_${now.microsecondsSinceEpoch}';
  return executeCommand(
    db: db,
    command: BackendScoringCommand(
      commandType: BackendScoringCommandType.adminRescore,
      compKey: compKey,
      roundNumber: null,
      tipperId: null,
      gameKey: null,
      sourceEventId: sourceEventId,
      sourcePath: '/admin/scoringRescore',
      scopeKey: 'comp:$compKey/all_rounds/all_tippers',
      commandId: buildBackendScoringCommandId(sourceEventId),
    ),
    now: now,
  );
}

typedef FixtureUrlChecker = Future<bool> Function(Uri url);

Future<bool> checkFixtureUrlActive({
  required String authUid,
  required String url,
  FixtureUrlChecker? checkUrl,
  FixtureUrlHostResolver resolveHost = InternetAddress.lookup,
  required RestDatabase db,
  AdministratorCheck? requireAdministrator,
}) async {
  await (requireAdministrator ?? requireAdministratorIn(db))(authUid);

  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    throw InvalidArgumentError('url must be a valid absolute URL');
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw InvalidArgumentError('url must use http or https');
  }

  if (!await isAllowedFixtureUrlHost(uri, resolveHost: resolveHost)) {
    throw InvalidArgumentError('url host is not allowed');
  }

  final checker =
      checkUrl ??
      (target) => fetchFixtureUrlActive(target, resolveHost: resolveHost);
  return checker(uri);
}

Future<List<Object?>> _fetchFixtureJson(Uri url) async {
  final response = await http
      .get(
        url,
        headers: {'Content-Type': 'application/json; charset=UTF-8'},
      )
      .timeout(const Duration(seconds: 30));
  if (response.statusCode == 200) {
    final decoded = json.decode(utf8.decode(response.bodyBytes));
    if (decoded is List) {
      return decoded;
    }
    throw Exception('Expected list, got ${decoded.runtimeType}');
  }
  throw Exception('Failed to fetch fixture from $url: ${response.statusCode}');
}
