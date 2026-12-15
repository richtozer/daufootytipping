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
  late MockGamesViewModel gamesViewModel;
  late TipsViewModel tipsViewModel;
  final Tipper tipper = Tipper(
    dbkey: 'tipper',
    compsPaidFor: const [],
    authuid: '',
    email: null,
    name: 'Tipper',
    tipperRole: TipperRole.tipper,
  );
  final Game game = Game(
    dbkey: 'nrl-01-001',
    league: League.nrl,
    homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
    awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
    location: 'Stadium',
    startTimeUTC: DateTime.utc(2030, 3, 1, 9),
    fixtureRoundNumber: 1,
    fixtureMatchNumber: 1,
  );
  final Tip submitted = Tip(
    tipper: tipper,
    game: game,
    tip: GameResult.b,
    submittedTimeUTC: DateTime.utc(2030, 2, 28, 10, 0, 0),
  );
  const Duration shortLimit = Duration(milliseconds: 100);

  setUp(() {
    gamesViewModel = MockGamesViewModel();
    when(() => gamesViewModel.addListener(any())).thenReturn(null);
    when(() => gamesViewModel.removeListener(any())).thenReturn(null);
    tipsViewModel = TipsViewModel.forTipper(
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
      listenToTips: false,
    );
  });

  test('a tip already in the cache ends the wait at once', () async {
    tipsViewModel.setTipsForTest([submitted]);

    expect(
      await tipsViewModel.waitForTipUpdate(submitted, limit: shortLimit),
      isTrue,
    );
    tipsViewModel.dispose();
  });

  test('a tip that arrives while waiting ends the wait', () async {
    tipsViewModel.setTipsForTest([]);
    final Future<bool> wait = tipsViewModel.waitForTipUpdate(
      submitted,
      limit: const Duration(seconds: 5),
    );

    tipsViewModel.setTipsForTest([submitted]);

    expect(await wait, isTrue);
    tipsViewModel.dispose();
  });

  test('a tip that comes back with its kickoff moved ends the wait', () async {
    tipsViewModel.setTipsForTest([
      Tip(
        tipper: tipper,
        game: Game(
          dbkey: game.dbkey,
          league: game.league,
          homeTeam: game.homeTeam,
          awayTeam: game.awayTeam,
          location: game.location,
          startTimeUTC: game.startTimeUTC.add(const Duration(minutes: 5)),
          fixtureRoundNumber: game.fixtureRoundNumber,
          fixtureMatchNumber: game.fixtureMatchNumber,
        ),
        tip: submitted.tip,
        submittedTimeUTC: submitted.submittedTimeUTC,
      ),
    ]);

    expect(
      await tipsViewModel.waitForTipUpdate(submitted, limit: shortLimit),
      isTrue,
    );
    tipsViewModel.dispose();
  });

  test('an older tip for the game does not end the wait', () async {
    tipsViewModel.setTipsForTest([
      Tip(
        tipper: tipper,
        game: game,
        tip: GameResult.d,
        submittedTimeUTC: DateTime.utc(2030, 2, 27),
      ),
    ]);

    expect(
      await tipsViewModel.waitForTipUpdate(submitted, limit: shortLimit),
      isFalse,
    );
    tipsViewModel.dispose();
  });

  test('a tip that never arrives gives up after the limit', () async {
    tipsViewModel.setTipsForTest([]);

    expect(
      await tipsViewModel
          .waitForTipUpdate(submitted, limit: shortLimit)
          .timeout(const Duration(seconds: 2)),
      isFalse,
    );
    tipsViewModel.dispose();
  });

  test('disposing the view model ends the wait', () async {
    tipsViewModel.setTipsForTest([]);
    final Future<bool> wait = tipsViewModel.waitForTipUpdate(
      submitted,
      limit: const Duration(seconds: 5),
    );

    tipsViewModel.dispose();

    expect(await wait.timeout(const Duration(seconds: 2)), isFalse);
  });
}
