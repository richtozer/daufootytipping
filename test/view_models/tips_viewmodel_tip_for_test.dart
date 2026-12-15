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
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class MockGamesViewModel extends Mock implements GamesViewModel {}

class MockDatabaseReference extends Mock implements DatabaseReference {}

void main() {
  late TipsViewModel tipsViewModel;
  final Tipper tipper = Tipper(
    dbkey: 'tipper',
    compsPaidFor: const [],
    authuid: '',
    email: null,
    name: 'Tipper',
    tipperRole: TipperRole.tipper,
  );
  final DateTime kickoff = DateTime.now().toUtc().subtract(
    const Duration(hours: 1),
  );

  Game game({Scoring? scoring}) => Game(
    dbkey: 'nrl-01-001',
    league: League.nrl,
    homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
    awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
    location: 'Stadium',
    startTimeUTC: kickoff,
    fixtureRoundNumber: 1,
    fixtureMatchNumber: 1,
    scoring: scoring,
  );

  setUp(() {
    final MockGamesViewModel gamesViewModel = MockGamesViewModel();
    when(() => gamesViewModel.addListener(any())).thenReturn(null);
    when(() => gamesViewModel.removeListener(any())).thenReturn(null);
    tipsViewModel = TipsViewModel.forTipperGames(
      DAUComp(
        dbkey: 'comp',
        name: 'Comp',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
        daurounds: <DAURound>[],
      ),
      gamesViewModel,
      tipper,
      database: MockDatabaseReference(),
    );
  });

  tearDown(() => tipsViewModel.dispose());

  test('is null while the tips load, not a default tip', () {
    expect(tipsViewModel.tipFor(game(), tipper), isNull);
  });

  test('gives a default tip for a started game left untipped once loaded', () {
    tipsViewModel.setTipsForTest([]);

    expect(tipsViewModel.tipFor(game(), tipper)?.isDefaultTip(), isTrue);
  });

  test('binds the tip to the game as given, so it scores with its latest '
      'scores', () {
    tipsViewModel.setTipsForTest([
      Tip(
        tipper: tipper,
        game: game(scoring: Scoring(homeTeamScore: 0, awayTeamScore: 0)),
        tip: GameResult.b,
        submittedTimeUTC: kickoff.subtract(const Duration(days: 1)),
      ),
    ]);
    final Game latest = game(
      scoring: Scoring(homeTeamScore: 24, awayTeamScore: 6),
    );

    final Tip? tip = tipsViewModel.tipFor(latest, tipper);

    expect(tip?.tip, GameResult.b);
    expect(tip?.game.scoring?.homeTeamScore, 24);
  });
}
