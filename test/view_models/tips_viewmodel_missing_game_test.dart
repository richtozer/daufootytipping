import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class MockGamesViewModel extends Mock implements GamesViewModel {}

class MockTippersViewModel extends Mock implements TippersViewModel {}

class MockDatabaseReference extends Mock implements DatabaseReference {}

/// A stored tip whose game is not in the fixture is kept as a null entry. The
/// tip queries skip it rather than fail on it.
void main() {
  late MockGamesViewModel gamesViewModel;
  late DAUComp comp;
  late Tipper tipper;
  late TipsViewModel tipsViewModel;

  Tip tipFor(String gameDbKey, GameResult result) => Tip(
    game: Game(
      dbkey: gameDbKey,
      league: League.nrl,
      homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
      awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
      location: 'Stadium',
      startTimeUTC: DateTime.utc(2026, 3, 10, 10),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
      scoring: Scoring(homeTeamScore: 30, awayTeamScore: 8),
    ),
    tipper: tipper,
    tip: result,
    submittedTimeUTC: DateTime.utc(2026, 3, 9),
  );

  setUp(() {
    gamesViewModel = MockGamesViewModel();
    when(() => gamesViewModel.addListener(any())).thenReturn(null);
    when(() => gamesViewModel.removeListener(any())).thenReturn(null);
    tipper = Tipper(
      dbkey: 'tipper-1',
      compsPaidFor: const [],
      authuid: 'auth-1',
      name: 'Tipper',
      email: 'tipper@example.com',
      tipperRole: TipperRole.tipper,
    );
    comp = DAUComp(
      dbkey: 'comp-2026',
      name: '2026',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl/2026'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl/2026'),
      daurounds: [
        DAURound(
          dAUroundNumber: 1,
          firstGameKickOffUTC: DateTime.utc(2026, 3, 1),
          lastGameKickOffUTC: DateTime.utc(2026, 3, 31, 23, 59, 59),
        ),
      ],
    );
    tipsViewModel = TipsViewModel.forTipper(
      MockTippersViewModel(),
      comp,
      gamesViewModel,
      tipper,
      database: MockDatabaseReference(),
      listenToTips: false,
    );
    tipsViewModel.setTipsForTest([
      tipFor('nrl-01-001', GameResult.b),
      null,
      // The only margin tip comes after the tip with no game.
      tipFor('nrl-01-002', GameResult.a),
    ]);
  });

  test('margin tips are counted past a tip with no game', () {
    expect(
      tipsViewModel.numberOfMarginTipsSubmittedForRoundAndLeague(
        comp.daurounds.first,
        League.nrl,
      ),
      1,
    );
  });

  test("a tipper's tips are listed past a tip with no game", () {
    expect(
      tipsViewModel.getTipsForTipper(tipper).map((tip) => tip?.game.dbkey),
      ['nrl-01-001', 'nrl-01-002'],
    );
  });
}
