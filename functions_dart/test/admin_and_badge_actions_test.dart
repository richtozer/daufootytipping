import 'dart:convert';

import 'package:dart_functions/admin_actions.dart';
import 'package:dart_functions/app_badge_counts.dart';
import 'package:dart_functions/errors.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:firebase_dart/database.dart';
import 'package:firebase_functions/firebase_functions.dart' show Request;
import 'package:http/http.dart' as http;
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _FakeSnapshot extends Fake implements DataSnapshot {
  _FakeSnapshot(this.value);

  @override
  final Object? value;
}

class _FakeReference extends Fake implements RestDatabaseReference {
  _FakeReference(this.path, this._values, this.removedPaths);

  final String path;
  final Map<String, Object?> _values;
  final List<String> removedPaths;

  @override
  RestDatabaseReference child(String childPath) {
    final prefix = path.endsWith('/') ? path : '$path/';
    return _FakeReference('$prefix$childPath', _values, removedPaths);
  }

  @override
  Future<DataSnapshot> once() async => _FakeSnapshot(_values[path]);

  @override
  Future<void> remove() async {
    removedPaths.add(path);
  }
}

class _FakeDatabase extends Fake implements RestDatabase {
  _FakeDatabase(this._values);

  final Map<String, Object?> _values;
  final List<String> removedPaths = <String>[];

  @override
  RestDatabaseReference ref(String path) =>
      _FakeReference(path, _values, removedPaths);
}

Request _badgeRequest(Map<String, Object?> body) => Request(
  'POST',
  Uri.parse('http://localhost/app-badge-count'),
  headers: const {'x-app-badge-secret': 'badge-secret'},
  body: jsonEncode(body),
);

