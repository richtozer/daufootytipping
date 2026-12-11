import 'package:dart_functions/identity/claim_moves.dart';
import 'package:dart_functions/identity/faults.dart';
import 'package:dart_functions/identity/keys.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:test/test.dart';

import 'in_memory_rtdb.dart';

const int _t0 = 1700000000000;

Checkpoint _crashAfter(String step) =>
    (reached) async => reached == step ? throw SimulatedCrash(step) : null;

void main() {
  var rtdb = InMemoryRtdbClient();
  var db = rtdb.openDatabase();

  setUp(() {
    rtdb = InMemoryRtdbClient(
      initial: <String, Object?>{
        'AllTippers': <String, Object?>{
          't1': <String, Object?>{'name': 'Pat', 'authuid': 'uid1'},
          't2': <String, Object?>{'name': 'Sam', 'authuid': 'uid2'},
        },
        'TipperPrivate': <String, Object?>{
          't1': <String, Object?>{
            'authuid': 'uid1',
            'logon': 'pat@example.com',
          },
          't2': <String, Object?>{
            'authuid': 'uid2',
            'logon': 'sam@example.com',
          },
        },
        'AliasIndex': <String, Object?>{
          aliasIndexKey('Pat'): 't1',
          aliasIndexKey('Sam'): 't2',
        },
        'LogonIndex': <String, Object?>{
          logonIndexKey('pat@example.com'): 't1',
          logonIndexKey('sam@example.com'): 't2',
        },
      },
    );
    db = rtdb.openDatabase();
  });

  _registerAliasMoveTests(() => rtdb, () => db);
  _registerCrashAndLogonTests(() => rtdb, () => db);
}

void _registerAliasMoveTests(
  InMemoryRtdbClient Function() rtdb,
  RestDatabase Function() db,
) {
  group('performClaimMove alias moves (in-memory)', () {
    test(
      'claims new alias, writes name, releases old claim, drops journal',
      () async {
        await performClaimMove(
          db(),
          tipperId: 't1',
          target: ClaimMoveTarget(
            kind: ClaimKind.alias,
            toKey: aliasIndexKey('Patricia'),
            toValue: 'Patricia',
          ),
          nowMs: _t0,
        );
        expect(rtdb().readAt('/AliasIndex'), <String, Object?>{
          aliasIndexKey('Patricia'): 't1',
          aliasIndexKey('Sam'): 't2',
        });
        expect(rtdb().readAt('/AllTippers/t1/name'), 'Patricia');
        expect(rtdb().readAt('/ClaimMoves/t1'), isNull);
      },
    );

    test(
      'spelling change with same key keeps claim and updates name',
      () async {
        await performClaimMove(
          db(),
          tipperId: 't1',
          target: ClaimMoveTarget(
            kind: ClaimKind.alias,
            toKey: aliasIndexKey('PAT'),
            toValue: 'PAT',
          ),
          nowMs: _t0,
        );
        expect(rtdb().readAt('/AliasIndex/${aliasIndexKey('PAT')}'), 't1');
        expect(rtdb().readAt('/AllTippers/t1/name'), 'PAT');
      },
    );

    test(
      'conflict throws ClaimMoveConflict, drops journal, leaves state unchanged',
      () async {
        final beforeAlias = rtdb().readAt('/AliasIndex');
        final beforeName = rtdb().readAt('/AllTippers/t1/name');
        await expectLater(
          performClaimMove(
            db(),
            tipperId: 't1',
            target: ClaimMoveTarget(
              kind: ClaimKind.alias,
              toKey: aliasIndexKey('s a m'),
              toValue: 's a m',
            ),
            nowMs: _t0,
          ),
          throwsA(isA<ClaimMoveConflict>()),
        );
        expect(rtdb().readAt('/AliasIndex'), beforeAlias);
        expect(rtdb().readAt('/AllTippers/t1/name'), beforeName);
        expect(rtdb().readAt('/ClaimMoves/t1'), isNull);
      },
    );
  });
}

