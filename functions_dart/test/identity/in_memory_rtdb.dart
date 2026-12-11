import 'dart:convert';

import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:http/http.dart' as http;

/// An in-memory Realtime Database HTTP client for non-emulator unit tests.
///
/// Supports GET (with `etag`), PUT (with `if-match`), PATCH, and DELETE.
class InMemoryRtdbClient extends http.BaseClient {
  InMemoryRtdbClient({Map<String, Object?> initial = const <String, Object?>{}})
    : _root = _cloneMap(initial);

  Map<String, Object?> _root;

  /// Reads the current value at [path].
  Object? readAt(String path) => _clone(_get(_segments(path)));

  /// Replaces the value at [path].
  void writeAt(String path, Object? value) {
    _set(_segments(path), _clone(value));
  }

  /// Opens a [RestDatabase] backed by this in-memory store.
  RestDatabase openDatabase({
    http.Client Function(http.Client inner)? wrap,
    Duration requestTimeout = defaultRestRequestTimeout,
  }) {
    final client = wrap == null ? this : wrap(this);
    return RestDatabase(
      client: client,
      databaseUrl: 'https://in-memory.invalid',
      requestTimeout: requestTimeout,
    );
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final segments = _segments(request.url.path);
    final bodyText = request is http.Request ? request.body : '';
    final response = _handle(
      request.method,
      segments,
      request.headers,
      bodyText,
    );
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(response.body)),
      response.statusCode,
      headers: response.headers,
    );
  }

  http.Response _handle(
    String method,
    List<String> segments,
    Map<String, String> headers,
    String bodyText,
  ) {
    switch (method) {
      case 'GET':
        return _handleGet(segments);
      case 'PUT':
        return _handlePut(segments, headers, bodyText);
      case 'PATCH':
        return _handlePatch(segments, bodyText);
      case 'DELETE':
        writeAt('/${segments.join('/')}', null);
        return http.Response('null', 200);
      default:
        return http.Response('Method not allowed', 405);
    }
  }

  http.Response _handleGet(List<String> segments) {
    final current = _get(segments);
    return http.Response(
      jsonEncode(current),
      200,
      headers: <String, String>{'etag': _etagFor(current)},
    );
  }

  http.Response _handlePut(
    List<String> segments,
    Map<String, String> headers,
    String bodyText,
  ) {
    final ifMatch = headers['if-match'];
    final current = _get(segments);
    if (ifMatch != null && ifMatch != '*' && ifMatch != _etagFor(current)) {
      return http.Response('', 412);
    }
    final decoded = bodyText.isEmpty ? null : jsonDecode(bodyText);
    _set(segments, _clone(decoded));
    return http.Response(jsonEncode(_get(segments)), 200);
  }

  http.Response _handlePatch(List<String> segments, String bodyText) {
    final decoded = jsonDecode(bodyText);
    if (decoded is! Map) {
      return http.Response('Expected object', 400);
    }
    for (final entry in decoded.entries) {
      final rel = entry.key
          .toString()
          .split('/')
          .where((s) => s.isNotEmpty)
          .toList();
      _set(<String>[...segments, ...rel], _clone(entry.value));
    }
    return http.Response(bodyText, 200);
  }

  String _etagFor(Object? current) =>
      '${current.runtimeType}:${jsonEncode(current)}';

  List<String> _segments(String rawPath) {
    final trimmed = rawPath.endsWith('.json')
        ? rawPath.substring(0, rawPath.length - 5)
        : rawPath;
    return trimmed.split('/').where((s) => s.isNotEmpty).toList();
  }

  Object? _get(List<String> segments) {
    Object? cursor = _root;
    for (final segment in segments) {
      if (cursor is! Map) {
        return null;
      }
      cursor = cursor[segment];
    }
    return cursor;
  }

  void _set(List<String> segments, Object? value) {
    if (segments.isEmpty) {
      _root = value is Map ? _cloneMap(value) : <String, Object?>{};
      return;
    }
    if (value == null) {
      _deleteAt(segments);
      return;
    }
    var cursor = _root;
    for (var i = 0; i < segments.length - 1; i++) {
      final key = segments[i];
      final next = cursor[key];
      if (next is Map<String, Object?>) {
        cursor = next;
      } else {
        final created = <String, Object?>{};
        cursor[key] = created;
        cursor = created;
      }
    }
    cursor[segments.last] = value;
  }

  void _deleteAt(List<String> segments) {
    Object? cursor = _root;
    for (var i = 0; i < segments.length - 1; i++) {
      if (cursor is! Map) {
        return;
      }
      cursor = cursor[segments[i]];
    }
    if (cursor is Map) {
      cursor.remove(segments.last);
    }
  }
}

Map<String, Object?> _cloneMap(
  Map<Object?, Object?> source,
) => <String, Object?>{
  for (final entry in source.entries) entry.key.toString(): _clone(entry.value),
};

Object? _clone(Object? value) {
  if (value is Map) {
    return _cloneMap(value);
  }
  if (value is List) {
    return <Object?>[for (final item in value) _clone(item)];
  }
  return value;
}
