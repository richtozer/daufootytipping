import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/services/daucomps_snapshot_handler.dart';
import 'package:test/test.dart';

void main() {
  group('DauCompsSnapshotHandler', () {
    Map<String, Object?> compJson(String name) => {
      p.compNameKey: name,
      p.aflFixtureJsonURLKey: 'https://example.com/afl',
      p.nrlFixtureJsonURLKey: 'https://example.com/nrl',
      p.combinedRoundsPath: [
        {
          p.roundStartDateKey: '2026-03-01T00:00:00Z',
          p.roundEndDateKey: '2026-03-02T00:00:00Z',
        },
      ],
    };

    test('applySnapshot refreshes active and selected comp pointers and flags relink', () {
      const handler = DauCompsSnapshotHandler();
      final initialCompA = DAUComp(
        dbkey: 'comp-a',
        name: 'Comp A',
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
      final initialCompB = DAUComp(
        dbkey: 'comp-b',
        name: 'Comp B',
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

      final outcome1 = handler.applySnapshot(
        rawValue: {
          'comp-a': compJson('Comp A renamed'),
          'comp-b': compJson('Comp B'),
        },
        currentComps: [initialCompA, initialCompB],
        activeComp: initialCompA,
        selectedComp: initialCompA,
      );

      expect(outcome1.comps, hasLength(2));
      expect(outcome1.activeComp?.name, 'Comp A renamed');
      expect(outcome1.selectedComp, same(outcome1.activeComp));
      expect(outcome1.compToRelink, same(outcome1.selectedComp));

      // Updating only comp-b does not request relink for selected comp-a.
      final outcome2 = handler.applySnapshot(
        rawValue: {
          'comp-a': compJson('Comp A renamed'),
          'comp-b': compJson('Comp B renamed'),
        },
        currentComps: outcome1.comps,
        activeComp: outcome1.activeComp,
        selectedComp: outcome1.selectedComp,
      );

      expect(outcome2.compToRelink, isNull);

      // Removing comp-a clears activeComp and selectedComp.
      final outcome3 = handler.applySnapshot(
        rawValue: {'comp-b': compJson('Comp B renamed')},
        currentComps: outcome2.comps,
        activeComp: outcome2.activeComp,
        selectedComp: outcome2.selectedComp,
      );

      expect(outcome3.activeComp, isNull);
      expect(outcome3.selectedComp, isNull);
      expect(outcome3.compToRelink, isNull);
    });

    test(
      'runWithProfiling runs process callback and rethrows errors',
      () async {
        const handler = DauCompsSnapshotHandler();
        var ran = false;
        await handler.runWithProfiling(
          exists: true,
          rawValue: {'comp-a': compJson('Comp A')},
          isFirstLoad: true,
          process: () async {
            ran = true;
            return 1;
          },
        );
        expect(ran, isTrue);

        await expectLater(
          handler.runWithProfiling(
            exists: false,
            rawValue: null,
            isFirstLoad: false,
            process: () async => throw StateError('boom'),
          ),
          throwsStateError,
        );
      },
    );
  });
}
