import 'package:dart_functions/errors.dart';
import 'package:dart_functions/identity/backend_tippers.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/dau_shared.dart';
import 'package:firebase_dart/database.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import '../support/tipper_view.dart';

class _Snapshot extends Fake implements DataSnapshot {
  _Snapshot(this.value);

  @override
  final Object? value;
}

class _Ref extends Fake implements RestDatabaseReference {
  _Ref(this._value);

  final Object? _value;

  @override
  Future<DataSnapshot> once() async => _Snapshot(_value);
}

/// The two calls the backend loaders make on the database:
/// `ref(path).once()` and `.value`.
class _Database extends Fake implements RestDatabase {
  _Database(this._root);

  final Map<String, Object?> _root;

  @override
  RestDatabaseReference ref(String path) {
    Object? node = _root;
    for (final segment in path.split('/').where((s) => s.isNotEmpty)) {
      node = node is Map ? node[segment] : null;
    }
    return _Ref(node);
  }
}

Map<String, Object?> _publicFields(Map<String, Object?> full) => {
  for (final field in tipperPublicFieldNames)
    if (full.containsKey(field)) field: full[field],
};

Map<String, Object?> _privateFields(Map<String, Object?> full) => {
  for (final field in tipperPrivateFieldNames)
    if (full.containsKey(field)) field: full[field],
};

const String _publicNode = 'AllTippers';
const String _privateNode = 'TipperPrivate';

final Map<String, Map<String, Object?>> _tippers = {
  'paid': {
    'name': 'Paid Pat',
    'photoURL': 'https://example.com/pat.png',
    'compsParticipatedIn': ['comp-1', 'comp-2'],
    'authuid': 'auth-paid',
    'tipperRole': 'admin',
    'email': 'pat@example.com',
    'logon': 'pat.login@example.com',
    'isAnonymous': false,
    'acctCreatedUTC': '2025-02-01T03:04:05.000Z',
    'acctLoggedOnUTC': '2026-03-01T04:05:06.000Z',
  },
  'anon': {
    'name': 'Guest',
    'authuid': 'auth-anon',
    'tipperRole': 'tipper',
    'isAnonymous': true,
  },
  'unpaid': {
    'name': 'Unpaid Uma',
    'authuid': 'auth-unpaid',
    'tipperRole': 'tipper',
    'email': 'uma@example.com',
    'isAnonymous': false,
  },
};

/// The public record holds only the public fields, the private record the rest.
_Database _splitShape() => _Database({
  _publicNode: {
    for (final entry in _tippers.entries) entry.key: _publicFields(entry.value),
  },
  _privateNode: {
    for (final entry in _tippers.entries)
      entry.key: _privateFields(entry.value),
  },
});

/// The fixture record for [key], which the test needs to exist.
Map<String, Object?> _fixture(String key) =>
    _tippers[key] ?? fail('No tipper fixture $key');

Future<Map<String, Map<String, Object?>>> _loadAll(_Database db) async => {
  for (final tipper in await loadBackendTippers(db))
    tipper.dbkey ?? fail('A loaded tipper has no database key'): tipperView(
      tipper,
    ),
};

