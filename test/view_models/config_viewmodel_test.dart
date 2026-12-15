import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDatabaseReference extends Mock implements DatabaseReference {}

class MockDatabaseEvent extends Mock implements DatabaseEvent {}

class MockDataSnapshot extends Mock implements DataSnapshot {}

void main() {
  late MockDatabaseReference mockDb;
  late StreamController<DatabaseEvent> controller;

  setUp(() {
    mockDb = MockDatabaseReference();
    controller = StreamController.broadcast();
    when(() => mockDb.onValue).thenAnswer((_) => controller.stream);
  });

  tearDown(() async {
    await controller.close();
  });

  test(
    'initial load stays pending while bootstrap config is incomplete',
    () async {
      final viewModel = ConfigViewModel(
        db: mockDb,
        initialLoadTimeout: const Duration(seconds: 1),
      );

      controller.add(
        _databaseEvent(
          _rootSnapshot(
            exists: true,
            value: <String, Object?>{p.currentDAUCompKey: 'comp-2026'},
            children: <String, Object?>{
              p.currentDAUCompKey: _valueSnapshot('comp-2026'),
              p.createLinkedTipperKey: _valueSnapshot(null),
              p.minAppVersionKey: _valueSnapshot(null),
              p.googleClientIdKey: _valueSnapshot(null),
              p.cloudFunctionsBaseURLKey: _valueSnapshot(null),
            },
          ),
        ),
      );

      await Future<void>.delayed(.zero);

      expect(viewModel.activeDAUComp, 'comp-2026');
      expect(viewModel.createLinkedTipper, isNull);
      expect(
        viewModel.initialLoadComplete.timeout(const Duration(milliseconds: 50)),
        throwsA(isA<TimeoutException>()),
      );

      viewModel.dispose();
    },
  );

  test(
    'initial load completes once required bootstrap config arrives',
    () async {
      final viewModel = ConfigViewModel(
        db: mockDb,
        initialLoadTimeout: const Duration(seconds: 1),
      );

      controller.add(
        _databaseEvent(
          _rootSnapshot(
            exists: true,
            value: <String, Object?>{p.currentDAUCompKey: 'comp-2026'},
            children: <String, Object?>{
              p.currentDAUCompKey: _valueSnapshot('comp-2026'),
              p.createLinkedTipperKey: _valueSnapshot(null),
              p.minAppVersionKey: _valueSnapshot(null),
              p.googleClientIdKey: _valueSnapshot(null),
              p.cloudFunctionsBaseURLKey: _valueSnapshot(null),
            },
          ),
        ),
      );

      await Future<void>.delayed(.zero);

      controller.add(
        _databaseEvent(
          _rootSnapshot(
            exists: true,
            value: <String, Object?>{
              p.currentDAUCompKey: 'comp-2026',
              p.createLinkedTipperKey: true,
            },
            children: <String, Object?>{
              p.currentDAUCompKey: _valueSnapshot('comp-2026'),
              p.createLinkedTipperKey: _valueSnapshot(true),
              p.minAppVersionKey: _valueSnapshot('1.2.3'),
              p.googleClientIdKey: _valueSnapshot('client-id'),
              p.cloudFunctionsBaseURLKey: _valueSnapshot('https://example.com'),
              p.adminScoringRescoreURLKey: _valueSnapshot(
                'https://rescore.example.com',
              ),
              p.adminCheckFixtureUrlURLKey: _valueSnapshot(
                'https://check-fixture-url.example.com',
              ),
            },
          ),
        ),
      );

      await viewModel.initialLoadComplete;

      expect(viewModel.activeDAUComp, 'comp-2026');
      expect(viewModel.createLinkedTipper, isTrue);
      expect(viewModel.minAppVersion, '1.2.3');
      expect(viewModel.googleClientId, 'client-id');
      expect(viewModel.cloudFunctionsBaseURL, 'https://example.com');
      expect(viewModel.adminScoringRescoreURL, 'https://rescore.example.com');
      expect(
        viewModel.adminCheckFixtureUrlURL,
        'https://check-fixture-url.example.com',
      );

      viewModel.dispose();
    },
  );

  test(
    'loads the rescore URL directly when the cached snapshot lacks it',
    () async {
      final childReference = MockDatabaseReference();
      final snapshot = MockDataSnapshot();
      when(() => mockDb.child(p.adminScoringRescoreURLKey))
          .thenReturn(childReference);
      when(() => childReference.once())
          .thenAnswer((_) async => _databaseEvent(snapshot));
      when(() => snapshot.value)
          .thenReturn('https://admin-scoring-rescore.example.com');
      final viewModel = ConfigViewModel(
        db: mockDb,
        initialLoadTimeout: const Duration(seconds: 1),
      );

      final value = await viewModel.loadAdminScoringRescoreURL();

      expect(value, 'https://admin-scoring-rescore.example.com');
      expect(viewModel.adminScoringRescoreURL, value);
      verify(() => childReference.once()).called(1);

      viewModel.dispose();
    },
  );

  test('loads the check-fixture-url URL directly when the cached snapshot lacks it', () async {
    final childReference = MockDatabaseReference();
    final snapshot = MockDataSnapshot();
    when(() => mockDb.child(p.adminCheckFixtureUrlURLKey))
        .thenReturn(childReference);
    when(() => childReference.once())
        .thenAnswer((_) async => _databaseEvent(snapshot));
    when(() => snapshot.value)
        .thenReturn('https://admin-check-fixture-url.example.com');
    final viewModel = ConfigViewModel(
      db: mockDb,
      initialLoadTimeout: const Duration(seconds: 1),
    );

    final value = await viewModel.loadAdminCheckFixtureUrlURL();

    expect(value, 'https://admin-check-fixture-url.example.com');
    expect(viewModel.adminCheckFixtureUrlURL, value);
    verify(() => childReference.once()).called(1);

    viewModel.dispose();
  });

  test('loads the rescore URL itself while AppConfig is listened to', () async {
    // On iOS, get() on a child of a listened path answered with the whole
    // parent; a listener on the child itself saw the right value.
    const rescoreURL = 'https://admin-scoring-rescore.example.com';
    final childReference = MockDatabaseReference();
    when(() => mockDb.child(p.adminScoringRescoreURLKey))
        .thenReturn(childReference);
    when(() => childReference.key).thenReturn(p.adminScoringRescoreURLKey);
    final wholeConfig = MockDataSnapshot();
    when(() => wholeConfig.key).thenReturn('AppConfig');
    when(() => wholeConfig.value)
        .thenReturn(<String, Object?>{p.adminScoringRescoreURLKey: rescoreURL});
    when(() => childReference.get()).thenAnswer((_) async => wholeConfig);
    final ownValue = MockDataSnapshot();
    when(() => ownValue.key).thenReturn(p.adminScoringRescoreURLKey);
    when(() => ownValue.value).thenReturn(rescoreURL);
    when(() => childReference.once())
        .thenAnswer((_) async => _databaseEvent(ownValue));
    final viewModel = ConfigViewModel(
      db: mockDb,
      initialLoadTimeout: const Duration(seconds: 1),
    );

    expect(await viewModel.loadAdminScoringRescoreURL(), rescoreURL);

    viewModel.dispose();
  });

  test('config values prefer the materialized root snapshot', () async {
    final viewModel = ConfigViewModel(
      db: mockDb,
      initialLoadTimeout: const Duration(seconds: 1),
    );

    controller.add(
      _databaseEvent(
        _rootSnapshot(
          exists: true,
          value: <String, Object?>{
            p.currentDAUCompKey: 'comp-2026',
            p.createLinkedTipperKey: true,
            p.cloudFunctionsBaseURLKey: 'https://functions.example.com',
            'tipGracePeriodSeconds': 300,
          },
          children: <String, Object?>{
            p.currentDAUCompKey: _valueSnapshot('comp-2026'),
            p.createLinkedTipperKey: _valueSnapshot(true),
            p.minAppVersionKey: _valueSnapshot(null),
            p.googleClientIdKey: _valueSnapshot(null),
            p.cloudFunctionsBaseURLKey: _valueSnapshot(null),
          },
        ),
      ),
    );

    await viewModel.initialLoadComplete;

    expect(viewModel.cloudFunctionsBaseURL, 'https://functions.example.com');
    expect(viewModel.tipGracePeriodSeconds, 300);

    viewModel.dispose();
  });

  test(
    'initial load reports the missing keys when config arrives without them',
    () async {
      final viewModel = ConfigViewModel(
        db: mockDb,
        initialLoadTimeout: const Duration(milliseconds: 20),
      );

      controller.add(
        _databaseEvent(
          _rootSnapshot(
            exists: true,
            value: <String, Object?>{},
            children: <String, Object?>{
              p.currentDAUCompKey: _valueSnapshot(null),
              p.createLinkedTipperKey: _valueSnapshot(null),
              p.minAppVersionKey: _valueSnapshot(null),
              p.googleClientIdKey: _valueSnapshot(null),
              p.cloudFunctionsBaseURLKey: _valueSnapshot(null),
            },
          ),
        ),
      );

      await expectLater(
        viewModel.initialLoadComplete,
        throwsA(
          isA<ConfigMissingKeysFailure>().having(
            (failure) => failure.missingKeys,
            'missingKeys',
            [p.currentDAUCompKey, p.createLinkedTipperKey],
          ),
        ),
      );

      viewModel.dispose();
    },
  );

  test(
    'initial load reports a connection failure when no config arrives',
    () async {
      final viewModel = ConfigViewModel(
        db: mockDb,
        initialLoadTimeout: const Duration(milliseconds: 20),
      );

      await expectLater(
        viewModel.initialLoadComplete,
        throwsA(isA<ConfigConnectionFailure>()),
      );

      viewModel.dispose();
    },
  );

  test(
    'retryable startup read errors reconnect and recover on a later snapshot',
    () async {
      final viewModel = ConfigViewModel(
        db: mockDb,
        initialLoadTimeout: const Duration(seconds: 1),
        retryableStartupReconnectDelay: const Duration(milliseconds: 5),
        maxRetryableStartupReconnectAttempts: 2,
      );

      controller.addError(
        '[firebase_database/permission-denied] App Check token rejected by Play Integrity.',
      );

      await Future<void>.delayed(const Duration(milliseconds: 10));

      controller.add(
        _databaseEvent(
          _rootSnapshot(
            exists: true,
            value: <String, Object?>{
              p.currentDAUCompKey: 'comp-2026',
              p.createLinkedTipperKey: true,
            },
            children: <String, Object?>{
              p.currentDAUCompKey: _valueSnapshot('comp-2026'),
              p.createLinkedTipperKey: _valueSnapshot(true),
              p.minAppVersionKey: _valueSnapshot('1.2.3'),
              p.googleClientIdKey: _valueSnapshot('client-id'),
              p.cloudFunctionsBaseURLKey: _valueSnapshot(null),
            },
          ),
        ),
      );

      await viewModel.initialLoadComplete;

      expect(viewModel.activeDAUComp, 'comp-2026');
      expect(viewModel.createLinkedTipper, isTrue);

      viewModel.dispose();
    },
  );

  test(
    'App Check refusals that outlast the retries are a connection failure',
    () async {
      final viewModel = ConfigViewModel(
        db: mockDb,
        initialLoadTimeout: const Duration(seconds: 1),
        retryableStartupReconnectDelay: const Duration(milliseconds: 5),
        maxRetryableStartupReconnectAttempts: 1,
      );
      const String refusal =
          '[firebase_database/permission-denied] App Check token rejected.';

      controller.addError(refusal);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      controller.addError(refusal);

      await expectLater(
        viewModel.initialLoadComplete,
        throwsA(
          isA<ConfigConnectionFailure>().having(
            (failure) => failure.lastError,
            'lastError',
            refusal,
          ),
        ),
      );

      viewModel.dispose();
    },
  );

  test(
    'other startup errors are not reported as a connection failure',
    () async {
      final viewModel = ConfigViewModel(
        db: mockDb,
        initialLoadTimeout: const Duration(seconds: 1),
      );

      controller.addError(StateError('corrupt config'));

      await expectLater(
        viewModel.initialLoadComplete,
        throwsA(isA<StateError>()),
      );

      viewModel.dispose();
    },
  );

  test(
    'retryInitialLoad re-arms startup after a failed initial load',
    () async {
      final viewModel = ConfigViewModel(
        db: mockDb,
        initialLoadTimeout: const Duration(milliseconds: 20),
      );

      controller.add(
        _databaseEvent(
          _rootSnapshot(
            exists: true,
            value: <String, Object?>{},
            children: <String, Object?>{
              p.currentDAUCompKey: _valueSnapshot(null),
              p.createLinkedTipperKey: _valueSnapshot(null),
              p.minAppVersionKey: _valueSnapshot(null),
              p.googleClientIdKey: _valueSnapshot(null),
              p.cloudFunctionsBaseURLKey: _valueSnapshot(null),
            },
          ),
        ),
      );

      await expectLater(
        viewModel.initialLoadComplete,
        throwsA(isA<ConfigMissingKeysFailure>()),
      );

      await viewModel.retryInitialLoad();

      controller.add(
        _databaseEvent(
          _rootSnapshot(
            exists: true,
            value: <String, Object?>{
              p.currentDAUCompKey: 'comp-2026',
              p.createLinkedTipperKey: true,
            },
            children: <String, Object?>{
              p.currentDAUCompKey: _valueSnapshot('comp-2026'),
              p.createLinkedTipperKey: _valueSnapshot(true),
              p.minAppVersionKey: _valueSnapshot('1.2.3'),
              p.googleClientIdKey: _valueSnapshot('client-id'),
              p.cloudFunctionsBaseURLKey: _valueSnapshot(null),
            },
          ),
        ),
      );

      await viewModel.initialLoadComplete;

      expect(viewModel.activeDAUComp, 'comp-2026');
      expect(viewModel.createLinkedTipper, isTrue);
      expect(viewModel.bootstrapConfig, (
        activeCompKey: 'comp-2026',
        createLinkedTipper: true,
      ));

      viewModel.dispose();
    },
  );

  test('deleting the whole config node while the app runs clears the '
      'bootstrap config', () async {
    final viewModel = ConfigViewModel(
      db: mockDb,
      initialLoadTimeout: const Duration(seconds: 1),
    );
    controller.add(
      _databaseEvent(
        _rootSnapshot(
          exists: true,
          value: <String, Object?>{
            p.currentDAUCompKey: 'comp-2026',
            p.createLinkedTipperKey: true,
          },
          children: <String, Object?>{
            p.currentDAUCompKey: _valueSnapshot('comp-2026'),
            p.createLinkedTipperKey: _valueSnapshot(true),
          },
        ),
      ),
    );
    await viewModel.initialLoadComplete;
    expect(viewModel.bootstrapConfig, isNotNull);

    controller.add(
      _databaseEvent(
        _rootSnapshot(
          exists: false,
          value: <String, Object?>{},
          children: const <String, Object?>{},
        ),
      ),
    );
    await Future<void>.delayed(.zero);

    expect(viewModel.bootstrapConfig, isNull);
    viewModel.dispose();
  });

  test(
    'non-existent config snapshot leaves initial load pending and values unset',
    () async {
      final viewModel = ConfigViewModel(
        db: mockDb,
        initialLoadTimeout: const Duration(seconds: 5),
      );
      var notifications = 0;
      viewModel.addListener(() => notifications++);

      controller.add(
        _databaseEvent(
          _rootSnapshot(
            exists: false,
            value: <String, Object?>{},
            children: const <String, Object?>{},
          ),
        ),
      );

      await Future<void>.delayed(.zero);

      expect(viewModel.activeDAUComp, isNull);
      expect(viewModel.createLinkedTipper, isNull);
      expect(viewModel.bootstrapConfig, isNull);
      expect(notifications, 1);

      viewModel.dispose();
    },
  );
}

MockDatabaseEvent _databaseEvent(DataSnapshot snapshot) {
  final event = MockDatabaseEvent();
  when(() => event.snapshot).thenReturn(snapshot);
  return event;
}

MockDataSnapshot _rootSnapshot({
  required bool exists,
  required Object value,
  required Map<String, Object?> children,
}) {
  final snapshot = MockDataSnapshot();
  when(() => snapshot.exists).thenReturn(exists);
  when(() => snapshot.value).thenReturn(value);
  when(() => snapshot.child(any())).thenAnswer((invocation) {
    final key = invocation.positionalArguments.single as String;
    final child = children[key];
    return child is DataSnapshot ? child : _valueSnapshot(null);
  });
  return snapshot;
}

MockDataSnapshot _valueSnapshot(Object? value) {
  final snapshot = MockDataSnapshot();
  when(() => snapshot.value).thenReturn(value);
  return snapshot;
}
