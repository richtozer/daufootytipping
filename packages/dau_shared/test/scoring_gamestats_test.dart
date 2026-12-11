import 'package:dau_shared/dau_shared.dart';
import 'package:test/test.dart';

void main() {
  group('TipPercentages', () {
    test('equality and hashCode reflect field values', () {
      const a = TipPercentages(
        homeMargin: 0.1,
        home: 0.2,
        draw: 0.3,
        away: 0.25,
        awayMargin: 0.15,
      );
      const b = TipPercentages(
        homeMargin: 0.1,
        home: 0.2,
        draw: 0.3,
        away: 0.25,
        awayMargin: 0.15,
      );
      const c = TipPercentages(
        homeMargin: 0.1,
        home: 0.2,
        draw: 0.3,
        away: 0.25,
        awayMargin: 0.20,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });

  group('GameStatsEntry', () {
    test('reducePrecision rounds to 3 decimal places and preserves null', () {
      final entry = GameStatsEntry(
        percentages: const TipPercentages(
          homeMargin: 0.12345,
          home: 0.23456,
          draw: null,
          away: 0.34567,
          awayMargin: 0.45649,
        ),
        averagePoints: 2.3456,
        averagePointsTipCount: 10,
      );

      expect(entry.percentageTippedHomeMargin, equals(0.123));
      expect(entry.percentageTippedHome, equals(0.235));
      expect(entry.percentageTippedDraw, isNull);
      expect(entry.percentageTippedAway, equals(0.346));
      expect(entry.percentageTippedAwayMargin, equals(0.456));
      expect(entry.averagePoints, equals(2.346));
      expect(entry.averagePointsTipCount, equals(10));
    });

    test('hasCompleteStats requires all 7 fields', () {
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

      expect(
        GameStatsEntry(
          percentages: const TipPercentages(
            home: 0,
            draw: 0,
            away: 0,
            awayMargin: 0,
          ),
          averagePoints: 0,
          averagePointsTipCount: 0,
        ).hasCompleteStats,
        isFalse,
      );
      expect(
        GameStatsEntry(
          percentages: const TipPercentages(
            homeMargin: 0,
            draw: 0,
            away: 0,
            awayMargin: 0,
          ),
          averagePoints: 0,
          averagePointsTipCount: 0,
        ).hasCompleteStats,
        isFalse,
      );
      expect(
        GameStatsEntry(
          percentages: const TipPercentages(
            homeMargin: 0,
            home: 0,
            away: 0,
            awayMargin: 0,
          ),
          averagePoints: 0,
          averagePointsTipCount: 0,
        ).hasCompleteStats,
        isFalse,
      );
      expect(
        GameStatsEntry(
          percentages: const TipPercentages(
            homeMargin: 0,
            home: 0,
            draw: 0,
            awayMargin: 0,
          ),
          averagePoints: 0,
          averagePointsTipCount: 0,
        ).hasCompleteStats,
        isFalse,
      );
      expect(
        GameStatsEntry(
          percentages: const TipPercentages(
            homeMargin: 0,
            home: 0,
            draw: 0,
            away: 0,
          ),
          averagePoints: 0,
          averagePointsTipCount: 0,
        ).hasCompleteStats,
        isFalse,
      );
      expect(
        GameStatsEntry(
          percentages: const TipPercentages(
            homeMargin: 0,
            home: 0,
            draw: 0,
            away: 0,
            awayMargin: 0,
          ),
          averagePointsTipCount: 0,
        ).hasCompleteStats,
        isFalse,
      );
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
        ).hasCompleteStats,
        isFalse,
      );
    });

    test(
      'toJson and fromJson round-trip all fields and handle partial data',
      () {
        final full = GameStatsEntry(
          percentages: const TipPercentages(
            homeMargin: 0.1,
            home: 0.2,
            draw: 0.3,
            away: 0.25,
            awayMargin: 0.15,
          ),
          averagePoints: 1.75,
          averagePointsTipCount: 12,
        );
        expect(
          full.toJson(),
          equals({
            'pctTipA': 0.1,
            'pctTipB': 0.2,
            'pctTipC': 0.3,
            'pctTipD': 0.25,
            'pctTipE': 0.15,
            'avgScore': 1.75,
            'avgScoreTipCount': 12,
          }),
        );
        expect(GameStatsEntry.fromJson(full.toJson()), equals(full));

        final partial = GameStatsEntry.fromJson({
          'avgScore': 2,
          'avgScoreTipCount': 4.0,
        });
        expect(partial.percentageTippedHomeMargin, isNull);
        expect(partial.averagePoints, equals(2.0));
        expect(partial.averagePointsTipCount, equals(4));
        expect(partial.hasCompleteStats, isFalse);
      },
    );

    test('equality and hashCode reflect field values', () {
      final a = GameStatsEntry(
        percentages: const TipPercentages(homeMargin: 0.1, home: 0.2),
        averagePoints: 1.5,
        averagePointsTipCount: 3,
      );
      final b = GameStatsEntry(
        percentages: const TipPercentages(homeMargin: 0.1, home: 0.2),
        averagePoints: 1.5,
        averagePointsTipCount: 3,
      );
      final c = GameStatsEntry(
        percentages: const TipPercentages(homeMargin: 0.1, home: 0.2),
        averagePoints: 1.6,
        averagePointsTipCount: 3,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });
}
