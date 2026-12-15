import 'package:cloud_functions/cloud_functions.dart';
import 'package:dau_shared/constants/function_endpoints.dart';
import 'package:daufootytipping/services/admin_comp_functions.dart';
import 'package:daufootytipping/services/admin_function_endpoints.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockHttpsCallable extends Mock implements HttpsCallable {}

class _MockHttpsCallableResult extends Mock
    implements HttpsCallableResult<Object?> {}

void main() {
  group('AdminCompFunctions', () {
    test('deployedAdminCallableURL returns normalized URL string', () {
      const configuredUrl =
          'https://admin-scoring-rescore-example.as.a.run.app';
      expect(
        AdminCompFunctions.deployedAdminCallableURL(configuredUrl),
        configuredUrl,
      );
    });

    test('cloudFunctionFixtureDownloadMessage handles response shapes', () {
      expect(
        AdminCompFunctions.cloudFunctionFixtureDownloadMessage({
          'success': true,
          'message': 'Downloaded fixtures',
        }),
        'Downloaded fixtures',
      );
      expect(
        AdminCompFunctions.cloudFunctionFixtureDownloadMessage({
          'success': true,
          'message': '',
        }),
        'Successfully updated fixtures via Cloud Function',
      );
      expect(
        AdminCompFunctions.cloudFunctionFixtureDownloadMessage({
          'success': true,
        }),
        'Successfully updated fixtures via Cloud Function',
      );
      expect(
        AdminCompFunctions.cloudFunctionFixtureDownloadMessage(null),
        'Successfully updated fixtures via Cloud Function',
      );
    });

    test('rescore loads URL when not cached and throws when missing', () async {
      var loadCount = 0;
      final functions = AdminCompFunctions(
        AdminFunctionEndpoints(
          baseURLOverride: 'not-a-url',
          rescoreURLProvider: () => null,
          rescoreURLLoader: () async {
            loadCount += 1;
            return 'not-a-url';
          },
        ),
      );

      await expectLater(functions.rescore('comp-2026'), throwsStateError);
      expect(loadCount, 1);
    });

    test('rescore calls endpoint with compKey and returns message', () async {
      final callable = _MockHttpsCallable();
      final result = _MockHttpsCallableResult();
      when(() => result.data).thenReturn({'message': 'Rescored comp-2026'});
      when(
        () => callable.call<Object?>(<String, Object?>{'compKey': 'comp-2026'}),
      ).thenAnswer((_) async => result);

      String? calledFunction;
      String? calledUrl;
      Duration? calledTimeout;
      final functions = AdminCompFunctions(
        AdminFunctionEndpoints(
          baseURLOverride: 'not-a-url',
          rescoreURLProvider: () => 'https://rescore.example.com',
        ),
        callableFactory:
            (functionName, {required configuredURL, required timeout}) {
              calledFunction = functionName;
              calledUrl = configuredURL;
              calledTimeout = timeout;
              return callable;
            },
      );

      final message = await functions.rescore('comp-2026');
      expect(message, 'Rescored comp-2026');
      expect(calledFunction, adminScoringRescoreEndpoint);
      expect(calledUrl, 'https://rescore.example.com');
      expect(calledTimeout, const Duration(minutes: 6));
    });

    test('downloadFixtures throws before onStarted when URL missing', () async {
      var started = false;
      final functions = AdminCompFunctions(
        AdminFunctionEndpoints(
          baseURLOverride: 'not-a-url',
          baseURLProvider: () => null,
        ),
      );

      await expectLater(
        functions.downloadFixtures(
          'comp-2026',
          onStarted: () => started = true,
        ),
        throwsStateError,
      );
      expect(started, isFalse);
    });

    test(
      'downloadFixtures calls onStarted and returns server message',
      () async {
        final callable = _MockHttpsCallable();
        final result = _MockHttpsCallableResult();
        when(() => result.data).thenReturn({'message': 'Fixtures updated'});
        when(
          () =>
              callable.call<Object?>(<String, Object?>{'compKey': 'comp-2026'}),
        ).thenAnswer((_) async => result);

        var started = false;
        String? calledFunction;
        Duration? calledTimeout;
        final functions = AdminCompFunctions(
          AdminFunctionEndpoints(
            baseURLOverride: 'not-a-url',
            baseURLProvider: () => 'https://fixture.example.com',
          ),
          callableFactory:
              (functionName, {required configuredURL, required timeout}) {
                calledFunction = functionName;
                calledTimeout = timeout;
                return callable;
              },
        );

        final message = await functions.downloadFixtures(
          'comp-2026',
          onStarted: () => started = true,
        );
        expect(started, isTrue);
        expect(message, 'Fixtures updated');
        expect(calledFunction, adminFixtureDownloadEndpoint);
        expect(calledTimeout, const Duration(minutes: 2));
      },
    );

    test('checkFixtureUrlActive throws when URL is not configured', () async {
      var loadCount = 0;
      final functions = AdminCompFunctions(
        AdminFunctionEndpoints(
          baseURLOverride: 'not-a-url',
          checkFixtureUrlURLProvider: () => null,
          checkFixtureUrlURLLoader: () async {
            loadCount += 1;
            return null;
          },
        ),
      );

      await expectLater(
        functions.checkFixtureUrlActive(Uri.parse('https://example.com/afl')),
        throwsStateError,
      );
      expect(loadCount, 1);
    });

    test(
      'checkFixtureUrlActive returns boolean active flag and rejects bad shape',
      () async {
        final callable = _MockHttpsCallable();
        final result = _MockHttpsCallableResult();
        final uri = Uri.parse('https://example.com/afl');
        when(
          () =>
              callable.call<Object?>(<String, Object?>{'url': uri.toString()}),
        ).thenAnswer((_) async => result);

        final functions = AdminCompFunctions(
          AdminFunctionEndpoints(
            baseURLOverride: 'not-a-url',
            checkFixtureUrlURLProvider: () => 'https://check.example.com',
          ),
          callableFactory: (_, {required configuredURL, required timeout}) =>
              callable,
        );

        when(() => result.data).thenReturn({'active': true});
        expect(await functions.checkFixtureUrlActive(uri), isTrue);

        when(() => result.data).thenReturn({'active': false});
        expect(await functions.checkFixtureUrlActive(uri), isFalse);

        when(() => result.data).thenReturn({'status': 'ok'});
        await expectLater(
          functions.checkFixtureUrlActive(uri),
          throwsStateError,
        );
      },
    );
  });
}
