import 'dart:io';

import 'package:dart_functions/rtdb/emulator_admin_client.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart' show fail;

/// Namespace of the demo project the rules_test emulator runs.
const String emulatorNamespace = 'demo-dau-rules';

final String? _emulatorHost =
    Platform.environment['FIREBASE_DATABASE_EMULATOR_HOST'];

/// Why the emulator-backed tests are skipped, or null when they will run.
///
/// Run them with `npm run test:dart` in rules_test, which starts the Database
/// emulator inside the isolation boundary and sets the host variable.
final String? emulatorSkipReason = _emulatorHost == null
    ? 'needs FIREBASE_DATABASE_EMULATOR_HOST (run npm run test:dart in rules_test)'
    : null;

http.Client _unwrapped(http.Client client) => client;

/// The production REST handle, pointed at the emulator. [wrap] puts a client of
/// the test's own in front of the connection, to make requests fail on purpose.
RestDatabase openEmulatorDatabase({
  http.Client Function(http.Client inner) wrap = _unwrapped,
}) => openWrappedEmulatorDatabase(wrap: wrap).$1;

/// Opens a database and returns the same wrapped client it sends requests through.
(RestDatabase, T) openWrappedEmulatorDatabase<T extends http.Client>({
  required T Function(http.Client inner) wrap,
  Duration requestTimeout = defaultRestRequestTimeout,
}) {
  final host = _emulatorHost;
  if (host == null) {
    throw StateError(
      emulatorSkipReason ?? fail('No skip reason for the missing emulator'),
    );
  }
  final client = wrap(EmulatorAdminClient(http.Client()));
  final database = RestDatabase(
    client: client,
    databaseUrl: 'http://$host/?ns=$emulatorNamespace',
    requestTimeout: requestTimeout,
  );
  return (database, client);
}

/// Opens a fresh handle and clears the data for one emulator test.
Future<RestDatabase> openCleanEmulatorDatabase() async {
  final database = openEmulatorDatabase();
  await clearEmulatorDatabase(database);
  return database;
}

/// Removes everything from the emulator database.
Future<void> clearEmulatorDatabase(RestDatabase database) =>
    database.ref('/').remove();
