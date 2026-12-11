import 'package:dart_functions/identity/faults.dart';
import 'package:dart_functions/identity/link_or_create.dart';
import 'package:dart_functions/identity/tipper_lease.dart';
import 'package:dart_functions/identity/tipper_shapes.dart';
import 'package:dart_functions/identity/unlink_account.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/dau_shared.dart';
import 'package:test/test.dart';

import '../support/emulator.dart';
import '../support/identity_helpers.dart';
import '../support/identity_invariants.dart';

const int _t0 = 1700000000000;
const String _uidA = 'uidA00000000000000000000001';
const String _uidB = 'uidB00000000000000000000002';
const String _uidNew = 'uidN00000000000000000000009';
const String _uidOther = 'uidX00000000000000000000008';

void main() {
  final skip = emulatorSkipReason;

  group('unlinkMyAccount', () {
    late final RestDatabase db = openEmulatorDatabase();

    /// Pat (t1, uidA) and Sam (t2, uidB), both linked, with a tip and a token on
    /// Pat's record: the things that must survive being unlinked.
    IdentitySeed baseline() {
      final seed = IdentitySeed()
        ..tipper(
          't1',
          name: 'Pat',
          identity: const SeedIdentity(
            authuid: _uidA,
            logon: 'pat@example.com',
            email: 'pat@example.com',
          ),
          flags: const SeedFlags(indexAccount: true),
          extras: const SeedExtras(
            photoUrl: 'https://example.test/pat.png',
            comps: <String>['c1'],
          ),
        )
        ..tipper(
          't2',
          name: 'Sam',
          identity: const SeedIdentity(
            authuid: _uidB,
            logon: 'sam@example.com',
            email: 'sam@example.com',
          ),
          flags: const SeedFlags(indexAccount: true),
        );
      seed.data['AllTips'] = <String, Object?>{
        'c1': <String, Object?>{
          't1': <String, Object?>{
            'g1': <String, Object?>{'r': 'a', 't': 1},
          },
        },
      };
      seed.data['AllTippersTokens'] = <String, Object?>{
        't1': <String, Object?>{'tokenA': '2026-03-01T00:00:00.000'},
      };
      return seed;
    }

    Future<void> seed([IdentitySeed? seed]) async {
      await clearEmulatorDatabase(db);
      await db.ref('/').set((seed ?? baseline()).data);
    }

    setUp(seed);

    Future<UnlinkMyAccountResult> unlink(
      String uid, {
      Checkpoint? checkpoint,
      int at = _t0,
    }) => unlinkMyAccount(
      database: db,
      caller: callerToken(uid, 'x@example.com'),
      admission: admissionFor(),
      nowMs: () => at,
      checkpoint: checkpoint,
    );

    Future<LinkOrCreateTipperResult> signUp(String uid, String email) =>
        linkOrCreateTipper(
          database: db,
          caller: callerToken(uid, email),
          request: const LinkOrCreateTipperRequest(),
          admission: admissionFor(),
          nowMs: () => _t0,
        );

    test(
      'detaches the account and anonymises the record, keeping its tips, tokens and competitions',
      () async {
        final result = await unlink(_uidA);
        expect(result.unlinked, true);

        final root = await readRoot(db);
        expect((root['AuthIndex'] as Map).containsKey(_uidA), false);
        expect(
          (root['AuthIndex'] as Map)[_uidB],
          't2',
          reason: 'Sam is untouched',
        );

        final private = rowAt(root, 'TipperPrivate', 't1');
        expect(
          private.containsKey('authuid'),
          false,
          reason:
              'removed, not blanked: only a missing authuid is free to link',
        );
        expect(private.containsKey('email'), false);
        expect(private.containsKey('logon'), false);
        expect(
          private['accountDeletedUTC'],
          stampOf(_t0),
          reason: 'the administrators are told when',
        );
        expect(private['tipperRole'], 'tipper');
        expect(private['acctCreatedUTC'], '2025-02-01 03:04:05.000Z');

        final public = rowAt(root, 'AllTippers', 't1');
        expect(public['name'], deletedTipperName);
        expect(public.containsKey('photoURL'), false);
        expect(public.containsKey('email'), false);
        expect(public.containsKey('logon'), false);
        expect(public['compsParticipatedIn'], ['c1'], reason: 'standing stays');

        expect(
          (root['AliasIndex'] as Map).containsKey('pat'),
          false,
          reason: 'the name is free again',
        );
        expect(
          (root['LogonIndex'] as Map).values,
          isNot(contains('t1')),
          reason: 'the login is free again',
        );
        expect(
          (root['LogonIndex'] as Map).values,
          contains('t2'),
          reason: 'Sam keeps his',
        );
        expect(((root['AllTips'] as Map)['c1'] as Map)['t1'], isNotNull);
        expect((root['AllTippersTokens'] as Map)['t1'], isNotNull);

        expect(rowAt(root, 'TipperPrivate', 't2')['authuid'], _uidB);
        expect(rowAt(root, 'TipperPrivate', 't2')['logon'], 'sam@example.com');
        expect(rowAt(root, 'AllTippers', 't2')['name'], 'Sam');
        expectIdentityConsistent(root);
      },
      skip: skip,
    );

    test(
      'signing up again with the same email makes a new tipper; the old record stays anonymous',
      () async {
        await unlink(_uidA);

        final result = await linkOrCreateTipper(
          database: db,
          caller: callerToken(_uidNew, 'pat@example.com'),
          request: const LinkOrCreateTipperRequest(alias: 'Pat'),
          admission: admissionFor(),
          nowMs: () => _t0,
        );
        expect(result.outcome, LinkOutcome.created);
        final id = result.tipperId ?? fail('a created record has an id');
        expect(id, isNot('t1'));

        final root = await readRoot(db);
        expect((root['AuthIndex'] as Map)[_uidNew], id);
        expect(
          rowAt(root, 'AllTippers', id)['name'],
          'Pat',
          reason: 'the name could be taken again',
        );
        expect(rowAt(root, 'AllTippers', 't1')['name'], deletedTipperName);
        expect(
          rowAt(root, 'TipperPrivate', 't1').containsKey('authuid'),
          false,
          reason: 'the old record is not linked to the new account',
        );
        expect(((root['AllTips'] as Map)['c1'] as Map)['t1'], isNotNull);
        expectIdentityConsistent(root);
      },
      skip: skip,
    );

    test(
      'without it, signing up again is refused: the problem this callable exists to solve',
      () async {
        // Pat deletes only the sign-in account; the record keeps pointing at it.
        await expectLater(
          signUp(_uidNew, 'pat@example.com'),
          refusedAs('claimed'),
        );
      },
      skip: skip,
    );

    test(
      'a second call changes nothing and says nothing was attached',
      () async {
        await unlink(_uidA);
        final before = canonical(await readRoot(db));
        final again = await unlink(_uidA);
        expect(again.unlinked, false);
        expect(canonical(await readRoot(db)), before);
      },
      skip: skip,
    );

    test('an account that was never linked writes nothing', () async {
      final before = canonical(await readRoot(db));
      final result = await unlink(_uidNew);
      expect(result.unlinked, false);
      expect(canonical(await readRoot(db)), before);
    }, skip: skip);

    test(
      'only what names this account is changed: someone else\'s link is never touched',
      () async {
        // Pat's index entry is still there, but the record has since been linked to another account.
        await seed(
          IdentitySeed()
            ..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: _uidOther,
                logon: 'pat@example.com',
              ),
            )
            ..tipper(
              't2',
              name: 'Sam',
              identity: const SeedIdentity(
                authuid: _uidB,
                logon: 'sam@example.com',
              ),
              flags: const SeedFlags(indexAccount: true),
            ),
        );
        await db.ref('AuthIndex/$_uidA').set('t1');

        final result = await unlink(_uidA);
        expect(result.unlinked, true, reason: 'the index entry was Pat\'s own');

        final root = await readRoot(db);
        expect((root['AuthIndex'] as Map).containsKey(_uidA), false);
        expect(rowAt(root, 'TipperPrivate', 't1')['authuid'], _uidOther);
        expect(
          rowAt(root, 'AllTippers', 't1')['name'],
          'Pat',
          reason: 'not anonymised: it is not this account\'s record',
        );
        expect(rowAt(root, 'TipperPrivate', 't1')['logon'], 'pat@example.com');
        expect(
          rowAt(root, 'TipperPrivate', 't1').containsKey('accountDeletedUTC'),
          false,
        );
        expect(root['AliasIndex'], containsPair('pat', 't1'));
      },
      skip: skip,
    );

    test('the public record grows no identity field', () async {
      await seed(
        IdentitySeed()..tipper(
          't1',
          name: 'Pat',
          identity: const SeedIdentity(
            authuid: _uidA,
            logon: 'pat@example.com',
          ),
          flags: const SeedFlags(indexAccount: true),
        ),
      );
      await unlink(_uidA);
      final root = await readRoot(db);
      expect(rowAt(root, 'AllTippers', 't1').containsKey('authuid'), false);
      expect(rowAt(root, 'TipperPrivate', 't1').containsKey('authuid'), false);
      expect(rowAt(root, 'AllTippers', 't1')['name'], deletedTipperName);
      expect(rowAt(root, 'AllTippers', 't1').keys.toSet(), {
        'name',
      }, reason: 'the public record grows no legacy field');
      expect(rowAt(root, 'TipperPrivate', 't1').containsKey('logon'), false);
      expect(
        rowAt(root, 'TipperPrivate', 't1')['accountDeletedUTC'],
        stampOf(_t0),
      );
    }, skip: skip);

    group('a call that was cut short is finished by a retry', () {
      // A retry cannot find the record by the index any more once step 1 is done,
      // so it must find it from the record itself.
      test(
        'the index entry already gone, the record still naming the account',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: _uidA,
                logon: 'pat@example.com',
              ),
            ), // not indexed
          );
          final result = await unlink(_uidA);
          expect(result.unlinked, true);
          final root = await readRoot(db);
          expect(
            rowAt(root, 'TipperPrivate', 't1').containsKey('authuid'),
            false,
          );
          expect(rowAt(root, 'AllTippers', 't1')['name'], deletedTipperName);
        },
        skip: skip,
      );

      for (final step in <String>[
        'unlink:index',
        'unlink:claims',
        'unlink:private-identity',
        'unlink:public-identity',
        // 'unlink:private' is the last step: see the test after this loop.
      ]) {
        test('crashed after $step: the retry completes it', () async {
          await expectLater(
            unlink(_uidA, checkpoint: crashAfter(step)),
            throwsA(isA<SimulatedCrash>()),
          );
          // The crash left the lease in place; the retry comes after it has run out.
          final retryAt = _t0 + tipperLeaseTtl.inMilliseconds + 1000;
          final result = await unlink(_uidA, at: retryAt);
          expect(result.unlinked, true);

          final root = await readRoot(db);
          expect((root['AuthIndex'] as Map).containsKey(_uidA), false);
          expect(
            rowAt(root, 'TipperPrivate', 't1').containsKey('authuid'),
            false,
          );
          expect(rowAt(root, 'AllTippers', 't1')['name'], deletedTipperName);
          expect(
            rowAt(root, 'TipperPrivate', 't1').containsKey('logon'),
            false,
          );
          expect(
            rowAt(root, 'AllTippers', 't1').containsKey('photoURL'),
            false,
          );
          expect(
            (root['LogonIndex'] as Map).values,
            isNot(contains('t1')),
            reason: 'the claims were released whichever step it stopped at',
          );
          expect(root['AliasIndex'], isNot(containsPair('pat', 't1')));
          expect(
            rowAt(root, 'TipperPrivate', 't1')['accountDeletedUTC'],
            stampOf(
              step == 'unlink:index' || step == 'unlink:claims' ? retryAt : _t0,
            ),
            reason: 'written once: the first time is kept across a retry',
          );
          expect(root['IdentityLocks'], isNull);
          expectIdentityConsistent(root);
        }, skip: skip);
      }
    });

    test(
      'crashed after the last step: the work is done, so a retry finds nothing',
      () async {
        await expectLater(
          unlink(_uidA, checkpoint: crashAfter('unlink:private')),
          throwsA(isA<SimulatedCrash>()),
        );
        final retryAt = _t0 + tipperLeaseTtl.inMilliseconds + 1000;
        final result = await unlink(_uidA, at: retryAt);
        expect(result.unlinked, false, reason: 'nothing names the account');

        final root = await readRoot(db);
        expect((root['AuthIndex'] as Map).containsKey(_uidA), false);
        expect(
          rowAt(root, 'TipperPrivate', 't1').containsKey('authuid'),
          false,
        );
        expect(rowAt(root, 'AllTippers', 't1')['name'], deletedTipperName);
        expect((root['LogonIndex'] as Map).values, isNot(contains('t1')));
        expect(root['AliasIndex'], isNot(containsPair('pat', 't1')));
        expect(
          rowAt(root, 'TipperPrivate', 't1')['accountDeletedUTC'],
          stampOf(_t0),
        );
        // The crashed call's lease stays until it runs out; the next operation
        // on the tipper takes it over then.
        expect((root['IdentityLocks'] as Map).keys, ['t1']);
      },
      skip: skip,
    );

    test(
      'a stale duplicate record naming the same account is detached too',
      () async {
        final seedData = baseline();
        seedData.tipper(
          't9',
          name: 'Pat old',
          identity: const SeedIdentity(authuid: _uidA),
          flags: const SeedFlags(claimAlias: false, claimLogon: false),
        );
        await seed(seedData);
        await unlink(_uidA);
        final root = await readRoot(db);
        for (final id in ['t1', 't9']) {
          expect(
            rowAt(root, 'TipperPrivate', id).containsKey('authuid'),
            false,
            reason: id,
          );
          expect(
            rowAt(root, 'AllTippers', id)['name'],
            deletedTipperName,
            reason: id,
          );
        }
      },
      skip: skip,
    );

    test(
      'a claim held by someone else is not released, even for the same name',
      () async {
        // Pat's alias claim has been taken over by Sam's record; it must stay Sam's.
        await db.ref('AliasIndex/pat').set('t2');
        await unlink(_uidA);
        final root = await readRoot(db);
        expect(root['AliasIndex'], containsPair('pat', 't2'));
        expect(rowAt(root, 'AllTippers', 't1')['name'], deletedTipperName);
      },
      skip: skip,
    );
  });
}
