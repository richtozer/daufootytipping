import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/services/round_stats_snapshot_parser.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _roundStatsJson({
  int? roundNumber,
  int aflPoints = 2,
  int nrlPoints = 4,
}) {
  final json = RoundStats(
    roundNumber: roundNumber ?? 1,
    aflPoints: aflPoints,
    aflMaxPoints: 4,
    aflMarginTips: 1,
    aflMarginUPS: 0,
    nrlPoints: nrlPoints,
    nrlMaxPoints: 6,
    nrlMarginTips: 2,
    nrlMarginUPS: 1,
    rank: 1,
    rankChange: 0,
    nrlTipsOutstanding: 0,
    aflTipsOutstanding: 0,
  ).toJson();
  if (roundNumber == null) {
    json.remove('roundNumber');
  }
  return json;
}

Tipper _tipper(String? dbkey, String name) => Tipper(
  dbkey: dbkey,
  authuid: 'auth-$name',
  email: '$name@example.com',
  logon: '$name@example.com',
  name: name,
  tipperRole: TipperRole.tipper,
  compsPaidFor: const [],
);

void main() {
  group('parseRoundStatsRowsFromSnapshot', () {
    test('parses one-based sparse lists into zero-based round indices', () {
      final rows = parseRoundStatsRowsFromSnapshot(<Object?>[
        <Object?, Object?>{'ignored': 'round-0'},
        <Object?, Object?>{'tipper-1': _roundStatsJson(roundNumber: 1)},
        'not-a-map',
        <Object?, Object?>{'tipper-1': _roundStatsJson(roundNumber: 3)},
      ]);

      expect(rows.keys, containsAll(<int>[0, 2]));
      expect(rows.containsKey(1), isFalse);
      expect(rows.containsKey(-1), isFalse);
    });

    test('parses map keys, ignoring non-numeric, zero, and non-map values', () {
      final rows = parseRoundStatsRowsFromSnapshot(<Object?, Object?>{
        '0': <Object?, Object?>{'tipper-1': _roundStatsJson(roundNumber: 0)},
        'bad': <Object?, Object?>{'tipper-1': _roundStatsJson(roundNumber: 1)},
        '1': 'not-a-map',
        '2': <Object?, Object?>{'tipper-1': _roundStatsJson(roundNumber: 2)},
        3: <Object?, Object?>{'tipper-1': _roundStatsJson(roundNumber: 3)},
      });

      expect(rows.keys.toList()..sort(), <int>[1, 2]);
    });

    test('returns empty map for unsupported snapshot types', () {
      expect(parseRoundStatsRowsFromSnapshot(null), isEmpty);
      expect(parseRoundStatsRowsFromSnapshot('invalid'), isEmpty);
      expect(parseRoundStatsRowsFromSnapshot(42), isEmpty);
    });
  });

  group('parseRoundStatsByTipperDbKey', () {
    test('parses tipper stats and applies fallbackRoundNumber', () {
      final parsed = parseRoundStatsByTipperDbKey(<String, Object?>{
        '2': <String, Object?>{
          'tipper-1': _roundStatsJson(
            roundNumber: null,
            aflPoints: 5,
            nrlPoints: 7,
          ),
        },
      });

      expect(parsed.keys, <int>[1]);
      final stats = parsed[1]?['tipper-1'];
      expect(stats, isNotNull);
      expect(stats?.roundNumber, 2);
      expect(stats?.aflPoints, 5);
      expect(stats?.nrlPoints, 7);
    });
  });

  group('relinkRoundStatsToCurrentTippers', () {
    test('relinks known tippers and drops missing or unsaved tippers', () {
      final alice = _tipper('tipper-1', 'Alice');
      final unsaved = _tipper(null, 'Unsaved');
      final rawStats = parseRoundStatsByTipperDbKey(<String, Object?>{
        '1': <String, Object?>{
          'tipper-1': _roundStatsJson(roundNumber: 1, aflPoints: 3),
          'tipper-missing': _roundStatsJson(roundNumber: 1, aflPoints: 9),
        },
      });

      final relinked = relinkRoundStatsToCurrentTippers(
        roundStatsByTipperDbKey: rawStats,
        tippers: <Tipper>[alice, unsaved],
      );

      expect(relinked[0]?.keys, <Tipper>[alice]);
      expect(relinked[0]?[alice]?.aflPoints, 3);
    });
  });
}
