import 'dart:convert';

import 'package:dart_functions/errors.dart';
import 'package:dart_functions/http/secret_command.dart';
import 'package:firebase_functions/firebase_functions.dart'
    show Request, Response;
import 'package:test/test.dart';

const SecretCommandEndpoint _endpoint = SecretCommandEndpoint(
  logName: 'testCommand',
  secretHeader: 'x-test-secret',
  secretLabel: 'Test command',
  requestLabel: 'test command',
);

Request _request({
  String method = 'POST',
  Map<String, String> headers = const {'X-Test-Secret': 'secret'},
  String body = '{}',
}) => Request(
  method,
  Uri.parse('http://localhost/'),
  headers: headers,
  body: body,
);

Future<Response> _serve(
  Request request, {
  String? expectedSecret = 'secret',
  Future<Response> Function()? run,
}) => _endpoint.serve(
  request,
  expectedSecret: expectedSecret,
  run: run ?? () async => Response.ok('ran'),
);

Future<(int, String, String)> _error(Response response) async {
  final body = jsonDecode(await response.readAsString()) as Map;
  final error = body['error'] as Map;
  return (
    response.statusCode,
    error['status'] as String,
    error['message'] as String,
  );
}

void main() {
  group('SecretCommandEndpoint.serve', () {
    test('runs a POST that carries the secret', () async {
      final response = await _serve(_request());

      expect(response.statusCode, 200);
      expect(await response.readAsString(), 'ran');
    });

    test('refuses other methods without running', () async {
      var ran = false;
      final response = await _serve(
        _request(method: 'GET'),
        run: () async {
          ran = true;
          return Response.ok('ran');
        },
      );

      expect(await _error(response), (
        405,
        'METHOD_NOT_ALLOWED',
        'Method not allowed',
      ));
      expect(ran, isFalse);
    });

    test('says so when the server has no secret', () async {
      final response = await _serve(_request(), expectedSecret: null);

      expect(await _error(response), (
        400,
        'FAILED_PRECONDITION',
        'Test command secret is not configured',
      ));
    });

    test('refuses a missing or wrong secret without running', () async {
      for (final headers in [
        const <String, String>{},
        const {'x-test-secret': 'wrong'},
      ]) {
        var ran = false;
        final response = await _serve(
          _request(headers: headers),
          run: () async {
            ran = true;
            return Response.ok('ran');
          },
        );

        final (status, code, message) = await _error(response);
        expect((status, code), (403, 'PERMISSION_DENIED'));
        expect(message, contains('Unauthorized test command request'));
        expect(ran, isFalse);
      }
    });

    test('answers each known error with its status', () async {
      final cases = <Object, (int, String)>{
        InvalidArgumentError('bad'): (400, 'INVALID_ARGUMENT'),
        UnauthenticatedError('who'): (401, 'UNAUTHENTICATED'),
        PermissionDeniedError('no'): (403, 'PERMISSION_DENIED'),
        NotFoundError('gone'): (404, 'NOT_FOUND'),
        AbortedError('busy'): (503, 'UNAVAILABLE'),
      };
      for (final MapEntry(key: error, value: expected) in cases.entries) {
        final response = await _serve(_request(), run: () async => throw error);

        final (status, code, message) = await _error(response);
        expect((status, code), expected, reason: '$error');
        expect(message, error.toString());
      }
    });

    test('hides the message of an internal or unexpected error', () async {
      for (final error in [
        InternalError('RTDB REST get failed for /secret/path'),
        StateError('internal detail'),
      ]) {
        final response = await _serve(_request(), run: () async => throw error);

        expect(await _error(response), (
          500,
          'INTERNAL',
          'An unexpected error occurred.',
        ), reason: '$error');
        expect(response.headers['content-type'], jsonHeaders['Content-Type']);
      }
    });
  });

  group('readJsonObjectBody', () {
    test('returns the object', () async {
      expect(await readJsonObjectBody(_request(body: '{"a": 1}')), {'a': 1});
    });

    test('rejects an empty body, bad JSON and a non-object', () async {
      final cases = <String, String>{
        '': 'Request body is required',
        '{not json': 'Request body must be valid JSON',
        '[1, 2]': 'Request body must be a JSON object',
      };
      for (final MapEntry(key: body, value: message) in cases.entries) {
        await expectLater(
          readJsonObjectBody(_request(body: body)),
          throwsA(
            isA<InvalidArgumentError>().having(
              (error) => error.toString(),
              'message',
              contains(message),
            ),
          ),
          reason: body,
        );
      }
    });

    test('rejects bytes that are not UTF-8', () async {
      final request = Request(
        'POST',
        Uri.parse('http://localhost/'),
        body: <int>[0x7b, 0xff, 0xfe, 0x7d],
      );

      await expectLater(
        readJsonObjectBody(request),
        throwsA(isA<InvalidArgumentError>()),
      );
    });
  });
}
