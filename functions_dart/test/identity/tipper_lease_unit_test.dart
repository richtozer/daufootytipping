import 'dart:async';

import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/faults.dart';
import 'package:dart_functions/identity/leases.dart';
import 'package:dart_functions/identity/tipper_lease.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/identity_reasons.dart';
import 'package:test/test.dart';

import '../support/http_faults.dart';
import 'in_memory_rtdb.dart';

const int _t0 = 1700000000000;

void main() {
  var rtdb = InMemoryRtdbClient();
  var db = rtdb.openDatabase();

  setUp(() {
    rtdb = InMemoryRtdbClient();
    db = rtdb.openDatabase();
  });

  Object? lockOf() => rtdb.readAt('/IdentityLocks/t1');

  Future<T> holding<T>(
    String op,
    Future<T> Function() body, {
    RestDatabase? on,
    int at = _t0,
    Duration settleGrace = const Duration(milliseconds: 60),
  }) => withTipperLease(
    on ?? db,
    tipperId: 't1',
    operationId: op,
    nowMs: () => at,
    body: body,
    settleGrace: settleGrace,
  );

  _registerBasicLeaseTests(() => db, lockOf, holding);
  _registerHoldAndFenceTests(() => rtdb, lockOf, holding);
}

void _registerBasicLeaseTests(
  RestDatabase Function() db,
  Object? Function() lockOf,
  Future<T> Function<T>(
    String op,
    Future<T> Function() body, {
    RestDatabase? on,
    int at,
    Duration settleGrace,
  })
  holding,
) {
  group('withTipperLease basic lifecycle (in-memory)', () {
    test('releases lease immediately when work finishes cleanly', () async {
      final result = await holding('op-a', () async {
        await db().ref('/Scratch/x').set(1);
        return 'ok';
      });
      expect(result, 'ok');
      expect(lockOf(), isNull);
    });

    test('releases lease when body throws non-crash error', () async {
      await expectLater(
        holding('op-a', () async => throw StateError('boom')),
        throwsStateError,
      );
      expect(lockOf(), isNull);
    });

    test('leaves lease to expire after SimulatedCrash', () async {
      await expectLater(
        holding('op-a', () async => throw const SimulatedCrash('x')),
        throwsA(isA<SimulatedCrash>()),
      );
      expect(lockOf(), isNotNull);
    });

    test('refuses second operation while first holds live lease', () async {
      final release = Completer<void>();
      final first = holding('op-a', () => release.future);
      await eventually(() async => lockOf() != null);
      await expectLater(
        holding('op-b', () async {}),
        throwsA(
          isA<AbortedError>().having(
            (e) => e.details?.first['reason'],
            'reason',
            identityReasonBusy,
          ),
        ),
      );
      release.complete();
      await first;
      await holding('op-b', () async {});
    });
  });
}

void _registerHoldAndFenceTests(
  InMemoryRtdbClient Function() rtdb,
  Object? Function() lockOf,
  Future<T> Function<T>(
    String op,
    Future<T> Function() body, {
    RestDatabase? on,
    int at,
    Duration settleGrace,
  })
  holding,
) {
  group('withTipperLease unsettled writes and fence (in-memory)', () {
    test(
      'extends lease to unresolvedWriteHold while write is pending, then releases',
      () async {
        HoldRequests? held;
        final gated = rtdb().openDatabase(
          requestTimeout: const Duration(milliseconds: 50),
          wrap: (inner) {
            final interceptor = HoldRequests(
              inner,
              (req) =>
                  req.method == 'PUT' && req.url.path.contains('/Scratch/'),
            );
            held = interceptor;
            return interceptor;
          },
        );
        await expectLater(
          holding(
            'op-a',
            () async => gated.ref('/Scratch/x').set('late'),
            on: gated,
          ),
          throwsA(isA<UnavailableError>()),
        );
        final lease = Lease.tryParse(lockOf());
        expect(lease?.expiresAtMs, _t0 + unresolvedWriteHold.inMilliseconds);

        await expectLater(
          holding(
            'op-b',
            () async {},
            at: _t0 + tipperLeaseTtl.inMilliseconds + 60000,
          ),
          throwsA(isA<AbortedError>()),
        );

        expect(held, isNotNull);
        held?.open();
        await eventually(() async => lockOf() == null);
        await holding('op-b', () async {});
      },
    );

    test(
      'keeps lease until expiry when write ends with unknown outcome',
      () async {
        final lossy = rtdb().openDatabase(
          wrap: (inner) => LoseResponses(
            inner,
            (req) => req.method == 'PUT' && req.url.path.contains('/Scratch/'),
          ),
        );
        await expectLater(
          holding(
            'op-a',
            () async => lossy.ref('/Scratch/x').set('applied'),
            on: lossy,
          ),
          throwsA(anything),
        );
        expect(lockOf(), isNotNull);
        await expectLater(
          holding('op-b', () async {}),
          throwsA(isA<AbortedError>()),
        );
        await holding(
          'op-b',
          () async {},
          at: _t0 + tipperLeaseTtl.inMilliseconds + 1000,
        );
        expect(lockOf(), isNull);
      },
    );

    test(
      'write fence refuses writes inside leaseWriteMargin and restores outer fence',
      () async {
        var now = _t0;
        final dbA = rtdb().openDatabase();
        dbA.writes.fence = () {};
        final outerFence = dbA.writes.fence;
        await expectLater(
          withTipperLease(
            dbA,
            tipperId: 't1',
            operationId: 'op-a',
            nowMs: () => now,
            body: () async {
              now = _t0 + tipperLeaseTtl.inMilliseconds - 1000;
              await dbA.ref('/Scratch/x').set('too-late');
            },
          ),
          throwsA(isA<UnavailableError>()),
        );
        expect(rtdb().readAt('/Scratch/x'), isNull);
        expect(identical(dbA.writes.fence, outerFence), isTrue);
      },
    );
  });
}
