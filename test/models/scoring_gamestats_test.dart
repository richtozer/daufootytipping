import 'package:test/test.dart';

import 'package:daufootytipping/models/scoring_gamestats.dart';

void main() {
  group('GameStatsEntry', () {
    test('reducePrecision rounds to 3 decimals and preserves nulls', () {
      final e = GameStatsEntry(
        percentages: const TipPercentages(
          homeMargin: 0.123456,
          home: 1.23456,
          draw: null,
          away: 3.1415926,
          awayMargin: 2.7182818,
        ),
        averagePoints: 10.98765,
        averagePointsTipCount: 12,
      );

      expect(e.percentageTippedHomeMargin, 0.123);
      expect(e.percentageTippedHome, 1.235);
      expect(e.percentageTippedDraw, isNull);
      expect(e.percentageTippedAway, 3.142);
      expect(e.percentageTippedAwayMargin, 2.718);
      expect(e.averagePoints, 10.988);
      expect(e.averagePointsTipCount, 12);
    });

    test('toJson/fromJson maps all fields', () {
      final e = GameStatsEntry(
        percentages: const TipPercentages(
          homeMargin: 0.1,
          home: 0.2,
          draw: 0.3,
          away: 0.4,
          awayMargin: 0.5,
        ),
        averagePoints: 1.0,
        averagePointsTipCount: 42,
      );
      final json = e.toJson();
      final from = GameStatsEntry.fromJson(json);

      expect(from, equals(e));
    });

    test('hasCompleteStats requires every backend field and accepts zero', () {
      expect(GameStatsEntry().hasCompleteStats, isFalse);
      expect(
        GameStatsEntry(
          percentages: const TipPercentages(
            homeMargin: 0,
            home: 0,
            draw: 0,
            away: 0,
            awayMargin: 0,
          ),
          averagePoints: 0,
          averagePointsTipCount: 0,
        ).hasCompleteStats,
        isTrue,
      );
    });

    test('equality holds when fields match', () {
      final a = GameStatsEntry(percentages: const TipPercentages(home: 1.0));
      final b = GameStatsEntry(percentages: const TipPercentages(home: 1.0));
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });
  });
}
