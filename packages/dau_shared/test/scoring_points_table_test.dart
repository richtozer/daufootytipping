import 'package:dau_shared/models/league.dart';
import 'package:dau_shared/models/scoring.dart';
import 'package:test/test.dart';

/// The points a tip earns, by game result (rows) and tip (columns), in the
/// order a, b, c, d, e, z. Only a correctly tipped draw differs by league.
const _pointsByResult = <GameResult, List<int>>{
  GameResult.a: [4, 2, 0, 0, -2, 0],
  GameResult.b: [1, 2, 0, 0, -2, 0],
  GameResult.c: [0, 1, 0, 1, 0, 0],
  GameResult.d: [-2, 0, 0, 2, 1, 0],
  GameResult.e: [-2, 0, 0, 2, 4, 0],
  GameResult.z: [0, 0, 0, 0, 0, 0],
};

const _drawPoints = {League.nrl: 50, League.afl: 20};

void main() {
  for (final league in League.values) {
    test('${league.name} points for every result and tip', () {
      for (final result in GameResult.values) {
        for (final tip in GameResult.values) {
          final isCorrectDraw = result == GameResult.c && tip == GameResult.c;
          final expected = isCorrectDraw
              ? _drawPoints[league]
              : _pointsByResult[result]?[tip.index];
          expect(
            Scoring.getTipPointsCalculated(league, result, tip),
            expected,
            reason: 'result ${result.name}, tip ${tip.name}',
          );
        }
      }
    });
  }
}
