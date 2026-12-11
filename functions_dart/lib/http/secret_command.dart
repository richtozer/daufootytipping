/// The worker's HTTP command endpoints: POST requests from the project's own
/// TypeScript functions, each carrying a shared secret in a header. The
/// endpoints differ only in what they do once a request is let in.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_functions/errors.dart';
import 'package:firebase_functions/firebase_functions.dart'
    show Request, Response;

/// The headers of every JSON response, and of the worker's own JSON requests.
const Map<String, String> jsonHeaders = {
  'Content-Type': 'application/json; charset=utf-8',
};

/// An error response in the shape the TypeScript callers log.
Response commandErrorResponse(int statusCode, String status, String message) =>
    Response(
      statusCode,
      body: jsonEncode(<String, Object?>{
        'error': <String, Object?>{'status': status, 'message': message},
      }),
      headers: jsonHeaders,
    );

/// The request body as a JSON object. Anything else is the caller's mistake,
/// so it is an [InvalidArgumentError].
Future<Map<String, Object?>> readJsonObjectBody(Request request) async {
  final Object? decoded;
  try {
    final body = await request.readAsString();
    if (body.isEmpty) {
      throw InvalidArgumentError('Request body is required');
    }
    decoded = json.decode(body);
  } on FormatException {
    // Bytes that are not UTF-8, or text that is not JSON.
    throw InvalidArgumentError('Request body must be valid JSON');
  }
  if (decoded is! Map) {
    throw InvalidArgumentError('Request body must be a JSON object');
  }
  return Map<String, Object?>.from(decoded);
}

/// One command endpoint: the header its secret travels in, and the words its
/// messages and logs use.
class SecretCommandEndpoint {
  const SecretCommandEndpoint({
    required this.logName,
    required this.secretHeader,
    required this.secretLabel,
    required this.requestLabel,
  });

  /// The prefix of this endpoint's log lines, such as `backendScoringCommand`.
  final String logName;

  /// The header the secret is sent in. Matched in any case.
  final String secretHeader;

  /// Names the secret in the message for a server without one, such as
  /// `Backend scoring command`.
  final String secretLabel;

  /// Names the request in the message for a wrong secret, such as
  /// `backend scoring command`.
  final String requestLabel;

  /// Whether [headers] carry [expectedSecret], compared in constant time.
  bool isAuthorized(
    Map<String, String> headers, {
    required String expectedSecret,
  }) => _constantTimeEquals(_headerValue(headers), expectedSecret);

  /// Lets in a POST carrying [expectedSecret] and answers it with [run].
  ///
  /// The errors [run] throws become their HTTP statuses, with their messages.
  /// An [InternalError] or anything unexpected is logged and answered with a
  /// 500 that does not repeat its message, which can hold database detail.
  Future<Response> serve(
    Request request, {
    required String? expectedSecret,
    required Future<Response> Function() run,
  }) async {
    try {
      if (request.method.toUpperCase() != 'POST') {
        return commandErrorResponse(
          405,
          'METHOD_NOT_ALLOWED',
          'Method not allowed',
        );
      }
      if (expectedSecret == null) {
        log('$secretLabel secret is not configured');
        return commandErrorResponse(
          400,
          'FAILED_PRECONDITION',
          '$secretLabel secret is not configured',
        );
      }
      if (!isAuthorized(request.headers, expectedSecret: expectedSecret)) {
        log('request authorization failed');
        throw PermissionDeniedError('Unauthorized $requestLabel request');
      }
      return await run();
    } on Object catch (error, stackTrace) {
      return _errorResponse(error, stackTrace);
    }
  }

  /// Writes [message] to the function's log, under [logName].
  void log(String message) => stdout.writeln('[$logName] $message');

  Response _errorResponse(Object error, StackTrace stackTrace) {
    final (int statusCode, String status)? known = switch (error) {
      InvalidArgumentError() => (400, 'INVALID_ARGUMENT'),
      UnauthenticatedError() => (401, 'UNAUTHENTICATED'),
      PermissionDeniedError() => (403, 'PERMISSION_DENIED'),
      NotFoundError() => (404, 'NOT_FOUND'),
      AbortedError() => (503, 'UNAVAILABLE'),
      _ => null,
    };
    if (known == null) {
      log('unhandled error: $error\n$stackTrace');
      return commandErrorResponse(
        500,
        'INTERNAL',
        'An unexpected error occurred.',
      );
    }
    return commandErrorResponse(known.$1, known.$2, error.toString());
  }

  String? _headerValue(Map<String, String> headers) {
    final target = secretHeader.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == target) {
        return entry.value;
      }
    }
    return null;
  }
}

bool _constantTimeEquals(String? left, String right) {
  if (left == null) {
    return false;
  }
  var diff = left.length ^ right.length;
  final maxLength = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < maxLength; i++) {
    final leftUnit = i < left.length ? left.codeUnitAt(i) : 0;
    final rightUnit = i < right.length ? right.codeUnitAt(i) : 0;
    diff |= leftUnit ^ rightUnit;
  }
  return diff == 0;
}
