import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_round_leagueheader_listtile.dart';
import 'package:daufootytipping/services/stats_standings_calculator.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_kickoff_countdown.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class MockStatsViewModel extends Mock implements StatsViewModel {}

class MockTipsViewModel extends Mock implements TipsViewModel {}

void main() {
  testWidgets('masks rank change when no game has a known result', (
    tester,
  ) async {
    await _pumpHeader(
      tester,
      _Header(hasScoredGame: false, rank: 1, rankChange: 4),
    );

    expect(find.text('Rank: ?  '), findsOneWidget);
    expect(find.text('Rank: 1  '), findsNothing);
    expect(find.byIcon(Icons.sync_alt), findsOneWidget);
    expect(
      tester.widget<Icon>(find.byIcon(Icons.sync_alt)).color,
      Colors.green,
    );
    expect(find.byIcon(Icons.arrow_upward), findsNothing);
    expect(find.text('?'), findsOneWidget);
    expect(find.text('4'), findsNothing);
  });

  for (final testCase
      in <({String description, int rankChange, IconData icon, Color color})>[
        (
          description: 'positive',
          rankChange: 4,
          icon: Icons.arrow_upward,
          color: Colors.green,
        ),
        (
          description: 'negative',
          rankChange: -4,
          icon: Icons.arrow_downward,
          color: Colors.red,
        ),
        (
          description: 'unchanged',
          rankChange: 0,
          icon: Icons.sync_alt,
          color: Colors.green,
        ),
      ]) {
    testWidgets('shows ${testCase.description} rank change after scoring', (
      tester,
    ) async {
      await _pumpHeader(
        tester,
        _Header(hasScoredGame: true, rank: 3, rankChange: testCase.rankChange),
      );

      expect(find.text('Rank: 3  '), findsOneWidget);
      expect(find.text('${testCase.rankChange}'), findsOneWidget);
      final icon = tester.widget<Icon>(find.byIcon(testCase.icon));
      expect(icon.color, testCase.color);
      expect(find.text('?'), findsNothing);
    });
  }

  testWidgets('shows the league\'s own points and margins', (tester) async {
    await _pumpHeader(
      tester,
      _Header(hasScoredGame: true, rank: 3, rankChange: 0),
    );
    expect(find.text('Points: 21 / 22'), findsOneWidget);
    expect(find.text('UPS/Margins: 24 / 23'), findsOneWidget);
  });

  testWidgets('shows the AFL\'s own points and margins', (tester) async {
    await _pumpHeader(
      tester,
      _Header(league: League.afl, hasScoredGame: true, rank: 3, rankChange: 0),
    );
    expect(find.text('Points: 11 / 12'), findsOneWidget);
    expect(find.text('UPS/Margins: 14 / 13'), findsOneWidget);
  });

  testWidgets('before kickoff, counts down and shows the margins tipped', (
    tester,
  ) async {
    await _pumpHeader(
      tester,
      _Header(
        upcoming: true,
        hasScoredGame: false,
        rank: 3,
        rankChange: 0,
        marginTips: 2,
      ),
    );
    final countdown = tester.widget<KickoffCountdown>(
      find.byType(KickoffCountdown),
    );
    expect(
      countdown.kickoffDate.difference(DateTime.now().toUtc()).inHours,
      inInclusiveRange(47, 48),
    );
    expect(find.text('Your Margins: 2'), findsOneWidget);
    expect(find.textContaining('Points:'), findsNothing);
  });

  testWidgets('a league with no games this round shows only its label', (
    tester,
  ) async {
    await _pumpHeader(
      tester,
      _Header(noGames: true, hasScoredGame: false, rank: 3, rankChange: 0),
    );
    expect(find.byType(KickoffCountdown), findsNothing);
    expect(find.textContaining('Points:'), findsNothing);
    expect(find.text('Round'), findsOneWidget);
  });

  testWidgets('without the stats yet, a started round shows no figures', (
    tester,
  ) async {
    await _pumpHeader(
      tester,
      _Header(withStats: false, hasScoredGame: true, rank: 3, rankChange: 0),
    );
    expect(find.textContaining('Points:'), findsNothing);
    expect(find.text('Round'), findsOneWidget);
  });

  testWidgets('waits with a spinner until the tipper\'s tips load', (
    tester,
  ) async {
    await _pumpHeader(
      tester,
      _Header(withTips: false, hasScoredGame: true, rank: 3, rankChange: 0),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Round'), findsNothing);
  });

  group('the league logo', () {
    SvgPicture logo(WidgetTester tester) =>
        tester.widget<SvgPicture>(find.byType(SvgPicture));

    testWidgets('carries a badge of tips still to make this round', (
      tester,
    ) async {
      await _pumpHeader(
        tester,
        _Header(
          upcoming: true,
          hasScoredGame: false,
          rank: 3,
          rankChange: 0,
          tipsOutstanding: 3,
        ),
      );
      final badge = tester.widget<Badge>(find.byType(Badge));
      expect(find.text('3'), findsOneWidget);
      expect(badge.offset, const Offset(4, -4));
      expect(badge.backgroundColor, Colors.red[800]);
      expect((logo(tester).width, logo(tester).height), (50, 50));
      expect(
        find.descendant(
          of: find.byType(Badge),
          matching: find.byType(SvgPicture),
        ),
        findsOneWidget,
      );
    });

    testWidgets('is drawn larger for the AFL, its badge shifted to fit', (
      tester,
    ) async {
      await _pumpHeader(
        tester,
        _Header(
          league: League.afl,
          upcoming: true,
          hasScoredGame: false,
          rank: 3,
          rankChange: 0,
          tipsOutstanding: 1,
        ),
      );
      expect(
        tester.widget<Badge>(find.byType(Badge)).offset,
        const Offset(-7, -4),
      );
      expect((logo(tester).width, logo(tester).height), (60, 60));
      final box = tester.widget<SizedBox>(
        find
            .ancestor(of: find.byType(Badge), matching: find.byType(SizedBox))
            .first,
      );
      expect((box.width, box.height), (72, 72));
    });

    testWidgets('carries no badge with nothing to tip, or in another round', (
      tester,
    ) async {
      await _pumpHeader(
        tester,
        _Header(upcoming: true, hasScoredGame: false, rank: 3, rankChange: 0),
      );
      expect(find.byType(Badge), findsNothing);
      expect(find.byType(SvgPicture), findsOneWidget);

      await _pumpHeader(
        tester,
        _Header(
          upcoming: true,
          hasScoredGame: false,
          rank: 3,
          rankChange: 0,
          tipsOutstanding: 3,
          currentRound: false,
        ),
      );
      expect(find.byType(Badge), findsNothing);
    });
  });

  testWidgets('puts \'Round\' beside its number when asked to', (tester) async {
    await _pumpHeader(
      tester,
      _Header(hasScoredGame: true, rank: 3, rankChange: 0),
    );
    expect(
      tester.getTopLeft(find.text('1')).dy,
      greaterThan(tester.getBottomLeft(find.text('Round')).dy - 1),
    );

    await _pumpHeader(
      tester,
      _Header(inline: true, hasScoredGame: true, rank: 3, rankChange: 0),
    );
    expect(
      tester.getTopLeft(find.text('1')).dx,
      greaterThan(tester.getTopRight(find.text('Round')).dx),
    );
  });
}

/// How a test sets up the header.
class _Header {
  const _Header({
    required this.hasScoredGame,
    required this.rank,
    required this.rankChange,
    this.league = League.nrl,
    this.upcoming = false,
    this.noGames = false,
    this.tipsOutstanding = 0,
    this.marginTips = 0,
    this.currentRound = true,
    this.withTips = true,
    this.withStats = true,
    this.inline = false,
  });

  final bool hasScoredGame;
  final int rank;
  final int rankChange;
  final League league;
  final bool upcoming;
  final bool noGames;
  final int tipsOutstanding;
  final int marginTips;
  final bool currentRound;
  final bool withTips;
  final bool withStats;
  final bool inline;
}

Future<void> _pumpHeader(WidgetTester tester, _Header header) async {
  final hasScoredGame = header.hasScoredGame;
  final rank = header.rank;
  final rankChange = header.rankChange;
  final league = header.league;
  final upcoming = header.upcoming;
  final noGames = header.noGames;
  final tipsOutstanding = header.tipsOutstanding;
  final marginTips = header.marginTips;
  final currentRound = header.currentRound;
  final withTips = header.withTips;
  final withStats = header.withStats;
  final inline = header.inline;

  final now = DateTime.now().toUtc();
  final game = Game(
    dbkey: '${league.name}-01-001',
    league: league,
    homeTeam: Team(dbkey: 'home', name: 'Home', league: league),
    awayTeam: Team(dbkey: 'away', name: 'Away', league: league),
    location: 'Test Oval',
    startTimeUTC: upcoming
        ? now.add(const Duration(days: 2))
        : now.subtract(Duration(hours: hasScoredGame ? 3 : 1)),
    fixtureRoundNumber: 1,
    fixtureMatchNumber: 1,
    scoring: hasScoredGame
        ? Scoring(homeTeamScore: 10, awayTeamScore: 4)
        : Scoring(homeTeamScore: 0, awayTeamScore: 0),
  );
  if (!upcoming) {
    expect(
      game.gameState,
      hasScoredGame
          ? GameState.startedResultKnown
          : GameState.startedResultNotKnown,
    );
  }

  final round = DAURound(
    dAUroundNumber: 1,
    firstGameKickOffUTC: game.startTimeUTC,
    lastGameKickOffUTC: game.startTimeUTC,
    games: noGames ? [] : [game],
  );
  final otherRound = DAURound(
    dAUroundNumber: 2,
    firstGameKickOffUTC: now.add(const Duration(days: 9)),
    lastGameKickOffUTC: now.add(const Duration(days: 9)),
    games: const [],
  );
  final comp = DAUComp(
    dbkey: 'comp-1',
    name: 'Test Comp',
    aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
    nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
    daurounds: currentRound ? [round] : [otherRound, round],
  );
  final tipper = Tipper(
    dbkey: 'tipper-1',
    compsPaidFor: [comp],
    authuid: 'auth-1',
    email: 'tipper@example.com',
    name: 'Tipper',
    tipperRole: TipperRole.tipper,
  );
  final tipsViewModel = MockTipsViewModel();
  final compsViewModel = MockDAUCompsViewModel();
  final statsViewModel = MockStatsViewModel();
  final roundStats = RoundStats(
    roundNumber: 1,
    aflPoints: 11,
    aflMaxPoints: 12,
    aflMarginTips: 13,
    aflMarginUPS: 14,
    nrlPoints: 21,
    nrlMaxPoints: 22,
    nrlMarginTips: 23,
    nrlMarginUPS: 24,
    rank: rank,
    rankChange: rankChange,
    nrlTipsOutstanding: 0,
    aflTipsOutstanding: 0,
  );

  when(() => compsViewModel.selectedTipperTipsViewModel)
      .thenReturn(withTips ? tipsViewModel : null);
  when(() => compsViewModel.selectedDAUComp).thenReturn(comp);
  when(
    () => tipsViewModel.numberOfOutstandingTipsForUpcomingGamesInRoundAndLeague(
      round,
      league,
    ),
  ).thenReturn(tipsOutstanding);
  when(
    () => tipsViewModel.numberOfMarginTipsSubmittedForRoundAndLeague(
      round,
      league,
    ),
  ).thenReturn(marginTips);
  when(() => statsViewModel.addListener(any())).thenReturn(null);
  when(() => statsViewModel.removeListener(any())).thenReturn(null);
  when(() => statsViewModel.standings).thenReturn(
    Standings(
      roundStatsByRound: {
        round.dAUroundNumber: {tipper: roundStats},
      },
    ),
  );
  when(() => compsViewModel.statsViewModel)
      .thenReturn(withStats ? statsViewModel : null);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: RoundLeagueHeaderListTile(
          league: league,
          logoWidth: 50,
          logoHeight: 50,
          dauRound: round,
          dauCompsViewModel: compsViewModel,
          selectedTipper: tipper,
          inlineRoundLabel: inline,
        ),
      ),
    ),
  );
}
