import 'package:daufootytipping/services/admin_function_endpoints.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parseURL accepts nested map values', () {
    expect(
      AdminFunctionEndpoints.parseURL({'value': 'https://example.com'}),
      'https://example.com',
    );
    expect(
      AdminFunctionEndpoints.parseURL({'.value': 'https://example.org'}),
      'https://example.org',
    );
    expect(
      AdminFunctionEndpoints.parseURL('  https://example.net  '),
      'https://example.net',
    );
    expect(AdminFunctionEndpoints.parseURL({'value': null}), isNull);
    expect(AdminFunctionEndpoints.parseURL('1.3.9'), isNull);
    expect(AdminFunctionEndpoints.parseURL({'value': '1.3.9'}), isNull);
  });

  test('resolveURL prefers override over config', () {
    expect(
      AdminFunctionEndpoints.resolveURL(
        configValue: 'https://example.com',
        overrideValue: 'http://localhost:9229',
      ),
      'http://localhost:9229',
    );
    expect(
      AdminFunctionEndpoints.resolveURL(
        configValue: 'https://example.com',
        overrideValue: '1.3.9',
      ),
      'https://example.com',
    );
    expect(
      AdminFunctionEndpoints.resolveURL(
        configValue: '1.3.9',
        overrideValue: null,
      ),
      isNull,
    );
  });

  test('defaultOverride uses emulator host', () {
    expect(
      AdminFunctionEndpoints.defaultOverride(
        useFirebaseEmulators: true,
        configuredFirebaseEmulatorHost: 'localhost',
        isDebugMode: true,
        isWeb: false,
        targetPlatform: TargetPlatform.iOS,
      ),
      'http://localhost:9229/dau-footy-tipping-f8a42/asia-southeast1',
    );
    expect(
      AdminFunctionEndpoints.defaultOverride(
        useFirebaseEmulators: true,
        configuredFirebaseEmulatorHost: '',
        isDebugMode: true,
        isWeb: false,
        targetPlatform: TargetPlatform.android,
      ),
      'http://10.0.2.2:9229/dau-footy-tipping-f8a42/asia-southeast1',
    );
    expect(
      AdminFunctionEndpoints.defaultOverride(
        useFirebaseEmulators: false,
        configuredFirebaseEmulatorHost: 'localhost',
        isDebugMode: true,
        isWeb: false,
        targetPlatform: TargetPlatform.iOS,
      ),
      isNull,
    );
  });

  test('each address follows its own provider, under a usable override', () {
    final endpoints = AdminFunctionEndpoints(
      baseURLOverride: 'not-a-url',
      baseURLProvider: () => 'https://base.example.com',
      rescoreURLProvider: () => 'https://rescore.example.com',
      checkFixtureUrlURLProvider: () => 'https://check.example.com',
    );

    expect(endpoints.baseURL, 'https://base.example.com');
    expect(endpoints.rescoreURL, 'https://rescore.example.com');
    expect(endpoints.checkFixtureUrlURL, 'https://check.example.com');

    final overridden = AdminFunctionEndpoints(
      baseURLOverride: 'http://localhost:9229/p/r',
      baseURLProvider: () => 'https://base.example.com',
      rescoreURLProvider: () => 'https://rescore.example.com',
      checkFixtureUrlURLProvider: () => 'https://check.example.com',
    );
    expect(overridden.baseURL, 'http://localhost:9229/p/r');
    expect(overridden.rescoreURL, 'http://localhost:9229/p/r');
    expect(overridden.checkFixtureUrlURL, 'http://localhost:9229/p/r');
  });

  test(
    'each loader fetches its own address and keeps it only when usable',
    () async {
      final endpoints = AdminFunctionEndpoints(
        baseURLOverride: 'not-a-url',
        rescoreURLLoader: () async => ' https://rescore.example.com ',
        checkFixtureUrlURLLoader: () async => 'https://check.example.com',
      );

      expect(await endpoints.loadRescoreURL(), 'https://rescore.example.com');
      expect(
        await endpoints.loadCheckFixtureUrlURL(),
        'https://check.example.com',
      );

      final unusable = AdminFunctionEndpoints(
        baseURLOverride: 'not-a-url',
        rescoreURLLoader: () async => 'ftp://rescore.example.com',
        checkFixtureUrlURLLoader: () async => 'null',
      );
      expect(await unusable.loadRescoreURL(), isNull);
      expect(await unusable.loadCheckFixtureUrlURL(), isNull);
      expect(
        await AdminFunctionEndpoints(baseURLOverride: '').loadRescoreURL(),
        isNull,
      );
    },
  );

  test('with no override given, the default override is used', () {
    expect(
      AdminFunctionEndpoints().baseURLOverride,
      AdminFunctionEndpoints.defaultOverride(),
    );
    expect(
      AdminFunctionEndpoints(baseURLOverride: 'https://x.example.com')
          .baseURLOverride,
      'https://x.example.com',
    );
  });
}