void main() {
  group('handleAppBadgeCountRequest', () {
    const env = {'APP_BADGE_COMMAND_SECRET': 'badge-secret'};
    final now = DateTime.utc(2026, 8, 4, 12);

    test('rejects missing compKey and invalid tipperIds', () async {
      final db = _FakeDatabase(const {});

      final missingCompResponse = await handleAppBadgeCountRequest(
        _badgeRequest({'compKey': '   '}),
        () async => db,
        environment: env,
        now: now,
      );
      expect(missingCompResponse.statusCode, 400);

      final nonListResponse = await handleAppBadgeCountRequest(
        _badgeRequest({'compKey': 'comp2026', 'tipperIds': 'tipper-1'}),
        () async => db,
        environment: env,
        now: now,
      );
      expect(nonListResponse.statusCode, 400);

      final emptyIdResponse = await handleAppBadgeCountRequest(
        _badgeRequest({
          'compKey': 'comp2026',
          'tipperIds': ['tipper-1', ''],
        }),
        () async => db,
        environment: env,
        now: now,
      );
      expect(emptyIdResponse.statusCode, 400);
    });

    test('returns calculated counts for requested tippers', () async {
      final db = _FakeDatabase({
        '/AllDAUComps/comp2026': {
          'name': 'Comp 2026',
          'aflFixtureJsonURL': 'https://afl.example.com',
          'nrlFixtureJsonURL': 'https://nrl.example.com',
          'combinedRounds2': [
            {
              'roundStartDate': '2026-08-03T12:00:00Z',
              'roundEndDate': '2026-08-06T12:00:00Z',
            },
          ],
        },
        '/DAUCompsGames/comp2026': {
          'nrl-01-001': {
            'DateUtc': '2026-08-04T14:00:00Z',
            'HomeTeam': 'Broncos',
            'AwayTeam': 'Roosters',
            'RoundNumber': 1,
            'MatchNumber': 1,
            'Location': 'Suncorp',
          },
          'nrl-01-002': {
            'DateUtc': '2026-08-05T14:00:00Z',
            'HomeTeam': 'Storm',
            'AwayTeam': 'Eels',
            'RoundNumber': 1,
            'MatchNumber': 2,
            'Location': 'AAMI',
          },
        },
        '/Teams': {
          'nrl-broncos': {'name': 'Broncos', 'league': 'nrl'},
          'nrl-roosters': {'name': 'Roosters', 'league': 'nrl'},
          'nrl-storm': {'name': 'Storm', 'league': 'nrl'},
          'nrl-eels': {'name': 'Eels', 'league': 'nrl'},
        },
        '/AllTippers': {
          'tipper-paid': {
            'authuid': 'auth-paid',
            'email': 'paid@example.com',
            'name': 'Paid',
            'tipperRole': 'tipper',
            'compsParticipatedIn': ['comp2026'],
          },
        },
        '/TipperPrivate': const {},
        '/AllTips/comp2026': {
          'tipper-paid': {'nrl-01-001': <String, Object?>{}},
        },
      });

      final response = await handleAppBadgeCountRequest(
        _badgeRequest({
          'compKey': 'comp2026',
          'tipperIds': ['tipper-paid', 'tipper-missing'],
        }),
        () async => db,
        environment: env,
        now: now,
      );

      expect(response.statusCode, 200);
      final decoded =
          jsonDecode(await response.readAsString()) as Map<String, Object?>;
      expect(decoded['compKey'], 'comp2026');
      expect(decoded['calculatedAt'], now.toIso8601String());
      expect(decoded['counts'], {'tipper-paid': 1, 'tipper-missing': 0});
    });
  });

  group('deleteStaleTokens', () {
    test('removes only tokens older than 30 days', () async {
      final now = DateTime.utc(2026, 8, 4, 12);
      final db = _FakeDatabase({
        '/AllTippersTokens': {
          'user-1': {
            'stale-token': '2026-06-01T00:00:00Z',
            'fresh-token': '2026-07-20T00:00:00Z',
            'bad-date': 'not-a-timestamp',
            '': '2026-01-01T00:00:00Z',
          },
          '': {'ignored': '2026-01-01T00:00:00Z'},
          'not-a-map': 'bad',
        },
      });

      await deleteStaleTokens(db, now: now);

      expect(db.removedPaths, ['/AllTippersTokens/user-1/stale-token']);
    });
  });

  group('triggerBackendScoringAdminRescore', () {
    final now = DateTime.utc(2026, 8, 4, 12);

    test('requires configured URL and secret', () async {
      await expectLater(
        triggerBackendScoringAdminRescore(
          compKey: 'comp2026',
          now: now,
          environment: const {},
        ),
        throwsA(isA<InternalError>()),
      );

      await expectLater(
        triggerBackendScoringAdminRescore(
          compKey: 'comp2026',
          now: now,
          environment: const {
            'BACKEND_SCORING_COMMAND_URL': 'https://scoring.example.com',
          },
        ),
        throwsA(isA<InternalError>()),
      );
    });

    test('posts adminRescore command and throws on non-200', () async {
      Uri? postedUri;
      Map<String, String>? postedHeaders;
      Object? postedBody;

      await triggerBackendScoringAdminRescore(
        compKey: 'comp2026',
        now: now,
        environment: const {
          'BACKEND_SCORING_COMMAND_URL': 'https://scoring.example.com',
          'BACKEND_SCORING_COMMAND_SECRET': 'secret-123',
        },
        post: (url, {headers, body}) async {
          postedUri = url;
          postedHeaders = headers;
          postedBody = body;
          return http.Response('{"ok":true}', 200);
        },
      );

      expect(postedUri, Uri.parse('https://scoring.example.com'));
      expect(
        postedHeaders?[backendScoringCommandRequests.secretHeader],
        'secret-123',
      );
      final decoded = jsonDecode(postedBody as String) as Map<String, Object?>;
      final command = decoded['command'] as Map<String, Object?>;
      expect(command['commandType'], 'adminRescore');
      expect(command['compKey'], 'comp2026');

      await expectLater(
        triggerBackendScoringAdminRescore(
          compKey: 'comp2026',
          now: now,
          environment: const {
            'BACKEND_SCORING_COMMAND_URL': 'https://scoring.example.com',
            'BACKEND_SCORING_COMMAND_SECRET': 'secret-123',
          },
          post: (url, {headers, body}) async => http.Response('fail', 500),
        ),
        throwsA(isA<InternalError>()),
      );
    });
  });
}
