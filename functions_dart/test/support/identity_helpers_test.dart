import 'package:dart_functions/identity/keys.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:test/test.dart';

import 'identity_helpers.dart';
import 'mock_firebase_auth.dart';

void main() {
  group('IdentitySeed.tipper', () {
    test('populates public, private, and index entries with defaults', () {
      final seed = IdentitySeed()
        ..tipper(
          't1',
          name: 'Pat',
          identity: const SeedIdentity(
            authuid: 'uid-1',
            logon: 'pat@example.com',
            email: 'pat.contact@example.com',
          ),
          flags: const SeedFlags(indexAccount: true),
          extras: const SeedExtras(
            placeholder: 'old-placeholder',
            photoUrl: 'https://example.test/pat.png',
            comps: <String>['c1', 'c2'],
          ),
        );

      expect(seed.data['AppConfig'], <String, Object?>{
        'createLinkedTipper': true,
      });
      expect(rowAt(seed.data, 'AllTippers', 't1'), <String, Object?>{
        'name': 'Pat',
        'photoURL': 'https://example.test/pat.png',
        'compsParticipatedIn': <String>['c1', 'c2'],
      });
      expect(rowAt(seed.data, 'TipperPrivate', 't1'), <String, Object?>{
        'authuid': 'uid-1',
        'logon': 'pat@example.com',
        'email': 'pat.contact@example.com',
        'tipperRole': 'tipper',
        'isAnonymous': false,
        'acctCreatedUTC': '2025-02-01 03:04:05.000Z',
      });
      expect(seed.data['AliasIndex'], <String, Object?>{
        aliasIndexKey('Pat'): 't1',
      });
      expect(seed.data['LogonIndex'], <String, Object?>{
        logonIndexKey('pat@example.com'): 't1',
      });
      expect(seed.data['AuthIndex'], <String, Object?>{'uid-1': 't1'});
      expect(seed.data['Placeholders'], <String, Object?>{
        't1': 'old-placeholder',
      });
    });

    test('respects opt-out flags and omitted optional fields', () {
      final seed = IdentitySeed()
        ..tipper(
          'tPublicOnly',
          name: 'Half',
          identity: const SeedIdentity(logon: 'half@example.com'),
          flags: const SeedFlags(hasPrivate: false, claimAlias: false),
        )
        ..tipper(
          'tPrivateOnly',
          name: 'Ghost',
          identity: const SeedIdentity(
            authuid: 'uid-2',
            logon: 'ghost@example.com',
          ),
          flags: const SeedFlags(
            hasPublic: false,
            claimLogon: false,
            indexAccount: false,
          ),
        );

      expect(seed.data['AllTippers'], <String, Object?>{
        'tPublicOnly': <String, Object?>{'name': 'Half'},
      });
      expect(
        (seed.data['TipperPrivate'] as Map).containsKey('tPublicOnly'),
        false,
      );
      expect(
        rowAt(seed.data, 'TipperPrivate', 'tPrivateOnly'),
        <String, Object?>{
          'authuid': 'uid-2',
          'logon': 'ghost@example.com',
          'tipperRole': 'tipper',
          'isAnonymous': false,
          'acctCreatedUTC': '2025-02-01 03:04:05.000Z',
        },
      );
      expect(seed.data['AliasIndex'], <String, Object?>{
        aliasIndexKey('Ghost'): 'tPrivateOnly',
      });
      expect(seed.data['LogonIndex'], isNull);
      expect(seed.data['AuthIndex'], isNull);
      expect(seed.data['Placeholders'], isNull);
    });
  });

  group('mintIdToken', () {
    test('mints a verifiable ID token with default claims', () async {
      final token = mintIdToken();
      final decoded = JWT.decode(token);
      final payload = Map<String, Object?>.from(decoded.payload as Map);

      expect(decoded.header?['kid'], mockCertKid);
      expect(payload['iss'], 'https://securetoken.google.com/$mockProjectId');
      expect(payload['aud'], mockProjectId);
      expect(payload['uid'], 'test-uid');
      expect(payload['sub'], 'test-uid');
      expect(payload['iat'], isA<int>());
      expect(payload['auth_time'], isA<int>());
      expect(payload['exp'], (payload['iat'] as int) + 3600);
      expect(payload.containsKey('email'), false);
      expect(payload.containsKey('email_verified'), false);
      expect((payload['firebase'] as Map)['sign_in_provider'], 'password');

      final app = createMockFirebaseApp();
      final verified = await app.auth().verifyIdToken(token);
      expect(verified.uid, 'test-uid');
    });

    test('applies email, provider, and timing/project overrides', () {
      final token = mintIdToken(
        uid: 'uid-99',
        email: 'pat@example.com',
        emailVerified: false,
        provider: 'google.com',
        overrides: (
          exp: 2000000000,
          iat: 1999990000,
          projectId: 'other-project',
        ),
      );
      final payload = JWT.decode(token).payload as Map<String, dynamic>;

      expect(payload['iss'], 'https://securetoken.google.com/other-project');
      expect(payload['aud'], 'other-project');
      expect(payload['uid'], 'uid-99');
      expect(payload['sub'], 'uid-99');
      expect(payload['email'], 'pat@example.com');
      expect(payload['email_verified'], false);
      expect(payload['exp'], 2000000000);
      expect(payload['iat'], isA<int>());
      expect((payload['firebase'] as Map)['sign_in_provider'], 'google.com');
    });
  });
}
