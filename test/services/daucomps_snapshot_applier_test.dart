import 'package:test/test.dart';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/services/daucomps_snapshot_applier.dart';
import 'package:daufootytipping/constants/paths.dart' as p;

void main() {
  Map<String, dynamic> compJson({
    required String name,
    required String aflUrl,
    required String nrlUrl,
    String? endAfl,
    String? endNrl,
    required List<Map<String, String>> rounds,
  }) {
    final m = <String, dynamic>{
      p.compNameKey: name,
      p.aflFixtureJsonURLKey: aflUrl,
      p.nrlFixtureJsonURLKey: nrlUrl,
      p.combinedRoundsPath: rounds,
    };
    if (endAfl != null) m[p.aflRegularCompEndDateUTCKey] = endAfl;
    if (endNrl != null) m[p.nrlRegularCompEndDateUTCKey] = endNrl;
    return m;
  }

  Map<String, String> round(String start, String end) => {
    p.roundStartDateKey: start,
    p.roundEndDateKey: end,
  };

  test('adds, updates, removes comps and marks relink when rounds change', () {
    final applier = const DauCompsSnapshotApplier();

    final existing = <DAUComp>[
      DAUComp(
        dbkey: 'a',
        name: 'Comp A',
        aflFixtureJsonURL: Uri.parse('https://afl-a'),
        nrlFixtureJsonURL: Uri.parse('https://nrl-a'),
        daurounds: [
          DAURound(
            dAUroundNumber: 1,
            firstGameKickOffUTC: DateTime.parse('2025-01-01T00:00:00Z'),
            lastGameKickOffUTC: DateTime.parse('2025-01-02T00:00:00Z'),
          ),
        ],
      ),
      DAUComp(
        dbkey: 'b',
        name: 'Comp B',
        aflFixtureJsonURL: Uri.parse('https://afl-b'),
        nrlFixtureJsonURL: Uri.parse('https://nrl-b'),
        daurounds: const [],
      ),
    ];

    final db = <String, dynamic>{
      'a': compJson(
        name: 'Comp A',
        aflUrl: 'https://afl-a',
        nrlUrl: 'https://nrl-a',
        rounds: [
          round('2025-01-01T00:00:00Z', '2025-01-02T00:00:00Z'),
          // add new second round
          round('2025-01-08T00:00:00Z', '2025-01-09T00:00:00Z'),
        ],
      ),
      // b removed from DB
      // c added as new comp
      'c': compJson(
        name: 'Comp C',
        aflUrl: 'https://afl-c',
        nrlUrl: 'https://nrl-c',
        rounds: [round('2025-02-01T00:00:00Z', '2025-02-02T00:00:00Z')],
      ),
    };

    final res = applier.apply(db, existing, null, existing.first);

    // b removed, c added, a retained
    expect(res.comps.map((c) => c.dbkey), containsAll(['a', 'c']));
    expect(res.comps.map((c) => c.dbkey), isNot(contains('b')));

    final compA = res.comps.firstWhere((c) => c.dbkey == 'a');
    expect(compA.daurounds.length, 2); // round added
    expect(res.compToRelink, same(compA));
  });

  test(
    'a comp without a database key is dropped and the rest keep their order',
    () {
      final applier = const DauCompsSnapshotApplier();
      DAUComp comp(String? dbkey, String name) => DAUComp(
        dbkey: dbkey,
        name: name,
        aflFixtureJsonURL: Uri.parse('https://afl-$name'),
        nrlFixtureJsonURL: Uri.parse('https://nrl-$name'),
        daurounds: const [],
      );
      final existing = <DAUComp>[
        comp('x', 'X'),
        comp(null, 'Unsaved'),
        comp('y', 'Y'),
      ];
      final db = {
        'y': compJson(
          name: 'Y',
          aflUrl: 'https://afl-Y',
          nrlUrl: 'https://nrl-Y',
          rounds: const [],
        ),
        'x': compJson(
          name: 'X',
          aflUrl: 'https://afl-X',
          nrlUrl: 'https://nrl-X',
          rounds: const [],
        ),
      };

      final res = applier.apply(db, existing, null, existing.first);

      expect(res.comps.map((c) => c.dbkey), ['x', 'y']);
      expect(res.comps.map((c) => c.name), isNot(contains('Unsaved')));
      expect(res.compToRelink, isNull);
    },
  );

  test('replacement on final field change triggers relink', () {
    final applier = const DauCompsSnapshotApplier();
    final existing = <DAUComp>[
      DAUComp(
        dbkey: 'x',
        name: 'Old Name',
        aflFixtureJsonURL: Uri.parse('https://afl-x'),
        nrlFixtureJsonURL: Uri.parse('https://nrl-x'),
        daurounds: const [],
      ),
    ];
    final db = {
      'x': compJson(
        name: 'New Name',
        aflUrl: 'https://afl-x',
        nrlUrl: 'https://nrl-x',
        rounds: const [],
      ),
    };
    final res = applier.apply(db, existing, null, existing.single);
    expect(res.compToRelink?.dbkey, 'x');
    expect(res.comps.firstWhere((c) => c.dbkey == 'x').name, 'New Name');
  });

  test('applies cutoff filter to remove late rounds when both leagues have a cutoff', () {
    final applier = const DauCompsSnapshotApplier();
    final existing = <DAUComp>[];
    final db = {
      'k': compJson(
        name: 'K',
        aflUrl: 'https://afl-k',
        nrlUrl: 'https://nrl-k',
        endAfl: '2025-01-09T00:00:00Z',
        endNrl: '2025-01-12T00:00:00Z',
        rounds: [
          round('2025-01-01T00:00:00Z', '2025-01-02T00:00:00Z'),
          // after cutoff
          round('2025-02-01T00:00:00Z', '2025-02-02T00:00:00Z'),
        ],
      ),
    };

    final res = applier.apply(db, existing, null, null);
    final compK = res.comps.firstWhere((c) => c.dbkey == 'k');
    expect(compK.daurounds.length, 1);
  });

  test('keeps late rounds when only one league has a cutoff', () {
    final applier = const DauCompsSnapshotApplier();
    final db = {
      'k': compJson(
        name: 'K',
        aflUrl: 'https://afl-k',
        nrlUrl: 'https://nrl-k',
        endAfl: '2025-01-09T00:00:00Z',
        rounds: [
          round('2025-01-01T00:00:00Z', '2025-01-02T00:00:00Z'),
          round('2025-02-01T00:00:00Z', '2025-02-02T00:00:00Z'),
        ],
      ),
    };

    final res = applier.apply(db, const [], null, null);
    final compK = res.comps.firstWhere((c) => c.dbkey == 'k');
    expect(compK.daurounds.length, 2);
  });

  test('snapshot update changing only roundEndDate updates lastGameKickOffUTC and marks relink', () {
    final applier = const DauCompsSnapshotApplier();
    final existing = <DAUComp>[
      DAUComp(
        dbkey: 'a',
        name: 'Comp A',
        aflFixtureJsonURL: Uri.parse('https://afl-a'),
        nrlFixtureJsonURL: Uri.parse('https://nrl-a'),
        daurounds: [
          DAURound(
            dAUroundNumber: 1,
            firstGameKickOffUTC: DateTime.utc(2025, 1, 1, 0, 0),
            lastGameKickOffUTC: DateTime.utc(2025, 1, 2, 0, 0),
          ),
        ],
      ),
    ];

    final db = <String, dynamic>{
      'a': compJson(
        name: 'Comp A',
        aflUrl: 'https://afl-a',
        nrlUrl: 'https://nrl-a',
        rounds: [round('2025-01-01T00:00:00Z', '2025-01-05T13:00:00Z')],
      ),
    };

    final res = applier.apply(db, existing, null, existing.single);
    final compA = res.comps.firstWhere((c) => c.dbkey == 'a');
    expect(
      compA.daurounds.single.lastGameKickOffUTC,
      DateTime.utc(2025, 1, 5, 13, 0),
    );
    expect(res.compToRelink, same(compA));
  });

  test('fixture and round updates arriving in either order produce identical game assignment and end dates', () {
    final applier = const DauCompsSnapshotApplier();
    final postponedKickoff = DateTime.utc(2025, 1, 4, 10, 0);
    final postponedGame = Game(
      dbkey: 'nrl-01-002',
      league: League.nrl,
      homeTeam: Team(dbkey: 'nrl-h', name: 'Home', league: League.nrl),
      awayTeam: Team(dbkey: 'nrl-a', name: 'Away', league: League.nrl),
      location: 'Suncorp',
      startTimeUTC: postponedKickoff,
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 2,
    );

    final initialDb = <String, dynamic>{
      'a': compJson(
        name: 'Comp A',
        aflUrl: 'https://afl-a',
        nrlUrl: 'https://nrl-a',
        rounds: [round('2025-01-01T00:00:00Z', '2025-01-02T00:00:00Z')],
      ),
    };
    final updatedDb = <String, dynamic>{
      'a': compJson(
        name: 'Comp A',
        aflUrl: 'https://afl-a',
        nrlUrl: 'https://nrl-a',
        rounds: [round('2025-01-01T00:00:00Z', '2025-01-04T13:00:00Z')],
      ),
    };

    // Order 1: fixture updates first, then roundEndDate snapshot arrives.
    var comp1 = applier.apply(initialDb, const [], null, null).comps.single;
    final assignBeforeRoundUpdate = postponedGame.getDAURound(comp1);
    comp1 = applier.apply(updatedDb, [comp1], null, null).comps.single;
    final assignAfterOrder1 = postponedGame.getDAURound(comp1);

    // Order 2: roundEndDate snapshot arrives first, then fixture game arrives.
    var comp2 = applier.apply(initialDb, const [], null, null).comps.single;
    comp2 = applier.apply(updatedDb, [comp2], null, null).comps.single;
    final assignAfterOrder2 = postponedGame.getDAURound(comp2);

    expect(assignBeforeRoundUpdate?.dAUroundNumber, 1);
    expect(assignAfterOrder1?.dAUroundNumber, 1);
    expect(assignAfterOrder2?.dAUroundNumber, 1);
    expect(
      comp1.daurounds.single.lastGameKickOffUTC,
      comp2.daurounds.single.lastGameKickOffUTC,
    );
    expect(
      comp1.daurounds.single.lastGameKickOffUTC,
      DateTime.utc(2025, 1, 4, 13, 0),
    );
  });

  group('active and selected comps', () {
    Map<String, Object?> namedJson(String name) => compJson(
      name: name,
      aflUrl: 'https://example.com/afl',
      nrlUrl: 'https://example.com/nrl',
      rounds: [round('2026-03-01T00:00:00Z', '2026-03-02T00:00:00Z')],
    );
    DAUComp comp(String dbkey, String name) => DAUComp(
      dbkey: dbkey,
      name: name,
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: [
        DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 1),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 2),
        ),
      ],
    );

    test('are found again among the new comps, and the selected one is '
        'relinked only when it changed', () {
      const applier = DauCompsSnapshotApplier();
      final compA = comp('comp-a', 'Comp A');

      final renamed = applier.apply(
        {'comp-a': namedJson('Comp A renamed'), 'comp-b': namedJson('Comp B')},
        [compA, comp('comp-b', 'Comp B')],
        compA,
        compA,
      );
      expect(renamed.comps, hasLength(2));
      expect(renamed.activeComp?.name, 'Comp A renamed');
      expect(renamed.selectedComp, same(renamed.activeComp));
      expect(renamed.compToRelink, same(renamed.selectedComp));

      final otherChanged = applier.apply(
        {
          'comp-a': namedJson('Comp A renamed'),
          'comp-b': namedJson('Comp B renamed'),
        },
        renamed.comps,
        renamed.activeComp,
        renamed.selectedComp,
      );
      expect(otherChanged.selectedComp, same(renamed.selectedComp));
      expect(otherChanged.compToRelink, isNull);

      final removed = applier.apply(
        {'comp-b': namedJson('Comp B renamed')},
        otherChanged.comps,
        otherChanged.activeComp,
        otherChanged.selectedComp,
      );
      expect(removed.activeComp, isNull);
      expect(removed.selectedComp, isNull);
      expect(removed.compToRelink, isNull);
    });

    test('an empty path leaves no comps and none active or selected', () {
      final compA = comp('comp-a', 'Comp A');
      final outcome = const DauCompsSnapshotApplier().apply(
        null,
        [compA],
        compA,
        compA,
        firstLoad: true,
      );
      expect(outcome.comps, isEmpty);
      expect(outcome.activeComp, isNull);
      expect(outcome.selectedComp, isNull);
    });

    test('a snapshot it cannot read is rethrown', () {
      expect(
        () => const DauCompsSnapshotApplier().apply(
          'not a map',
          const [],
          null,
          null,
        ),
        throwsA(isA<TypeError>()),
      );
    });
  });
}