void _registerCrashAndLogonTests(
  InMemoryRtdbClient Function() rtdb,
  RestDatabase Function() db,
) {
  group('performClaimMove recovery and logon moves (in-memory)', () {
    for (final step in const [
      'move:journalled',
      'move:claimed',
      'move:written',
      'move:released',
    ]) {
      test('crash after $step is completed on retry', () async {
        await expectLater(
          performClaimMove(
            db(),
            tipperId: 't1',
            target: ClaimMoveTarget(
              kind: ClaimKind.alias,
              toKey: aliasIndexKey('Patricia'),
              toValue: 'Patricia',
            ),
            nowMs: _t0,
            checkpoint: _crashAfter(step),
          ),
          throwsA(isA<SimulatedCrash>()),
        );
        await performClaimMove(
          db(),
          tipperId: 't1',
          target: ClaimMoveTarget(
            kind: ClaimKind.alias,
            toKey: aliasIndexKey('Patricia'),
            toValue: 'Patricia',
          ),
          nowMs: _t0 + 1000,
        );
        expect(rtdb().readAt('/AliasIndex'), <String, Object?>{
          aliasIndexKey('Patricia'): 't1',
          aliasIndexKey('Sam'): 't2',
        });
        expect(rtdb().readAt('/AllTippers/t1/name'), 'Patricia');
        expect(rtdb().readAt('/ClaimMoves/t1'), isNull);
      });
    }

    test(
      'crash then retry with different alias finishes first move then second',
      () async {
        await expectLater(
          performClaimMove(
            db(),
            tipperId: 't1',
            target: ClaimMoveTarget(
              kind: ClaimKind.alias,
              toKey: aliasIndexKey('Patricia'),
              toValue: 'Patricia',
            ),
            nowMs: _t0,
            checkpoint: _crashAfter('move:claimed'),
          ),
          throwsA(isA<SimulatedCrash>()),
        );
        await performClaimMove(
          db(),
          tipperId: 't1',
          target: ClaimMoveTarget(
            kind: ClaimKind.alias,
            toKey: aliasIndexKey('Trish'),
            toValue: 'Trish',
          ),
          nowMs: _t0 + 1000,
        );
        expect(rtdb().readAt('/AliasIndex'), <String, Object?>{
          aliasIndexKey('Trish'): 't1',
          aliasIndexKey('Sam'): 't2',
        });
        expect(rtdb().readAt('/AllTippers/t1/name'), 'Trish');
      },
    );

    test(
      'logon move writes TipperPrivate only and releases old claim',
      () async {
        await performClaimMove(
          db(),
          tipperId: 't1',
          target: ClaimMoveTarget(
            kind: ClaimKind.logon,
            toKey: logonIndexKey('new@example.com'),
            toValue: 'new@example.com',
          ),
          nowMs: _t0,
        );
        expect(rtdb().readAt('/TipperPrivate/t1/logon'), 'new@example.com');
        expect(rtdb().readAt('/AllTippers/t1/logon'), isNull);
        expect(
          rtdb().readAt('/LogonIndex/${logonIndexKey('pat@example.com')}'),
          isNull,
        );
        expect(
          rtdb().readAt('/LogonIndex/${logonIndexKey('new@example.com')}'),
          't1',
        );
      },
    );

    test('finishPendingClaimMove drops conflicting pending journal', () async {
      rtdb().writeAt('/ClaimMoves/t1', <String, Object?>{
        'kind': 'alias',
        'fromKey': aliasIndexKey('Pat'),
        'toKey': aliasIndexKey('Sam'),
        'toValue': 'Sam',
        'startedAtMs': _t0,
      });
      await finishPendingClaimMove(db(), 't1', null);
      expect(rtdb().readAt('/ClaimMoves/t1'), isNull);
      expect(rtdb().readAt('/AliasIndex/${aliasIndexKey('Sam')}'), 't2');
    });
  });
}
