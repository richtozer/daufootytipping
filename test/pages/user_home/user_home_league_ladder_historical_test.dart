import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_league_ladder_historical.dart';
import 'package:flutter_test/flutter_test.dart';

Game _game({int? home, int? away}) => Game(
  dbkey: 'nrl-01-001',
  league: League.nrl,
  homeTeam: Team(dbkey: 'nrl-home', name: 'Home FC', league: League.nrl),
  awayTeam: Team(dbkey: 'nrl-away', name: 'Away FC', league: League.nrl),
  location: 'Stadium',
  startTimeUTC: DateTime.utc(2025, 4, 6),
  fixtureRoundNumber: 1,
  fixtureMatchNumber: 1,
  scoring: Scoring(homeTeamScore: home, awayTeamScore: away),
);

Tip _tip(Game game, GameResult result, {bool isDefault = false}) => Tip(
  game: game,
  tipper: Tipper(
    dbkey: 'tipper-1',
    compsPaidFor: const [],
    authuid: 'auth-1',
    email: 'tipper@example.com',
    name: 'Tipper',
    tipperRole: TipperRole.tipper,
  ),
  tip: result,
  submittedTimeUTC: isDefault
      ? DateTime.fromMicrosecondsSinceEpoch(0, isUtc: true)
      : DateTime.utc(2025, 4, 5),
);

void main() {
  group('matchupWinner', () {
    test('names the team with more points, and where it played', () {
      expect(matchupWinner(_game(home: 20, away: 10)), (
        name: 'Home FC',
        type: 'Home',
      ));
      expect(matchupWinner(_game(home: 10, away: 20)), (
        name: 'Away FC',
        type: 'Away',
      ));
    });

    test('says Draw for a draw and Unknown before the score is in', () {
      expect(matchupWinner(_game(home: 12, away: 12)), (
        name: 'Draw',
        type: 'Draw',
      ));
      expect(matchupWinner(_game(home: 12)), (
        name: 'Unknown',
        type: 'Unknown',
      ));
    });
  });

  group('tippedTeamName', () {
    final game = _game();

    test('names the team each result backs', () {
      expect(tippedTeamName(game, _tip(game, GameResult.a)), 'Home FC');
      expect(tippedTeamName(game, _tip(game, GameResult.b)), 'Home FC');
      expect(tippedTeamName(game, _tip(game, GameResult.c)), 'Draw');
      expect(tippedTeamName(game, _tip(game, GameResult.d)), 'Away FC');
      expect(tippedTeamName(game, _tip(game, GameResult.e)), 'Away FC');
    });

    test('is empty with no tip, the default tip, or no result', () {
      expect(tippedTeamName(game, null), isEmpty);
      expect(
        tippedTeamName(game, _tip(game, GameResult.a, isDefault: true)),
        isEmpty,
      );
      expect(tippedTeamName(game, _tip(game, GameResult.z)), isEmpty);
    });
  });
}