void main() {
  group('mergeTipperRecords', () {
    test('an identity field left in the public record is ignored', () {
      final merged = mergeTipperRecords(
        {'name': 'Pat', 'isAnonymous': false, 'email': 'old@example.com'},
        {'isAnonymous': true},
      );
      expect(merged, {'name': 'Pat', 'isAnonymous': true});
    });

    test('the private record supplies the identity fields', () {
      final merged = mergeTipperRecords(
        {
          'name': 'Pat',
          'compsParticipatedIn': ['comp-1'],
        },
        {'isAnonymous': true, 'authuid': 'auth-pat', 'tipperRole': 'admin'},
      );
      expect(merged, {
        'name': 'Pat',
        'compsParticipatedIn': ['comp-1'],
        'isAnonymous': true,
        'authuid': 'auth-pat',
        'tipperRole': 'admin',
      });
    });

    test(
      'a missing or malformed private record leaves the public one as it is',
      () {
        expect(mergeTipperRecords({'name': 'Pat'}, null), {'name': 'Pat'});
        expect(mergeTipperRecords({'name': 'Pat'}, 'oops'), {'name': 'Pat'});
      },
    );

    test('only the private field names are ever copied across', () {
      final merged = mergeTipperRecords(
        {'name': 'Pat'},
        {
          'name': 'Someone else',
          'compsParticipatedIn': ['comp-9'],
          'stray': 1,
        },
      );
      expect(merged, {'name': 'Pat'});
    });
  });

  group('loadBackendTippers', () {
    test('the public and private records are read together', () async {
      final tippers = await _loadAll(_splitShape());
      expect(tippers.keys, ['paid', 'anon', 'unpaid']);
      final paid = (await loadBackendTippers(
        _splitShape(),
      )).firstWhere((tipper) => tipper.dbkey == 'paid');
      expect(paid.name, 'Paid Pat');
      expect(paid.authuid, 'auth-paid');
      expect(paid.tipperRole, TipperRole.admin);
      expect(paid.email, 'pat@example.com');
      expect(tippers['paid']?['compsPaidFor'], ['comp-1', 'comp-2']);
    });

    test('an anonymous tipper stays anonymous and paid', () async {
      final tippers = await _loadAll(_splitShape());
      expect(tippers['anon']?['isAnonymous'], true);
      final anonymous = (await loadBackendTippers(
        _splitShape(),
      )).firstWhere((tipper) => tipper.dbkey == 'anon');
      expect(anonymous.paidForComp(null), true);
    });

    test('without the private record a tipper reads as ordinary', () async {
      final withoutPrivate = _Database({
        _publicNode: {
          for (final entry in _tippers.entries)
            entry.key: _publicFields(entry.value),
        },
      });
      final tippers = await _loadAll(withoutPrivate);
      expect(tippers['anon']?['isAnonymous'], false);
    });

    test('a stale identity field in the public record is ignored', () async {
      final records = Map<String, Object?>.of(_tippers);
      records['anon'] = {..._fixture('anon'), 'isAnonymous': false};
      final db = _Database({
        _publicNode: records,
        _privateNode: {
          for (final entry in _tippers.entries)
            entry.key: _privateFields(entry.value),
        },
      });
      expect((await _loadAll(db))['anon']?['isAnonymous'], true);
    });

    test('no tippers, no public list or a non-record entry', () async {
      expect(await loadBackendTippers(_Database({})), isEmpty);
      expect(
        await loadBackendTippers(
          _Database({
            _publicNode: {'bad': 'not a record'},
          }),
        ),
        isEmpty,
      );
    });

    test('a private record with no public record is not a tipper', () async {
      final db = _Database({
        _publicNode: {'paid': _publicFields(_fixture('paid'))},
        _privateNode: {
          'paid': _privateFields(_fixture('paid')),
          'orphan': {'authuid': 'auth-orphan', 'isAnonymous': true},
        },
      });
      expect((await _loadAll(db)).keys, ['paid']);
    });

    test(
      'an unknown role or a stray type is an ordinary tipper, not a crash',
      () async {
        final db = _Database({
          _publicNode: {
            'odd': {'name': 'Odd', 'compsParticipatedIn': 'comp-1'},
          },
          _privateNode: {
            'odd': {'tipperRole': 'superuser', 'isAnonymous': 'yes'},
          },
        });
        final odd = (await loadBackendTippers(db)).single;
        expect(odd.tipperRole, TipperRole.tipper);
        expect(odd.isAnonymous, false);
        expect(odd.compsPaidFor, isEmpty);
      },
    );

    test('compsParticipatedIn may be a list or a map of keys', () async {
      final db = _Database({
        _publicNode: {
          'list': {
            'name': 'L',
            'compsParticipatedIn': ['a', ' b ', ''],
          },
          'map': {
            'name': 'M',
            'compsParticipatedIn': {'0': 'c', '1': 'd'},
          },
        },
      });
      final byKey = await _loadAll(db);
      expect(byKey['list']?['compsPaidFor'], ['a', 'b']);
      expect(byKey['map']?['compsPaidFor'], ['c', 'd']);
    });
  });

  group('loadBackendTipper', () {
    test('reads one tipper from both records', () async {
      final anonymous = await loadBackendTipper(_splitShape(), 'anon');
      expect(anonymous.isAnonymous, true);
      expect(anonymous.authuid, 'auth-anon');
      expect(tipperView(anonymous), (await _loadAll(_splitShape()))['anon']);
    });

    test('a missing tipper is a not-found error', () async {
      await expectLater(
        loadBackendTipper(_splitShape(), 'nobody'),
        throwsA(isA<NotFoundError>()),
      );
    });

    test('a private record alone is not enough to find a tipper', () async {
      final db = _Database({
        _privateNode: {
          'orphan': {'authuid': 'auth-orphan'},
        },
      });
      await expectLater(
        loadBackendTipper(db, 'orphan'),
        throwsA(isA<NotFoundError>()),
      );
    });
  });
}
