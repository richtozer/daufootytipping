import 'dart:async';

import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/admission.dart';
import 'package:dart_functions/identity/server_mode.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/identity_reasons.dart';
import 'package:test/test.dart';

import '../support/http_faults.dart';
import 'in_memory_rtdb.dart';

void main() {
  var rtdb = InMemoryRtdbClient();
  var database = rtdb.openDatabase();
  var log = <String>[];

  setUp(() {
    rtdb = InMemoryRtdbClient();
    database = rtdb.openDatabase();
    log = <String>[];
  });

  void setMode(String? mode) {
    if (mode == null) {
      rtdb.writeAt(identityModePath, null);
    } else {
      rtdb.writeAt('$identityModePath/mode', mode);
    }
  }

  Map<String, Object?> markers() {
    final raw = rtdb.readAt(inflightPath);
    return raw is Map ? Map<String, Object?>.from(raw) : <String, Object?>{};
  }

  Future<T> admitted<T>(
    Future<T> Function(Admission admission) body, {
    RestDatabase? on,
    Future<void> Function()? afterMarkerWritten,
    Duration writeSettleGrace = const Duration(milliseconds: 100),
  }) => runAdmitted<T>(
    database: on ?? database,
    callable: 'link-or-create-tipper',
    body: body,
    log: log.add,
    afterMarkerWritten: afterMarkerWritten,
    writeSettleGrace: writeSettleGrace,
  );

  _registerCoreAdmissionTests(() => log, setMode, markers, admitted);
  _registerFailureAndSettleTests(
    () => rtdb,
    () => log,
    setMode,
    markers,
    admitted,
  );
}

void _registerCoreAdmissionTests(
  List<String> Function() log,
  void Function(String? mode) setMode,
  Map<String, Object?> Function() markers,
  Future<T> Function<T>(
    Future<T> Function(Admission admission) body, {
    RestDatabase? on,
    Future<void> Function()? afterMarkerWritten,
    Duration writeSettleGrace,
  })
  admitted,
) {
  group('runAdmitted core behaviour (in-memory)', () {
    test(
      'writes marker before body, removes after, and logs start/end',
      () async {
        setMode('final');
        Map<String, Object?>? during;
        final opId = await admitted((admission) async {
          during = markers();
          return admission.operationId;
        });
        expect(during?.keys, [opId]);
        final stored = during?[opId] as Map<String, Object?>;
        expect(stored['callable'], 'link-or-create-tipper');
        expect(stored['startedAtMs'], isA<int>());
        expect(markers(), isEmpty);
        expect(
          log().first,
          '[identity] start op=$opId callable=link-or-create-tipper',
        );
        expect(
          log().last,
          '[identity] end op=$opId callable=link-or-create-tipper outcome=ok writesSettled=true uncertainWrites=0',
        );
      },
    );

    test('writes marker BEFORE mode is read', () async {
      setMode('final');
      Map<String, Object?>? seenAtModeRead;
      await admitted(
        (_) async {},
        afterMarkerWritten: () async => seenAtModeRead = markers(),
      );
      expect(seenAtModeRead, hasLength(1));
    });

    test(
      'removes marker when body throws and rethrows original error',
      () async {
        setMode('final');
        await expectLater(
          admitted(
            (_) async => throw AbortedError('busy', reason: identityReasonBusy),
          ),
          throwsA(isA<AbortedError>()),
        );
        expect(markers(), isEmpty);
        expect(log().last, contains('outcome=error'));
      },
    );

    test(
      'missing, off, or unknown mode refuses without running body',
      () async {
        for (final mode in <String?>[null, 'off', 'banana']) {
          setMode(mode);
          var ran = false;
          await expectLater(
            admitted((_) async => ran = true),
            throwsA(isA<FailedPreconditionError>()),
          );
          expect(ran, isFalse, reason: 'mode=$mode');
          expect(markers(), isEmpty);
          expect(log().last, contains('outcome=refused'));
        }
      },
    );

    test(
      'honours mode switch to off between marker write and mode read',
      () async {
        setMode('final');
        var ran = false;
        await expectLater(
          admitted(
            (_) async => ran = true,
            afterMarkerWritten: () async => setMode('off'),
          ),
          throwsA(isA<FailedPreconditionError>()),
        );
        expect(ran, isFalse);
        expect(markers(), isEmpty);
      },
    );
  });
}

