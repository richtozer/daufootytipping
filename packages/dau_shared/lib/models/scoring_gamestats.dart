/// Tipping distribution fractions across the five possible game outcomes.
class TipPercentages {
  final double? homeMargin;
  final double? home;
  final double? draw;
  final double? away;
  final double? awayMargin;

  /// Creates a [TipPercentages] value object with optional outcome fractions.
  const TipPercentages({
    this.homeMargin,
    this.home,
    this.draw,
    this.away,
    this.awayMargin,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    return other is TipPercentages &&
        other.homeMargin == homeMargin &&
        other.home == home &&
        other.draw == draw &&
        other.away == away &&
        other.awayMargin == awayMargin;
  }

  @override
  int get hashCode => Object.hash(homeMargin, home, draw, away, awayMargin);
}

class GameStatsEntry {
  double? percentageTippedHomeMargin;
  double? percentageTippedHome;
  double? percentageTippedDraw;
  double? percentageTippedAway;
  double? percentageTippedAwayMargin;
  double? averagePoints;
  int? averagePointsTipCount;

  // Constructor
  GameStatsEntry({
    TipPercentages percentages = const TipPercentages(),
    double? averagePoints,
    this.averagePointsTipCount,
  }) {
    // Reduce precision to 2 decimal places (technically 3 standard precision per original code reducePrecision)
    percentageTippedHomeMargin = reducePrecision(percentages.homeMargin);
    percentageTippedHome = reducePrecision(percentages.home);
    percentageTippedDraw = reducePrecision(percentages.draw);
    percentageTippedAway = reducePrecision(percentages.away);
    percentageTippedAwayMargin = reducePrecision(percentages.awayMargin);
    this.averagePoints = reducePrecision(averagePoints);
  }

  // Helper method to reduce precision
  double? reducePrecision(double? value) {
    return value != null ? double.parse(value.toStringAsFixed(3)) : null;
  }

  bool get hasCompleteStats =>
      percentageTippedHomeMargin != null &&
      percentageTippedHome != null &&
      percentageTippedDraw != null &&
      percentageTippedAway != null &&
      percentageTippedAwayMargin != null &&
      averagePoints != null &&
      averagePointsTipCount != null;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    return other is GameStatsEntry &&
        other.percentageTippedHomeMargin == percentageTippedHomeMargin &&
        other.percentageTippedHome == percentageTippedHome &&
        other.percentageTippedDraw == percentageTippedDraw &&
        other.percentageTippedAway == percentageTippedAway &&
        other.percentageTippedAwayMargin == percentageTippedAwayMargin &&
        other.averagePoints == averagePoints &&
        other.averagePointsTipCount == averagePointsTipCount;
  }

  @override
  int get hashCode {
    return percentageTippedHomeMargin.hashCode ^
        percentageTippedHome.hashCode ^
        percentageTippedDraw.hashCode ^
        percentageTippedAway.hashCode ^
        percentageTippedAwayMargin.hashCode ^
        averagePoints.hashCode ^
        averagePointsTipCount.hashCode;
  }

  // Method to convert instance into JSON
  Map<String, dynamic> toJson() {
    return {
      'pctTipA': percentageTippedHomeMargin,
      'pctTipB': percentageTippedHome,
      'pctTipC': percentageTippedDraw,
      'pctTipD': percentageTippedAway,
      'pctTipE': percentageTippedAwayMargin,
      'avgScore': averagePoints,
      'avgScoreTipCount': averagePointsTipCount,
    };
  }

  // Method to convert JSON into instance
  factory GameStatsEntry.fromJson(Map<String, dynamic> data) {
    return GameStatsEntry(
      percentages: TipPercentages(
        homeMargin: (data['pctTipA'] as num?)?.toDouble(),
        home: (data['pctTipB'] as num?)?.toDouble(),
        draw: (data['pctTipC'] as num?)?.toDouble(),
        away: (data['pctTipD'] as num?)?.toDouble(),
        awayMargin: (data['pctTipE'] as num?)?.toDouble(),
      ),
      averagePoints: (data['avgScore'] as num?)?.toDouble(),
      averagePointsTipCount: (data['avgScoreTipCount'] as num?)?.toInt(),
    );
  }
}
