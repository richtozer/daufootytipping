import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/services/app_startup.dart';
import 'package:daufootytipping/services/tipping_deadline.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/view_models/search_query_provider.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

class _MockDatabaseReference extends Mock implements DatabaseReference {}

class _MockDatabaseEvent extends Mock implements DatabaseEvent {}

class _MockDataSnapshot extends Mock implements DataSnapshot {}

/// A grace period other than the default, so following it shows the
/// administrator's setting was read rather than the fallback.
const int _adminGracePeriodSeconds = 300;

void main() {
  late StreamController<DatabaseEvent> configEvents;
  late ConfigViewModel config;

  setUp(() async {
    await di.reset();
    configEvents = StreamController<DatabaseEvent>.broadcast();
    final configRef = _MockDatabaseReference();
    when(() => configRef.onValue).thenAnswer((_) => configEvents.stream);
    config = ConfigViewModel(
      db: configRef,
      initialLoadTimeout: const Duration(seconds: 1),
    );
  });

  tearDown(() async {
    await di.reset();
    config.dispose();
    await configEvents.close();
  });

  test('the tipping deadline follows the administrator grace period', () async {
    expect(_adminGracePeriodSeconds, isNot(defaultTipGracePeriodSeconds));

    registerAppViewModels(config);
    configEvents.add(
      _configEvent(<String, Object?>{
        p.currentDAUCompKey: 'comp-2026',
        p.createLinkedTipperKey: true,
        tipGracePeriodSecondsKey: _adminGracePeriodSeconds,
      }),
    );
    await config.initialLoadComplete;

    expect(configuredTipGracePeriodSeconds, _adminGracePeriodSeconds);
    expect(identical(di<ConfigViewModel>(), config), isTrue);
  });

  test('registers the search query shared by the admin pages', () {
    registerAppViewModels(config);

    expect(di.isRegistered<SearchQueryProvider>(), isTrue);
  });
}

_MockDatabaseEvent _configEvent(Map<String, Object?> values) {
  final snapshot = _MockDataSnapshot();
  when(() => snapshot.exists).thenReturn(true);
  when(() => snapshot.value).thenReturn(values);
  when(() => snapshot.child(any())).thenAnswer((invocation) {
    final key = invocation.positionalArguments.single as String;
    final child = _MockDataSnapshot();
    when(() => child.value).thenReturn(values[key]);
    return child;
  });
  final event = _MockDatabaseEvent();
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}
