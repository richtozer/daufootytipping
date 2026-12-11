/// Admin callables, fixture download, URL check, rescore, and token cleanup helpers.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_functions/comp_records.dart';
import 'package:dart_functions/errors.dart';
import 'package:dart_functions/fixture_download/fixture_downloader.dart';
import 'package:dart_functions/fixture_url_guard.dart';
import 'package:dart_functions/http/secret_command.dart';
import 'package:dart_functions/identity/admin_gate.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dart_functions/runtime_config.dart';
import 'package:dart_functions/scoring/scoring_command_claim.dart';
import 'package:dart_functions/scoring/scoring_commands.dart';
import 'package:dau_shared/constants/paths.dart' as paths;
import 'package:dau_shared/dau_shared.dart';
import 'package:http/http.dart' as http;

/// Writes a structured log line for fixture download and admin operations.
void logFunction(String message) {
  stdout.writeln('[adminFixtureDownload] $message');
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

/// Extracts the `compKey` parameter from an admin callable payload.
String? extractAdminFixtureDownloadCompKey(Object? data) {
  if (data is! Map) {
    return null;
  }
  final compKey = data['compKey'];
  return compKey is String ? compKey : null;
}

/// Extracts the `url` parameter from an admin fixture URL check payload.
String? extractAdminCheckFixtureUrlUrl(Object? data) {
  if (data is! Map) {
    return null;
  }
  final url = data['url'];
  return url is String ? url : null;
}

/// Executes a [BackendScoringCommand] against [db] at [now].
typedef BackendScoringCommandExecutor =
    Future<BackendScoringCommandResult> Function({
      required RestDatabase db,
      required BackendScoringCommand command,
      required DateTime now,
    });

/// Verifies admin permission for [authUid] and triggers a full-comp rescore.
Future<BackendScoringCommandResult> executeAdminScoringRescore({
  required String authUid,
  required String compKey,
  required RestDatabase db,
  required DateTime now,
  BackendScoringCommandExecutor executeCommand = executeBackendScoringCommand,
  AdministratorCheck? requireAdministrator,
}) async {
  await (requireAdministrator ?? requireAdministratorIn(db))(authUid);

  final sourceEventId =
      'admin_rescore_${compKey}_${now.microsecondsSinceEpoch}';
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

/// Probes whether [url] is currently reachable and active.
typedef FixtureUrlChecker = Future<bool> Function(Uri url);

/// Verifies admin permission for [authUid], validates [url], and checks if active.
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

/// Downloads and decodes a JSON array fixture payload from [url].
Future<List<Object?>> fetchFixtureJson(Uri url) async {
  final response = await http
      .get(url, headers: {'Content-Type': 'application/json; charset=UTF-8'})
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

/// Removes device push tokens older than 30 days under `/Tokens`.
Future<void> deleteStaleTokens(RestDatabase db, {DateTime? now}) async {
  try {
    final snapshot = await db.ref(paths.tokensPath).once();
    final rawTokens = snapshot.value;
    if (rawTokens is! Map) {
      return;
    }

    final nowMillis = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final staleThreshold = nowMillis - const Duration(days: 30).inMilliseconds;
    var deletedCount = 0;

    for (final userEntry in rawTokens.entries) {
      final userKey = userEntry.key;
      final userTokens = userEntry.value;
      if (userKey is! String || userKey.isEmpty || userTokens is! Map) {
        continue;
      }
      deletedCount += await _deleteUserStaleTokens(
        db: db,
        userKey: userKey,
        userTokens: userTokens,
        staleThreshold: staleThreshold,
      );
    }

    logFunction('token cleanup removed $deletedCount stale tokens');
  } catch (error, stackTrace) {
    logFunction('token cleanup failed: $error\n$stackTrace');
  }
}

Future<int> _deleteUserStaleTokens({
  required RestDatabase db,
  required String userKey,
  required Map<Object?, Object?> userTokens,
  required int staleThreshold,
}) async {
  var deletedCount = 0;
  for (final tokenEntry in userTokens.entries) {
    final tokenKey = tokenEntry.key;
    final tokenValue = tokenEntry.value;
    if (tokenKey is! String ||
        tokenKey.isEmpty ||
        tokenValue is! String ||
        tokenValue.isEmpty) {
      continue;
    }

    final tokenMillis = DateTime.tryParse(tokenValue)?.millisecondsSinceEpoch;
    if (tokenMillis != null && tokenMillis < staleThreshold) {
      await db.ref(paths.tokensPath).child(userKey).child(tokenKey).remove();
      deletedCount += 1;
    }
  }
  return deletedCount;
}

/// Sends an HTTP admin-rescore command to the backend scoring worker.
Future<void> triggerBackendScoringAdminRescore({
  required String compKey,
  required DateTime now,
  Map<String, String>? environment,
  Future<http.Response> Function(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
  })?
  post,
}) async {
  final commandUrl = resolveBackendScoringCommandUrl(environment: environment);
  if (commandUrl == null || commandUrl.isEmpty) {
    throw InternalError('Backend scoring command URL is not configured');
  }

  final commandSecret = resolveBackendScoringCommandSecret(
    environment: environment,
  );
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
  final sendPost = post ?? http.post;
  final response = await sendPost(
    Uri.parse(commandUrl),
    headers: <String, String>{
      ...jsonHeaders,
      backendScoringCommandRequests.secretHeader: commandSecret,
    },
    body: jsonEncode(<String, Object?>{'command': command.toJson()}),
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

/// Triggers post-download rescoring and stale token cleanup for [comp].
Future<void> afterSuccessfulFixtureDownload({
  required RestDatabase db,
  required DAUComp comp,
  required DateTime now,
}) async {
  await triggerBackendScoringAdminRescore(compKey: compKeyOf(comp), now: now);
  await deleteStaleTokens(db);
}

/// The downloader production uses: real fetches, then rescore and token cleanup.
FixtureDownloader fixtureDownloader(RestDatabase db) => FixtureDownloader(
  db: db,
  fetchFixtureJson: fetchFixtureJson,
  afterSuccessfulDownload: (comp, now) =>
      afterSuccessfulFixtureDownload(db: db, comp: comp, now: now),
);