void _registerFailureAndSettleTests(
  InMemoryRtdbClient Function() rtdb,
  List<String> Function() log,
  void Function(String? mode) setMode,
  Map<String, Object?> Function() markers,
  Future<T> Function<T>(
    Future<T> Function(Admission admission) body, {
    RestDatabase? on,
    Future<void> Function()? afterMarkerWritten,
    Duration writeSettleGrace,
  })
  admitted,
) {
  group('runAdmitted failures and unsettled writes (in-memory)', () {
    test('fails closed when marker write fails', () async {
      setMode('final');
      final failing = rtdb().openDatabase(
        wrap: (inner) => FailRequests(
          inner,
          (req) => req.method == 'PUT' && req.url.path.contains('/inflight/'),
        ),
      );
      var ran = false;
      await expectLater(
        admitted((_) async => ran = true, on: failing),
        throwsA(isA<UnavailableError>()),
      );
      expect(ran, isFalse);
      expect(log().single, contains('marker not written'));
    });

    test('fails closed when mode read fails and tidies marker', () async {
      setMode('final');
      final failing = rtdb().openDatabase(
        wrap: (inner) => FailRequests(
          inner,
          (req) =>
              req.method == 'GET' &&
              req.url.path.endsWith('/identity/mode.json'),
        ),
      );
      var ran = false;
      await expectLater(
        admitted((_) async => ran = true, on: failing),
        throwsA(isA<UnavailableError>()),
      );
      expect(ran, isFalse);
      expect(markers(), isEmpty);
    });

    test(
      'leaves marker behind if DELETE fails and returns body result',
      () async {
        setMode('final');
        final failing = rtdb().openDatabase(
          wrap: (inner) => FailRequests(
            inner,
            (req) =>
                req.method == 'DELETE' && req.url.path.contains('/inflight/'),
          ),
        );
        final result = await admitted((_) async => 'done', on: failing);
        expect(result, 'done');
        expect(markers(), hasLength(1));
        expect(
          log().any((line) => line.contains('marker left behind')),
          isTrue,
        );
      },
    );

    test(
      'keeps marker while write is unsettled, clears after it lands',
      () async {
        setMode('final');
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
          admitted(
            (_) async => gated.ref('/Scratch/x').set('late'),
            on: gated,
            writeSettleGrace: const Duration(milliseconds: 60),
          ),
          throwsA(isA<UnavailableError>()),
        );
        expect(
          log().any((line) => line.contains('writesSettled=false')),
          isTrue,
        );
        expect(log().any((line) => line.contains('marker kept')), isTrue);
        expect(markers(), hasLength(1));

        expect(held, isNotNull);
        held?.open();
        await eventually(() async => markers().isEmpty);
        expect(log().any((line) => line.contains('marker cleared')), isTrue);
      },
    );

    test('keeps marker when write ends with unknown outcome', () async {
      setMode('final');
      final lossy = rtdb().openDatabase(
        wrap: (inner) => LoseResponses(
          inner,
          (req) => req.method == 'PUT' && req.url.path.contains('/Scratch/'),
        ),
      );
      await expectLater(
        admitted(
          (_) async => lossy.ref('/Scratch/x').set('applied'),
          on: lossy,
        ),
        throwsA(anything),
      );
      expect(rtdb().readAt('/Scratch/x'), 'applied');
      expect(markers(), hasLength(1));
      expect(
        log().any(
          (line) =>
              line.contains('writesSettled=true') &&
              line.contains('uncertainWrites=1'),
        ),
        isTrue,
      );
      expect(
        log().any(
          (line) =>
              line.contains('marker kept') &&
              line.contains('without a confirmed outcome'),
        ),
        isTrue,
      );
    });

    test('tidies timed-out marker write in background once it lands', () async {
      setMode('final');
      HoldRequests? held;
      final gated = rtdb().openDatabase(
        requestTimeout: const Duration(milliseconds: 50),
        wrap: (inner) {
          final interceptor = HoldRequests(
            inner,
            (req) => req.method == 'PUT' && req.url.path.contains('/inflight/'),
          );
          held = interceptor;
          return interceptor;
        },
      );
      await expectLater(
        admitted((_) async {}, on: gated),
        throwsA(isA<UnavailableError>()),
      );
      expect(held, isNotNull);
      held?.open();
      await eventually(
        () async => log().any((line) => line.contains('marker cleared')),
      );
      expect(markers(), isEmpty);
    });
  });
}
