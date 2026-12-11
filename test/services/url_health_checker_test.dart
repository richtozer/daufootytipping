import 'package:test/test.dart';

import 'package:daufootytipping/services/url_health_checker.dart';

void main() {
  group('UrlHealthChecker', () {
    test('returns true when remote checker returns true', () async {
      final checker = UrlHealthChecker(remoteChecker: (_) async => true);
      final uri = Uri.parse('https://example.com');

      expect(await checker.isActive(uri), isTrue);
    });

    test('returns false when remote checker returns false', () async {
      final checker = UrlHealthChecker(remoteChecker: (_) async => false);
      final uri = Uri.parse('https://example.com');

      expect(await checker.isActive(uri), isFalse);
    });

    test('propagates errors from the remote checker', () async {
      final checker = UrlHealthChecker(
        remoteChecker: (_) async => throw Exception('cloud function down'),
      );
      final uri = Uri.parse('https://example.com');

      await expectLater(checker.isActive(uri), throwsException);
    });

    test(
      'accepts an unchanged URL without invoking the remote checker',
      () async {
        var calls = 0;
        final checker = UrlHealthChecker(
          remoteChecker: (_) async {
            calls += 1;
            return true;
          },
        );
        final uri = Uri.parse('https://example.com');

        expect(await checker.isActiveIfChanged(uri, previousUri: uri), isTrue);
        expect(calls, 0);
      },
    );

    test('checks a changed URL via the remote checker', () async {
      Uri? checkedUri;
      final checker = UrlHealthChecker(
        remoteChecker: (uri) async {
          checkedUri = uri;
          return true;
        },
      );
      final previousUri = Uri.parse('https://example.com/old');
      final uri = Uri.parse('https://example.com/new');

      expect(
        await checker.isActiveIfChanged(uri, previousUri: previousUri),
        isTrue,
      );
      expect(checkedUri, uri);
    });
  });
}
