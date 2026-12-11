import 'dart:async';

import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/caller.dart';
import 'package:dart_functions/identity/caller_token.dart';
import 'package:dart_functions/identity/faults.dart';
import 'package:dart_functions/identity/keys.dart';
import 'package:dart_functions/identity/link_or_create.dart';
import 'package:dart_functions/identity/tipper_lease.dart';
import 'package:dart_functions/identity/tipper_shapes.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/dau_shared.dart';
import 'package:firebase_functions/firebase_functions.dart'
    show HttpResponseException;
import 'package:test/test.dart';

import '../support/emulator.dart';
import '../support/http_faults.dart';
import '../support/identity_helpers.dart';
import '../support/identity_invariants.dart';

const int _t0 = 1700000000000;
const String _uidA = 'uidA00000000000000000000001';
const String _uidB = 'uidB00000000000000000000002';

void main() {
  final skip = emulatorSkipReason;

  group('linkOrCreateTipper', () {
    late final RestDatabase db = openEmulatorDatabase();

    Future<void> seed(IdentitySeed seed) async {
      await clearEmulatorDatabase(db);
      await db.ref('/').set(seed.data);
    }

    Future<LinkOrCreateTipperResult> call(
      CallerToken caller, {
      String? alias,
      int at = _t0,
      Checkpoint? checkpoint,
      RestDatabase? on,
    }) => linkOrCreateTipper(
      database: on ?? db,
      caller: caller,
      request: LinkOrCreateTipperRequest(alias: alias),
      admission: admissionFor(),
      nowMs: () => at,
      checkpoint: checkpoint,
    );

    /// Runs [action] and proves it changed nothing in the database.
    Future<void> refusedWithoutWriting(
      Future<Object?> Function() action,
      String reason,
    ) async {
      final before = canonical(await readRoot(db));
      await expectLater(action(), refusedAs(reason));
      expect(
        canonical(await readRoot(db)),
        before,
        reason: 'a refused request must not write',
      );
    }

    group('who may call', () {
      setUp(() => seed(IdentitySeed()));

      test('an anonymous account is refused', () async {
        await refusedWithoutWriting(
          () => call(callerToken(_uidA, null, provider: 'anonymous')),
          identityReasonNotLinked,
        );
      }, skip: skip);

      test('an unverified, missing or blank email is refused', () async {
        for (final caller in [
          callerToken(_uidA, 'a@example.com', verified: false),
          callerToken(_uidA, null),
          callerToken(_uidA, '   '),
        ]) {
          await refusedWithoutWriting(
            () => call(caller),
            identityReasonUnverifiedEmail,
          );
        }
      }, skip: skip);

      test('a uid that cannot be a database key is refused', () async {
        await expectLater(
          call(callerToken('bad.uid', 'a@example.com')),
          throwsA(isA<InvalidArgumentError>()),
        );
      }, skip: skip);
    });

    group('an account that is already linked', () {
      Future<void> seedLinked({
        String? email = 'pat.contact@example.com',
      }) async {
        final s = IdentitySeed()
          ..tipper(
            't1',
            name: 'Pat',
            identity: SeedIdentity(
              authuid: _uidA,
              logon: 'pat@example.com',
              email: email,
            ),
            flags: const SeedFlags(indexAccount: true),
          );
        await seed(s);
      }

      test('is recognised, stamped and left otherwise alone', () async {
        await seedLinked();
        final result = await call(
          callerToken(_uidA, 'pat@example.com'),
          at: _t0 + 1000,
        );
        expect(result.outcome, LinkOutcome.existing);
        expect(result.tipperId, 't1');

        final root = await readRoot(db);
        expect(
          rowAt(root, 'TipperPrivate', 't1')['acctLoggedOnUTC'],
          stampOf(_t0 + 1000),
        );
        expect(
          rowAt(root, 'AllTippers', 't1').containsKey('acctLoggedOnUTC'),
          false,
        );
        expect(rowAt(root, 'TipperPrivate', 't1')['authuid'], _uidA);
        expectIdentityConsistent(root);
      }, skip: skip);

      test(
        'in the final shape the public record never gets private fields',
        () async {
          await seedLinked();
          await call(
            callerToken(
              _uidA,
              'pat@example.com',
              picture: 'https://example.com/p.png',
            ),
            at: _t0 + 1000,
          );
          final root = await readRoot(db);
          expect(rowAt(root, 'AllTippers', 't1').keys.toSet(), {
            'name',
            'photoURL',
          });
          expect(
            rowAt(root, 'TipperPrivate', 't1')['acctLoggedOnUTC'],
            stampOf(_t0 + 1000),
          );
          expectIdentityConsistent(root);
        },
        skip: skip,
      );

      test(
        'follows a changed photo, fills an invalid contact email and never overwrites a valid one',
        () async {
          await seedLinked(email: 'not an email');
          await call(
            callerToken(
              _uidA,
              'pat@example.com',
              picture: 'https://example.com/new.png',
            ),
          );
          var root = await readRoot(db);
          expect(
            rowAt(root, 'AllTippers', 't1')['photoURL'],
            'https://example.com/new.png',
          );
          expect(
            rowAt(root, 'TipperPrivate', 't1')['email'],
            'pat@example.com',
          );

          await seedLinked();
          await call(callerToken(_uidA, 'pat@example.com'));
          root = await readRoot(db);
          expect(
            rowAt(root, 'TipperPrivate', 't1')['email'],
            'pat.contact@example.com',
          );
        },
        skip: skip,
      );

      test(
        'an index entry that its record does not agree with is refused for repair and nothing is written',
        () async {
          final s = IdentitySeed()
            ..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: 'someone-else',
                logon: 'pat@example.com',
              ),
            );
          s.data['AuthIndex'] = {_uidA: 't1'};
          await seed(s);
          await refusedWithoutWriting(
            () => call(callerToken(_uidA, 'pat@example.com')),
            identityReasonNeedsAudit,
          );
        },
        skip: skip,
      );

      test(
        'a changed login address moves the claim, and the old one is released',
        () async {
          await seedLinked();
          await call(callerToken(_uidA, 'new@example.com'));
          final root = await readRoot(db);
          expect((root['LogonIndex'] as Map).keys, [
            logonIndexKey('new@example.com'),
          ]);
          expect(
            rowAt(root, 'TipperPrivate', 't1')['logon'],
            'new@example.com',
          );
          expectIdentityConsistent(root);
        },
        skip: skip,
      );

      test(
        'a login address another tipper holds is refused, after the refresh, and the old claim stays',
        () async {
          final s = IdentitySeed()
            ..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: _uidA,
                logon: 'pat@example.com',
              ),
              flags: const SeedFlags(indexAccount: true),
            )
            ..tipper(
              't2',
              name: 'Sam',
              identity: const SeedIdentity(
                authuid: _uidB,
                logon: 'taken@example.com',
              ),
              flags: const SeedFlags(indexAccount: true),
            );
          await seed(s);
          await expectLater(
            call(callerToken(_uidA, 'taken@example.com'), at: _t0 + 5),
            refusedAs(identityReasonClaimed),
          );
          final root = await readRoot(db);
          expect(
            rowAt(root, 'TipperPrivate', 't1')['acctLoggedOnUTC'],
            stampOf(_t0 + 5),
            reason: 'the refresh still happened',
          );
          expect(
            rowAt(root, 'TipperPrivate', 't1')['logon'],
            'pat@example.com',
          );
          expect(
            (root['LogonIndex'] as Map)[logonIndexKey('pat@example.com')],
            't1',
          );
          expectIdentityConsistent(root);
        },
        skip: skip,
      );
    });

    group('linking to an existing record', () {
      test(
        'by login address: the account is linked and the profile is refreshed',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                logon: 'pat@example.com',
                email: 'pat.contact@example.com',
              ),
            ),
          );
          final result = await call(
            callerToken(_uidA, 'pat@example.com'),
            at: _t0 + 10,
          );
          expect(result.outcome, LinkOutcome.linked);
          expect(result.tipperId, 't1');

          final root = await readRoot(db);
          expect((root['AuthIndex'] as Map)[_uidA], 't1');
          expect(rowAt(root, 'TipperPrivate', 't1')['authuid'], _uidA);
          expect(
            rowAt(root, 'TipperPrivate', 't1')['acctLoggedOnUTC'],
            stampOf(_t0 + 10),
          );
          expectIdentityConsistent(root);
          expect(await resolveCallerTipper(db, _uidA), isA<ResolvedCaller>());
        },
        skip: skip,
      );

      test(
        'by contact email only: the login address becomes the verified one, claimed',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                logon: 'old.login@example.com',
                email: 'pat@example.com',
              ),
            ),
          );
          final result = await call(callerToken(_uidA, 'pat@example.com'));
          expect(result.outcome, LinkOutcome.linked);
          final root = await readRoot(db);
          expect(
            rowAt(root, 'TipperPrivate', 't1')['logon'],
            'pat@example.com',
          );
          expect((root['LogonIndex'] as Map).keys, [
            logonIndexKey('pat@example.com'),
          ]);
          expectIdentityConsistent(root);
        },
        skip: skip,
      );

      test('matches regardless of case and surrounding spaces', () async {
        await seed(
          IdentitySeed()..tipper(
            't1',
            name: 'Pat',
            identity: const SeedIdentity(logon: ' Pat@Example.COM '),
          ),
        );
        final result = await call(callerToken(_uidA, 'pat@example.com'));
        expect(result.tipperId, 't1');
        expectIdentityConsistent(await readRoot(db));
      }, skip: skip);

      test(
        'an audited placeholder is replaced, and its audit entry is removed',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: 'old.player@example.com',
                logon: 'pat@example.com',
              ),
              extras: const SeedExtras(placeholder: 'old.player@example.com'),
            ),
          );
          final result = await call(callerToken(_uidA, 'pat@example.com'));
          expect(result.outcome, LinkOutcome.linked);
          final root = await readRoot(db);
          expect(rowAt(root, 'TipperPrivate', 't1')['authuid'], _uidA);
          expect(root['Placeholders'], isNull);
          expectIdentityConsistent(root);
        },
        skip: skip,
      );

      test(
        'a value that is not exactly the audited placeholder is claimed, and nothing is written',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: 'a-different-value',
                logon: 'pat@example.com',
              ),
              extras: const SeedExtras(placeholder: 'old.player@example.com'),
            ),
          );
          await refusedWithoutWriting(
            () => call(callerToken(_uidA, 'pat@example.com')),
            identityReasonClaimed,
          );
        },
        skip: skip,
      );

      test(
        'a record with no recorded placeholder and a stored value is claimed, however it looks',
        () async {
          for (final looksLike in ['x@example.com', _uidB, 'plainstring']) {
            await seed(
              IdentitySeed()..tipper(
                't1',
                name: 'Pat',
                identity: SeedIdentity(
                  authuid: looksLike,
                  logon: 'pat@example.com',
                ),
              ),
            );
            await refusedWithoutWriting(
              () => call(callerToken(_uidA, 'pat@example.com')),
              identityReasonClaimed,
            );
          }
        },
        skip: skip,
      );

      test(
        'a record already held by another real account is never taken over',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: _uidB,
                logon: 'pat@example.com',
              ),
              flags: const SeedFlags(indexAccount: true),
            ),
          );
          await refusedWithoutWriting(
            () => call(callerToken(_uidA, 'pat@example.com')),
            identityReasonClaimed,
          );
        },
        skip: skip,
      );

      test(
        'the same account finishing its own half-linked record completes it',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: _uidA,
                logon: 'pat@example.com',
              ),
            ),
          );
          final result = await call(callerToken(_uidA, 'pat@example.com'));
          expect(result.outcome, LinkOutcome.linked);
          expectIdentityConsistent(await readRoot(db));
        },
        skip: skip,
      );
    });

    group('refusing to guess', () {
      test(
        'two records with the same login address are ambiguous and nothing is written',
        () async {
          await seed(
            IdentitySeed()
              ..tipper(
                't1',
                name: 'Pat',
                identity: const SeedIdentity(logon: 'same@example.com'),
                flags: const SeedFlags(claimLogon: false),
              )
              ..tipper(
                't2',
                name: 'Sam',
                identity: const SeedIdentity(logon: 'same@example.com'),
                flags: const SeedFlags(claimLogon: false),
              ),
          );
          await refusedWithoutWriting(
            () => call(callerToken(_uidA, 'same@example.com')),
            identityReasonAmbiguous,
          );
        },
        skip: skip,
      );

      test(
        "one record's login equal to another's contact email is ambiguous",
        () async {
          await seed(
            IdentitySeed()
              ..tipper(
                't1',
                name: 'Pat',
                identity: const SeedIdentity(
                  logon: 'x@example.com',
                  email: 'other@example.com',
                ),
              )
              ..tipper(
                't2',
                name: 'Sam',
                identity: const SeedIdentity(
                  logon: 'sam@example.com',
                  email: 'x@example.com',
                ),
              ),
          );
          await refusedWithoutWriting(
            () => call(callerToken(_uidA, 'x@example.com')),
            identityReasonAmbiguous,
          );
        },
        skip: skip,
      );

      test(
        'a private record with no public record is not linkable either',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(logon: 'pat@example.com'),
              flags: const SeedFlags(hasPublic: false),
            ),
          );
          await refusedWithoutWriting(
            () => call(callerToken(_uidA, 'pat@example.com')),
            identityReasonNeedsAudit,
          );
        },
        skip: skip,
      );
    });

    group('racing for one record', () {
      test(
        'ten different accounts at once: exactly one wins, the rest are told it is claimed, and the data is consistent',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: 'old@example.com',
                logon: 'pat@example.com',
              ),
              extras: const SeedExtras(placeholder: 'old@example.com'),
            ),
          );
          final outcomes = await Future.wait([
            for (var index = 0; index < 10; index++)
              call(
                callerToken(
                  'racer${index.toString().padLeft(22, '0')}',
                  'pat@example.com',
                ),
              ).then<Object>((r) => r, onError: (Object e) => e),
          ]);
          final wins = outcomes.whereType<LinkOrCreateTipperResult>().toList();
          final losses = outcomes.whereType<HttpResponseException>().toList();
          expect(wins, hasLength(1));
          expect(losses, hasLength(9));
          for (final loss in losses) {
            expect(
              reasonOf(loss),
              anyOf(identityReasonClaimed, identityReasonBusy),
            );
          }
          final root = await readRoot(db);
          expect((root['AuthIndex'] as Map), hasLength(1));
          expectIdentityConsistent(root);
        },
        skip: skip,
      );

      test('one account calling twice at once ends with one link', () async {
        await seed(
          IdentitySeed()..tipper(
            't1',
            name: 'Pat',
            identity: const SeedIdentity(
              authuid: 'old@example.com',
              logon: 'pat@example.com',
            ),
            extras: const SeedExtras(placeholder: 'old@example.com'),
          ),
        );
        final outcomes = await Future.wait([
          for (var index = 0; index < 2; index++)
            call(
              callerToken(_uidA, 'pat@example.com'),
            ).then<Object>((r) => r, onError: (Object e) => e),
        ]);
        expect(outcomes.whereType<LinkOrCreateTipperResult>(), isNotEmpty);
        for (final outcome in outcomes.whereType<HttpResponseException>()) {
          expect(reasonOf(outcome), identityReasonBusy);
        }
        // A later call settles whatever the race left.
        expect(
          (await call(callerToken(_uidA, 'pat@example.com'))).outcome,
          LinkOutcome.existing,
        );
        final root = await readRoot(db);
        expect(root['AuthIndex'], {_uidA: 't1'});
        expectIdentityConsistent(root);
      }, skip: skip);
    });

    group('a crash after any step of a link, then a retry', () {
      for (final step in [
        'link:private-authuid',
        'link:logon',
        'link:committed',
        'link:profile',
      ]) {
        test('after $step', () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: 'old@example.com',
                logon: 'pat@example.com',
              ),
              extras: const SeedExtras(placeholder: 'old@example.com'),
            ),
          );
          final caller = callerToken(_uidA, 'pat@example.com');

          await expectLater(
            call(caller, checkpoint: crashAfter(step)),
            throwsA(isA<SimulatedCrash>()),
          );
          var root = await readRoot(db);
          expectIdentityConsistent(root, allowPending: true);

          // Until the commit, the half-linked account has no access at all.
          final committed = step == 'link:committed' || step == 'link:profile';
          final resolution = await resolveCallerTipper(db, _uidA);
          expect(resolution is ResolvedCaller, committed);

          // The crashed worker's lease is still live, so an immediate retry waits...
          await expectLater(
            call(caller, at: _t0 + 1000),
            refusedAs(identityReasonBusy),
          );

          // ...and nobody else can take the half-linked record, even once the lease has expired.
          final expired = _t0 + tipperLeaseTtl.inMilliseconds + 1;
          await expectLater(
            call(callerToken(_uidB, 'pat@example.com'), at: expired),
            refusedAs(identityReasonClaimed),
          );

          // ...and once it has expired the retry completes the job.
          final result = await call(
            caller,
            at: _t0 + tipperLeaseTtl.inMilliseconds + 1,
          );
          expect(result.tipperId, 't1');
          root = await readRoot(db);
          expect(root['AuthIndex'], {_uidA: 't1'});
          expect(root['Placeholders'], isNull);
          expectIdentityConsistent(root);
        }, skip: skip);
      }
    });

    group('creating a new record', () {
      Future<void> seedEmpty() => seed(IdentitySeed());

      test('writes both halves, the claims and the commit', () async {
        await seedEmpty();
        final result = await call(
          callerToken(
            _uidA,
            'new@example.com',
            picture: 'https://example.com/p.png',
          ),
          alias: 'New Player',
          at: _t0 + 5,
        );
        expect(result.outcome, LinkOutcome.created);

        final root = await readRoot(db);
        final id = result.tipperId ?? fail('a created record has an id');
        expect((root['AuthIndex'] as Map)[_uidA], id);
        expect((root['AliasIndex'] as Map)[aliasIndexKey('New Player')], id);
        expect(
          (root['LogonIndex'] as Map)[logonIndexKey('new@example.com')],
          id,
        );
        final private = TipperPrivate.fromJson(
          rowAt(root, 'TipperPrivate', id),
        );
        expect(private.authuid, _uidA);
        expect(private.tipperRole, TipperRole.tipper);
        expect(private.isAnonymous, false);
        expect(private.logon, 'new@example.com');
        expect(
          private.acctCreatedUTC,
          DateTime.fromMillisecondsSinceEpoch(_t0 + 5, isUtc: true),
        );
        final publicRecord = rowAt(root, 'AllTippers', id);
        expect(publicRecord['name'], 'New Player');
        expect(publicRecord.containsKey('authuid'), false);
        expect(publicRecord['photoURL'], 'https://example.com/p.png');
        expect(id, hasLength(20));
        expectIdentityConsistent(root);
        expect(await resolveCallerTipper(db, _uidA), isA<ResolvedCaller>());
      }, skip: skip);

      test('the public record holds only the name', () async {
        await seedEmpty();
        final created = await call(
          callerToken(_uidB, 'b@example.com'),
          alias: 'Final Fran',
        );
        expect(
          rowAt(
            await readRoot(db),
            'AllTippers',
            created.tipperId ?? fail('a created record has an id'),
          ).keys.toSet(),
          {'name'},
        );
        expectIdentityConsistent(await readRoot(db));
      }, skip: skip);

      test(
        'is refused when creating is switched off, with nothing written',
        () async {
          final s = IdentitySeed()
            ..data['AppConfig'] = {'createLinkedTipper': false};
          await seed(s);
          await refusedWithoutWriting(
            () => call(callerToken(_uidA, 'new@example.com'), alias: 'Pat'),
            identityReasonCreationDisabled,
          );
        },
        skip: skip,
      );

      test(
        'with no match and no alias, it answers needsAlias and writes nothing',
        () async {
          await seedEmpty();
          final before = canonical(await readRoot(db));
          final result = await call(callerToken(_uidA, 'new@example.com'));
          expect(result.outcome, LinkOutcome.needsAlias);
          expect(result.tipperId, isNull);
          expect(canonical(await readRoot(db)), before);
        },
        skip: skip,
      );

      test(
        'an alias that cannot be used is refused, with nothing written',
        () async {
          await seedEmpty();
          for (final alias in ['', '   ', '🏈🏈', 'x' * 65]) {
            await refusedWithoutWriting(
              () => call(callerToken(_uidA, 'new@example.com'), alias: alias),
              identityReasonInvalidAlias,
            );
          }
        },
        skip: skip,
      );

      test(
        'a taken alias rolls back everything, however it is spelled',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't9',
              name: 'Reisy',
              identity: const SeedIdentity(
                authuid: _uidB,
                logon: 'r@example.com',
              ),
              flags: const SeedFlags(indexAccount: true),
            ),
          );
          for (final alias in ['Reisy', 'R e i s y 🏈', 'reisy']) {
            await refusedWithoutWriting(
              () => call(callerToken(_uidA, 'new@example.com'), alias: alias),
              identityReasonAliasTaken,
            );
          }
        },
        skip: skip,
      );

      test(
        'a login address already claimed rolls back the alias claim and the intent',
        () async {
          final s = IdentitySeed();
          s.data['LogonIndex'] = {logonIndexKey('new@example.com'): 'someone'};
          await seed(s);
          await expectLater(
            call(callerToken(_uidA, 'new@example.com'), alias: 'Free Alias'),
            refusedAs(identityReasonClaimed),
          );
          final root = await readRoot(db);
          expect(root['AliasIndex'], isNull);
          expect(root['CreateIntents'], isNull);
          expect(root['AllTippers'], isNull);
        },
        skip: skip,
      );

      test(
        'a second call after creating just recognises the account',
        () async {
          await seedEmpty();
          final first = await call(
            callerToken(_uidA, 'new@example.com'),
            alias: 'Pat',
          );
          final second = await call(
            callerToken(_uidA, 'new@example.com'),
            alias: 'Pat',
          );
          expect(second.outcome, LinkOutcome.existing);
          expect(second.tipperId, first.tipperId);
          expect((await readRoot(db))['AllTippers'] as Map, hasLength(1));
          expectIdentityConsistent(await readRoot(db));
        },
        skip: skip,
      );

      test('a double tap makes exactly one record', () async {
        await seedEmpty();
        final outcomes = await Future.wait([
          for (var index = 0; index < 3; index++)
            call(
              callerToken(_uidA, 'new@example.com'),
              alias: 'Pat',
            ).then<Object>((r) => r, onError: (Object e) => e),
        ]);
        expect(outcomes.whereType<LinkOrCreateTipperResult>(), isNotEmpty);
        for (final error in outcomes.whereType<HttpResponseException>()) {
          expect(reasonOf(error), identityReasonBusy);
        }
        final root = await readRoot(db);
        expect(root['AllTippers'] as Map, hasLength(1));
        expect(root['AuthIndex'] as Map, hasLength(1));
        expect(root['AliasIndex'] as Map, hasLength(1));
        await call(
          callerToken(_uidA, 'new@example.com'),
          alias: 'Pat',
        ); // settles any race leftovers
        expectIdentityConsistent(await readRoot(db));
      }, skip: skip);

      test(
        'two accounts choosing the same alias at once: one wins, the other rolls back cleanly',
        () async {
          await seedEmpty();
          final outcomes = await Future.wait([
            call(
              callerToken(_uidA, 'a@example.com'),
              alias: 'Same Name',
            ).then<Object>((r) => r, onError: (Object e) => e),
            call(
              callerToken(_uidB, 'b@example.com'),
              alias: 'same  name',
            ).then<Object>((r) => r, onError: (Object e) => e),
          ]);
          expect(outcomes.whereType<LinkOrCreateTipperResult>(), hasLength(1));
          final loser = outcomes.whereType<HttpResponseException>().single;
          expect(reasonOf(loser), identityReasonAliasTaken);

          final root = await readRoot(db);
          expect(root['AllTippers'] as Map, hasLength(1));
          expect(
            root['LogonIndex'] as Map,
            hasLength(1),
            reason: 'the loser left no login claim',
          );
          expect(root['AuthIndex'] as Map, hasLength(1));
          expectIdentityConsistent(root);
        },
        skip: skip,
      );
    });

    group('creating: losing a claim, and what the intent keeps', () {
      /// An account's twin record, tied to [_uidA] but not yet indexed: the
      /// record a double tap's other call would have linked.
      IdentitySeed withTwin() => IdentitySeed()
        ..tipper(
          'tTwin',
          name: 'Twin',
          identity: const SeedIdentity(
            authuid: _uidA,
            logon: 'other@example.com',
            email: 'other@example.com',
          ),
        );

      /// A checkpoint that, on reaching [step], makes the twin the account's
      /// link and gives it the [claims] as well.
      Checkpoint twinLinksAt(String step, Map<String, Object?> claims) =>
          (reached) async {
            if (reached == step) {
              await db.ref('/').update({
                'AuthIndex/$_uidA': 'tTwin',
                ...claims,
              });
            }
          };

      test('the twin that took the alias first is the answer', () async {
        await seed(withTwin());
        final result = await call(
          callerToken(_uidA, 'new@example.com'),
          alias: 'Pat',
          checkpoint: twinLinksAt('create:intent', {
            'AliasIndex/${aliasIndexKey('Pat')}': 'tTwin',
          }),
        );
        expect(
          (result.outcome, result.tipperId),
          (LinkOutcome.existing, 'tTwin'),
        );
        final root = await readRoot(db);
        expect(root['CreateIntents'], isNull);
        expect((root['AliasIndex'] as Map)[aliasIndexKey('Pat')], 'tTwin');
        expect(
          (root['LogonIndex'] as Map).keys,
          isNot(contains(logonIndexKey('new@example.com'))),
        );
      }, skip: skip);

      test(
        'the twin that took the login address first is the answer',
        () async {
          await seed(withTwin());
          final result = await call(
            callerToken(_uidA, 'new@example.com'),
            alias: 'Pat',
            checkpoint: twinLinksAt('create:alias', {
              'LogonIndex/${logonIndexKey('new@example.com')}': 'tTwin',
            }),
          );
          expect(
            (result.outcome, result.tipperId),
            (LinkOutcome.existing, 'tTwin'),
          );
          final root = await readRoot(db);
          expect(
            (root['AliasIndex'] as Map).keys,
            isNot(contains(aliasIndexKey('Pat'))),
            reason: 'the alias claimed for the abandoned create is let go',
          );
          expect(root['CreateIntents'], isNull);
          expect(
            (root['LogonIndex'] as Map)[logonIndexKey('new@example.com')],
            'tTwin',
          );
        },
        skip: skip,
      );

      test('losing the commit removes the records it wrote', () async {
        await seed(withTwin());
        await expectLater(
          call(
            callerToken(_uidA, 'new@example.com'),
            alias: 'Pat',
            checkpoint: twinLinksAt('create:records', const {}),
          ),
          refusedAs(identityReasonClaimed),
        );
        final root = await readRoot(db);
        expect((root['AllTippers'] as Map).keys, ['tTwin']);
        expect((root['TipperPrivate'] as Map).keys, ['tTwin']);
        expect(root['CreateIntents'], isNull);
        expect(root['AliasIndex'], {aliasIndexKey('Twin'): 'tTwin'});
        expect(root['LogonIndex'], {
          logonIndexKey('other@example.com'): 'tTwin',
        });
      }, skip: skip);

      test('the alias is trimmed', () async {
        await seed(IdentitySeed());
        final result = await call(
          callerToken(_uidA, 'new@example.com'),
          alias: '  Pat  ',
        );
        final id = result.tipperId ?? fail('a created record has an id');
        expect(rowAt(await readRoot(db), 'AllTippers', id)['name'], 'Pat');
      }, skip: skip);

      test(
        'a retry under a new alias leaves only that alias named in the intent',
        () async {
          await seed(IdentitySeed());
          final caller = callerToken(_uidA, 'new@example.com');
          await expectLater(
            call(
              caller,
              alias: 'First',
              checkpoint: crashAfter('create:alias'),
            ),
            throwsA(isA<SimulatedCrash>()),
          );
          await expectLater(
            call(
              caller,
              alias: 'Second',
              at: _t0 + tipperLeaseTtl.inMilliseconds + 1,
              checkpoint: crashAfter('create:alias'),
            ),
            throwsA(isA<SimulatedCrash>()),
          );
          final intent =
              (await db.ref('/CreateIntents/$_uidA').once()).value as Map;
          expect(intent['aliasKeys'], [aliasIndexKey('Second')]);
        },
        skip: skip,
      );

      test(
        'a retry under a new login address leaves only that address named in '
        'the intent',
        () async {
          await seed(IdentitySeed());
          await expectLater(
            call(
              callerToken(_uidA, 'old@example.com'),
              alias: 'Pat',
              checkpoint: crashAfter('create:logon'),
            ),
            throwsA(isA<SimulatedCrash>()),
          );
          await expectLater(
            call(
              callerToken(_uidA, 'new@example.com'),
              alias: 'Pat',
              at: _t0 + tipperLeaseTtl.inMilliseconds + 1,
              checkpoint: crashAfter('create:logon'),
            ),
            throwsA(isA<SimulatedCrash>()),
          );
          final root = await readRoot(db);
          final intent =
              (root['CreateIntents'] as Map<String, Object?>)[_uidA] as Map;
          expect(intent['logonKeys'], [logonIndexKey('new@example.com')]);
          expect((root['LogonIndex'] as Map).keys, [
            logonIndexKey('new@example.com'),
          ]);
        },
        skip: skip,
      );

      test(
        'intent keys stored as an object rather than a list are read',
        () async {
          final s = IdentitySeed();
          s.data['CreateIntents'] = {
            _uidA: {
              'tipperId': 'T-old',
              'createdAtMs': _t0,
              'aliasKeys': {'3': aliasIndexKey('Old')},
              'logonKeys': [logonIndexKey('new@example.com')],
            },
          };
          s.data['AliasIndex'] = {aliasIndexKey('Old'): 'T-old'};
          await seed(s);
          expect(
            (await db.ref('/CreateIntents/$_uidA/aliasKeys').once()).value,
            isA<Map<Object?, Object?>>(),
            reason: 'the database keeps a sparse key set as an object',
          );

          final result = await call(
            callerToken(_uidA, 'new@example.com'),
            alias: 'Pat',
          );
          expect(result.tipperId, 'T-old');
          expect((await readRoot(db))['AliasIndex'], {
            aliasIndexKey('Pat'): 'T-old',
          });
        },
        skip: skip,
      );

      test('signing in leaves an intent for another tipper alone', () async {
        final s = IdentitySeed()
          ..tipper(
            't1',
            name: 'Pat',
            identity: const SeedIdentity(
              authuid: _uidA,
              logon: 'pat@example.com',
              email: 'pat@example.com',
            ),
            flags: const SeedFlags(indexAccount: true),
          );
        final intent = {
          'tipperId': 'tZ',
          'createdAtMs': _t0,
          'aliasKeys': [aliasIndexKey('Zed')],
          'logonKeys': [logonIndexKey('pat@example.com')],
        };
        s.data['CreateIntents'] = {_uidA: intent};
        await seed(s);

        final result = await call(callerToken(_uidA, 'pat@example.com'));
        expect(result.outcome, LinkOutcome.existing);
        expect((await db.ref('/CreateIntents/$_uidA').once()).value, intent);
      }, skip: skip);
    });

    group('a crash after any step of a create, then a retry', () {
      for (final step in [
        'create:intent',
        'create:alias',
        'create:logon',
        'create:records',
        'create:committed',
      ]) {
        test('after $step', () async {
          await seed(IdentitySeed());
          final caller = callerToken(_uidA, 'new@example.com');

          await expectLater(
            call(caller, alias: 'Pat', checkpoint: crashAfter(step)),
            throwsA(isA<SimulatedCrash>()),
          );
          var root = await readRoot(db);
          expectIdentityConsistent(root, allowPending: true);
          final firstId =
              ((root['CreateIntents'] as Map<String, Object?>)[_uidA]
                      as Map<String, Object?>)['tipperId']
                  as String;
          expect(
            await resolveCallerTipper(db, _uidA) is ResolvedCaller,
            step == 'create:committed',
            reason: 'no access until the commit',
          );

          await expectLater(
            call(caller, alias: 'Pat', at: _t0 + 1000),
            refusedAs(identityReasonBusy),
          );

          final result = await call(
            caller,
            alias: 'Pat',
            at: _t0 + tipperLeaseTtl.inMilliseconds + 1,
          );
          expect(
            result.tipperId,
            firstId,
            reason: 'the retry reuses the same tipper id',
          );
          root = await readRoot(db);
          expect(root['AllTippers'] as Map, hasLength(1));
          expect(root['AuthIndex'], {_uidA: firstId});
          expectIdentityConsistent(root);
        }, skip: skip);
      }

      test('a retry with a different alias lets go of the first one', () async {
        await seed(IdentitySeed());
        final caller = callerToken(_uidA, 'new@example.com');
        await expectLater(
          call(
            caller,
            alias: 'First Choice',
            checkpoint: crashAfter('create:alias'),
          ),
          throwsA(isA<SimulatedCrash>()),
        );

        // Meanwhile nobody else can have the abandoned-but-held alias...
        await expectLater(
          call(callerToken(_uidB, 'b@example.com'), alias: 'First Choice'),
          refusedAs(identityReasonAliasTaken),
        );

        final result = await call(
          caller,
          alias: 'Second Choice',
          at: _t0 + tipperLeaseTtl.inMilliseconds + 1,
        );
        final root = await readRoot(db);
        expect((root['AliasIndex'] as Map).keys, [
          aliasIndexKey('Second Choice'),
        ]);
        expect((root['AliasIndex'] as Map).values, [result.tipperId]);
        expectIdentityConsistent(root);
      }, skip: skip);
    });

    group(
      'creating: records written together, and a retry that resumes its own work',
      () {
        Map<String, Object?> halfCreated({
          bool privateHalf = true,
          bool publicHalf = false,
          String authuid = _uidA,
        }) {
          final s = IdentitySeed();
          s.data['CreateIntents'] = {
            _uidA: {
              'tipperId': 'T-half',
              'createdAtMs': _t0,
              'aliasKeys': [aliasIndexKey('Pat')],
              'logonKeys': [logonIndexKey('new@example.com')],
            },
          };
          s.data['AliasIndex'] = {aliasIndexKey('Pat'): 'T-half'};
          s.data['LogonIndex'] = {logonIndexKey('new@example.com'): 'T-half'};
          if (privateHalf) {
            s.data['TipperPrivate'] = {
              'T-half': {
                'authuid': authuid,
                'logon': 'new@example.com',
                'email': 'new@example.com',
                'tipperRole': 'tipper',
                'isAnonymous': false,
              },
            };
          }
          if (publicHalf) {
            s.data['AllTippers'] = {
              'T-half': {
                'name': 'Pat',
                'authuid': authuid,
                'logon': 'new@example.com',
              },
            };
          }
          return s.data;
        }

        Future<void> seedRaw(Map<String, Object?> data) async {
          await clearEmulatorDatabase(db);
          await db.ref('/').set(data);
        }

        test(
          'the private and public halves go in ONE atomic update, never as two writes',
          () async {
            await seed(IdentitySeed());
            final (recording, recorder) = openWrappedEmulatorDatabase(
              wrap: RecordRequests.new,
            );
            final result = await call(
              callerToken(_uidA, 'new@example.com'),
              alias: 'Pat',
              on: recording,
            );
            expect(result.outcome, LinkOutcome.created);

            final recordWrites = [
              for (final request in recorder.requests)
                if (request.method != 'GET' &&
                    (request.body.contains('TipperPrivate/') ||
                        request.path.contains('TipperPrivate') ||
                        request.path.contains('AllTippers')))
                  request,
            ];
            final together = recordWrites.where(
              (r) =>
                  r.method == 'PATCH' &&
                  r.body.contains('"TipperPrivate/${result.tipperId}"') &&
                  r.body.contains('"AllTippers/${result.tipperId}"'),
            );
            expect(together, hasLength(1), reason: 'both halves in one update');
            final separate = recordWrites.where(
              (r) =>
                  r.path.contains('/TipperPrivate/${result.tipperId}') ||
                  r.path.contains('/AllTippers/${result.tipperId}'),
            );
            expect(
              separate,
              isEmpty,
              reason: 'and no separate write to either half',
            );
            expectIdentityConsistent(await readRoot(db));
          },
          skip: skip,
        );

        test(
          'a lone private half is completed by the resumed create, not refused as needing audit',
          () async {
            await seedRaw(halfCreated());
            final result = await call(
              callerToken(_uidA, 'new@example.com'),
              alias: 'Pat',
            );
            expect(result.tipperId, 'T-half');
            expect(result.outcome, LinkOutcome.created);
            final root = await readRoot(db);
            expect(rowAt(root, 'AllTippers', 'T-half')['name'], 'Pat');
            expect(root['AuthIndex'], {_uidA: 'T-half'});
            expectIdentityConsistent(root);
          },
          skip: skip,
        );

        test('a lone public half is completed too', () async {
          await seedRaw(halfCreated(privateHalf: false, publicHalf: true));
          final result = await call(
            callerToken(_uidA, 'new@example.com'),
            alias: 'Pat',
          );
          expect(result.tipperId, 'T-half');
          final root = await readRoot(db);
          expect(rowAt(root, 'TipperPrivate', 'T-half')['authuid'], _uidA);
          expectIdentityConsistent(root);
        }, skip: skip);

        test(
          'a half that belongs to a different account is never completed',
          () async {
            await seedRaw(halfCreated(authuid: _uidB));
            await expectLater(
              call(callerToken(_uidA, 'new@example.com'), alias: 'Pat'),
              refusedAs(identityReasonClaimed),
            );
            expect((await readRoot(db))['AuthIndex'], isNull);
          },
          skip: skip,
        );

        test(
          'a crash just before the commit is resumed as a create, not turned into a link',
          () async {
            await seed(IdentitySeed());
            final caller = callerToken(_uidA, 'new@example.com');
            await expectLater(
              call(
                caller,
                alias: 'Pat',
                checkpoint: crashAfter('create:records'),
              ),
              throwsA(isA<SimulatedCrash>()),
            );
            final result = await call(
              caller,
              alias: 'Pat',
              at: _t0 + tipperLeaseTtl.inMilliseconds + 1,
            );
            expect(result.outcome, LinkOutcome.created);
            expectIdentityConsistent(await readRoot(db));
          },
          skip: skip,
        );

        test(
          'a stranger who matches the same address still counts: refused as claimed, not resumed over them',
          () async {
            final data = halfCreated();
            (data['TipperPrivate'] as Map)['stranger'] = {
              'authuid': 'x@example.com',
              'logon': 'new@example.com',
              'tipperRole': 'tipper',
            };
            data['AllTippers'] = {
              'stranger': {'name': 'Stranger', 'logon': 'new@example.com'},
            };
            await seedRaw(data);
            await expectLater(
              call(callerToken(_uidA, 'new@example.com'), alias: 'Pat'),
              refusedAs(identityReasonClaimed),
            );
          },
          skip: skip,
        );
      },
    );

    group('creating: a changed intent never loses the claims it may have made', () {
      test(
        'after two crashed attempts under different aliases, a third leaves only its own claim',
        () async {
          await seed(IdentitySeed());
          final caller = callerToken(_uidA, 'new@example.com');
          final later = _t0 + tipperLeaseTtl.inMilliseconds + 1;

          // 1. "First" is claimed, then the process dies.
          await expectLater(
            call(
              caller,
              alias: 'First',
              checkpoint: crashAfter('create:alias'),
            ),
            throwsA(isA<SimulatedCrash>()),
          );
          // 2. "Second": the intent now names both keys, and the process dies BEFORE releasing "First".
          await expectLater(
            call(
              caller,
              alias: 'Second',
              at: later,
              checkpoint: crashAfter('create:intent'),
            ),
            throwsA(isA<SimulatedCrash>()),
          );
          var root = await readRoot(db);
          final named =
              ((root['CreateIntents'] as Map<String, Object?>)[_uidA]
                      as Map<String, Object?>)['aliasKeys']
                  as List<Object?>;
          expect(named.toSet(), {
            aliasIndexKey('First'),
            aliasIndexKey('Second'),
          }, reason: 'the intent still names the key that is still claimed');
          expect((root['AliasIndex'] as Map).keys, [aliasIndexKey('First')]);

          // 3. "Third" releases both earlier keys and claims only its own.
          final result = await call(caller, alias: 'Third', at: later * 2);
          root = await readRoot(db);
          expect((root['AliasIndex'] as Map).keys, [aliasIndexKey('Third')]);
          expect((root['AliasIndex'] as Map).values, [result.tipperId]);
          expectIdentityConsistent(root);
        },
        skip: skip,
      );

      test('the same for a changed login address', () async {
        await seed(IdentitySeed());
        // Attempt 1 under one address, crash after the login claim; attempt 2 under another.
        await expectLater(
          call(
            callerToken(_uidA, 'one@example.com'),
            alias: 'Pat',
            checkpoint: crashAfter('create:logon'),
          ),
          throwsA(isA<SimulatedCrash>()),
        );
        final later = _t0 + tipperLeaseTtl.inMilliseconds + 1;
        await call(
          callerToken(_uidA, 'two@example.com'),
          alias: 'Pat',
          at: later,
        );
        final root = await readRoot(db);
        expect((root['LogonIndex'] as Map).keys, [
          logonIndexKey('two@example.com'),
        ]);
        expectIdentityConsistent(root);
      }, skip: skip);

      test(
        'losing the alias to someone else still releases what earlier attempts claimed',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't9',
              name: 'Taken',
              identity: const SeedIdentity(
                authuid: _uidB,
                logon: 'b@example.com',
              ),
              flags: const SeedFlags(indexAccount: true),
            ),
          );
          final caller = callerToken(_uidA, 'new@example.com');
          await expectLater(
            call(
              caller,
              alias: 'First',
              checkpoint: crashAfter('create:alias'),
            ),
            throwsA(isA<SimulatedCrash>()),
          );

          await expectLater(
            call(
              caller,
              alias: 'Taken',
              at: _t0 + tipperLeaseTtl.inMilliseconds + 1,
            ),
            refusedAs(identityReasonAliasTaken),
          );
          final root = await readRoot(db);
          expect((root['AliasIndex'] as Map).keys, [
            aliasIndexKey('Taken'),
          ], reason: '"First" was released, only t9 keeps its own');
          expect(root['CreateIntents'], isNull);
          expect(
            root['LogonIndex'] as Map,
            hasLength(1),
            reason: 'the abandoned login claim went too',
          );
        },
        skip: skip,
      );
    });

    group('a crash in the middle of a login-address change, then a retry', () {
      for (final step in [
        'move:journalled',
        'move:claimed',
        'move:written',
        'move:released',
      ]) {
        test('after $step', () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                authuid: _uidA,
                logon: 'old@example.com',
              ),
              flags: const SeedFlags(indexAccount: true),
            ),
          );
          final caller = callerToken(_uidA, 'new@example.com');

          await expectLater(
            call(caller, checkpoint: crashAfter(step)),
            throwsA(isA<SimulatedCrash>()),
          );
          expectIdentityConsistent(await readRoot(db), allowPending: true);

          // By the time of the retry the address may already be stored as the new one; the
          // retry must still release the old claim and drop the journal, not take a shortcut.
          final result = await call(
            caller,
            at: _t0 + tipperLeaseTtl.inMilliseconds + 1,
          );
          expect(result.outcome, LinkOutcome.existing);
          final root = await readRoot(db);
          expect((root['LogonIndex'] as Map).keys, [
            logonIndexKey('new@example.com'),
          ]);
          expect(
            rowAt(root, 'TipperPrivate', 't1')['logon'],
            'new@example.com',
          );
          expectIdentityConsistent(root);
        }, skip: skip);
      }

      test(
        'a link by contact email that crashed after writing the new address finishes on retry',
        () async {
          await seed(
            IdentitySeed()..tipper(
              't1',
              name: 'Pat',
              identity: const SeedIdentity(
                logon: 'old.login@example.com',
                email: 'pat@example.com',
              ),
            ),
          );
          final caller = callerToken(_uidA, 'pat@example.com');
          await expectLater(
            call(caller, checkpoint: crashAfter('move:written')),
            throwsA(isA<SimulatedCrash>()),
          );

          final result = await call(
            caller,
            at: _t0 + tipperLeaseTtl.inMilliseconds + 1,
          );
          expect(result.tipperId, 't1');
          final root = await readRoot(db);
          expect((root['LogonIndex'] as Map).keys, [
            logonIndexKey('pat@example.com'),
          ]);
          expect(root['AuthIndex'], {_uidA: 't1'});
          expectIdentityConsistent(root);
        },
        skip: skip,
      );
    });

    group('caller token', () {
      test('reads the verified claims and nothing from the request', () {
        final token = CallerToken.fromClaims('u1', {
          'email': ' Pat@Example.com ',
          'email_verified': true,
          'picture': 'https://example.com/p.png',
          'firebase': {'sign_in_provider': 'google.com'},
        });
        expect(token.email, 'Pat@Example.com');
        expect(token.emailVerified, true);
        expect(token.signInProvider, 'google.com');
        expect(token.pictureUrl, 'https://example.com/p.png');
        expect(token.isAnonymous, false);
      });

      test('missing or odd claims are not trusted', () {
        final token = CallerToken.fromClaims('u1', {
          'email': 7,
          'email_verified': 'true',
          'picture': 'http://insecure.example.com/p.png',
          'firebase': 'nope',
        });
        expect(token.email, isNull);
        expect(token.emailVerified, false);
        expect(token.pictureUrl, isNull);
        expect(CallerToken.fromClaims('u1', null).emailVerified, false);
        expect(
          CallerToken.fromClaims('u1', {
            'firebase': {'sign_in_provider': 'anonymous'},
          }).isAnonymous,
          true,
        );
      });
    });
  });
}
