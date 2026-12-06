import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/server_mode.dart';
import 'package:dau_shared/constants/identity_reasons.dart';
import 'package:test/test.dart';

/// The reason carried in an error's `details`, as the client will see it.
String? _reasonOf(Object error) {
  final details = (error as dynamic).details as List<Map<String, Object?>>?;
  return details?.single['reason'] as String?;
}

void main() {
  group('reading the stored mode', () {
    test('only an exact known mode is believed; everything else is off', () {
      for (final bad in [
        null,
        '',
        'OFF',
        'Final',
        'on',
        'final ',
        // The retired migration modes now read as off.
        'pilot',
        'coexist',
        'freeze',
        7,
        true,
        {},
      ]) {
        expect(
          ServerModeConfig.parse(mode: bad).mode,
          IdentityMode.off,
          reason: '$bad',
        );
      }
      expect(ServerModeConfig.parse(mode: 'off').mode, IdentityMode.off);
      expect(
        ServerModeConfig.parse(mode: 'final').mode,
        IdentityMode.finalShape,
      );
    });

    test('only off needs a drain', () {
      expect(
        [
          for (final mode in IdentityMode.values)
            if (mode.needsDrain) mode,
        ],
        [IdentityMode.off],
      );
    });

    test('the stored strings are the contract with the owner tool', () {
      expect(
        [for (final mode in IdentityMode.values) mode.wire],
        ['off', 'final'],
      );
      expect(identityModePath, '/ServerConfig/identity');
      expect(inflightPath, '/ServerConfig/identity/inflight');
    });
  });

  group('admission by mode', () {
    test('off refuses everyone, as not available', () {
      expect(
        () => checkAdmission(const ServerModeConfig(mode: IdentityMode.off)),
        throwsA(
          isA<FailedPreconditionError>().having(
            _reasonOf,
            'reason',
            identityReasonNotAvailable,
          ),
        ),
      );
    });

    test('final admits everyone', () {
      checkAdmission(const ServerModeConfig(mode: IdentityMode.finalShape));
    });

    test('a refusal reaches the client as a structured ErrorInfo detail', () {
      try {
        checkAdmission(const ServerModeConfig.off());
        fail('expected a refusal');
      } on FailedPreconditionError catch (error) {
        expect(error.statusCode, 400);
        expect(error.status, 'FAILED_PRECONDITION');
        expect(
          error.toJson()['error'],
          containsPair('details', [
            {
              '@type': 'type.googleapis.com/google.rpc.ErrorInfo',
              'reason': 'not_available',
              'domain': identityErrorDomain,
            },
          ]),
        );
      }
    });
  });

  test('the timing constants agree: hard timeout, margin and stale age', () {
    expect(mutatingCallableTimeout + staleMarkerMargin, staleMarkerAfter);
    expect(staleMarkerAfter, const Duration(seconds: 90));
  });
}
