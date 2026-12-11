import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/pages/user_home/user_home_league_ladder_page.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_compleaderboard.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_percent_tipped.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundmissingtipsstats.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundwinners.dart';
import 'package:daufootytipping/services/league_ladder_cache.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats.dart';
import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:watch_it/watch_it.dart';

import '../../support/app_controls_test_app.dart';

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockDAUComp extends Mock implements DAUComp {}

void main() {
  Future<Color?> panelColour(WidgetTester tester, Brightness brightness) async {
    final comp = _MockDAUComp();
    when(comp.firstNotEndedRoundNumber).thenReturn(27);
    when(() => comp.name).thenReturn('DAU Footy Tipping 2026');
    final viewModel = _MockDAUCompsViewModel();
    when(() => viewModel.selectedDAUComp).thenReturn(comp);
    when(() => viewModel.addListener(any())).thenReturn(null);
    when(() => viewModel.removeListener(any())).thenReturn(null);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(platformBrightness: brightness),
        child: ChangeNotifierProvider<DAUCompsViewModel>.value(
          value: viewModel,
          child: const MaterialApp(home: Scaffold(body: StatsTab())),
        ),
      ),
    );
    final panel = find
        .ancestor(
          of: find.text('Competition Leaderboard\nWhat did others tip?'),
          matching: find.byType(Card),
        )
        .last;
    return tester.widget<Card>(panel).color;
  }

  testWidgets('the stats panel is far more transparent in dark mode', (
    tester,
  ) async {
    final light = await panelColour(tester, Brightness.light);
    final dark = await panelColour(tester, Brightness.dark);

    expect(light, kPanelLightColor);
    expect(dark, kPanelDarkColor);
    expect(dark?.a, lessThan((light ?? fail('No light panel colour')).a / 2));
  });

  testWidgets('heads the page with the competition name', (tester) async {
    await panelColour(tester, Brightness.light);

    expect(find.text('DAU Footy Tipping 2026'), findsOneWidget);
    expect(
      find.text('Competition'),
      findsNothing,
      reason: 'the name stands alone',
    );
  });

  testWidgets(
    'each row is its own see-through card, floating on the backdrop',
    (tester) async {
      await panelColour(tester, Brightness.dark);

      final rows = [
        'Competition Leaderboard\nWhat did others tip?',
        'Round winners\nRound Leaderboards',
        'Missing Tips - Round 27',
        'NRL Ladder\nTeam rankings',
      ];
      for (final label in rows) {
        final card = tester.widget<Card>(
          find
              .ancestor(of: find.text(label), matching: find.byType(Card))
              .first,
        );
        expect(card.color, kPanelDarkColor, reason: label);
      }
      // No panel behind them: only the header and the rows are cards.
      expect(find.byType(Card), findsNWidgets(1 + 6));
    },
  );

  for (final league in League.values) {
    final label = '${league.name.toUpperCase()} Ladder\nTeam rankings';

    testWidgets('the $label row shows its logo and opens its ladder', (
      tester,
    ) async {
      final comp = _MockDAUComp();
      when(comp.firstNotEndedRoundNumber).thenReturn(27);
      when(() => comp.name).thenReturn('DAU Footy Tipping 2026');
      when(() => comp.daurounds).thenReturn([]);
      final viewModel = _MockDAUCompsViewModel();
      when(() => viewModel.selectedDAUComp).thenReturn(comp);
      when(() => viewModel.addListener(any())).thenReturn(null);
      when(() => viewModel.removeListener(any())).thenReturn(null);
      // Enough for the ladder page to open: it finds no ladder to show.
      final revision = ValueNotifier<int>(0);
      addTearDown(revision.dispose);
      when(() => viewModel.leagueLadderRevision).thenReturn(revision);
      when(() => viewModel.getOrCalculateLeagueLadder(league))
          .thenAnswer((_) async => null);
      when(() => viewModel.getLeagueLadderAvailability(league))
          .thenReturn(LeagueLadderAvailability.unavailable);
      await di.reset();
      registerAppControlsViewModel();
      di.registerSingleton<DAUCompsViewModel>(viewModel);
      addTearDown(di.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<DAUCompsViewModel>.value(
          value: viewModel,
          child: const MaterialApp(home: Scaffold(body: StatsTab())),
        ),
      );

      final row = find.ancestor(
        of: find.text(label),
        matching: find.byType(Card),
      );
      final hero = tester.widget<Hero>(
        find.descendant(of: row.first, matching: find.byType(Hero)),
      );
      expect(hero.tag, '${league.name}_league_logo_hero');
      final logo = tester.widget<SvgPicture>(
        find.descendant(of: row.first, matching: find.byType(SvgPicture)),
      );
      expect((logo.bytesLoader as SvgAssetLoader).assetName, league.logo);
      expect((logo.width, logo.height), (30, 40));

      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<LeagueLadderPage>(find.byType(LeagueLadderPage)).league,
        league,
      );
    });
  }

  // Each page needs its own view models to open, so the test reads the page a
  // row's route would build without building it.
  const pageRows = <(String, String, IconData, Type)>[
    (
      'Competition Leaderboard\nWhat did others tip?',
      'trophy',
      Icons.emoji_events,
      StatCompLeaderboard,
    ),
    (
      'Round winners\nRound Leaderboards',
      'person',
      Icons.person_3,
      StatRoundWinners,
    ),
    (
      'Shows percent breakdown of tips for all tippers per game.',
      'percentage',
      Icons.percent,
      StatPercentTipped,
    ),
    (
      'Missing Tips - Round 27',
      'magnifyingGlass',
      Icons.search,
      RoundMissingTipsStats,
    ),
  ];
  for (final (label, heroTag, icon, pageType) in pageRows) {
    testWidgets('the ${label.split('\n').first} row flies its icon and opens '
        'its page', (tester) async {
      final pushed = <Route<Object?>>[];
      final comp = _MockDAUComp();
      when(comp.firstNotEndedRoundNumber).thenReturn(27);
      when(() => comp.name).thenReturn('DAU Footy Tipping 2026');
      final viewModel = _MockDAUCompsViewModel();
      when(() => viewModel.selectedDAUComp).thenReturn(comp);
      when(() => viewModel.addListener(any())).thenReturn(null);
      when(() => viewModel.removeListener(any())).thenReturn(null);
      await tester.pumpWidget(
        ChangeNotifierProvider<DAUCompsViewModel>.value(
          value: viewModel,
          child: MaterialApp(
            navigatorObservers: [_PushRecorder(pushed)],
            home: const Scaffold(body: StatsTab()),
          ),
        ),
      );

      final row = find
          .ancestor(of: find.text(label), matching: find.byType(Card))
          .first;
      final hero = tester.widget<Hero>(
        find.descendant(of: row, matching: find.byType(Hero)),
      );
      expect(hero.tag, heroTag);
      final shownIcon = tester.widget<Icon>(
        find.descendant(of: row, matching: find.byIcon(icon)),
      );
      expect(shownIcon.size, 40);

      // The round moves on after the tab was drawn: the page opened shows the
      // round as it is when the row is tapped.
      when(comp.firstNotEndedRoundNumber).thenReturn(28);
      final pushedBefore = pushed.length;
      await tester.tap(find.text(label));
      expect(pushed, hasLength(pushedBefore + 1));
      final route = pushed.last as MaterialPageRoute<Object?>;
      final page =
          route.builder(tester.element(find.byType(StatsTab))) as AppPageWidth;
      expect(page.child.runtimeType, pageType);
      final missingTips = page.child;
      if (missingTips is RoundMissingTipsStats) {
        expect(missingTips.roundNumberToDisplay, 28);
      }
    });
  }
}

/// Records each route pushed, so a test can read a page without opening it.
class _PushRecorder extends NavigatorObserver {
  _PushRecorder(this.pushed);

  final List<Route<Object?>> pushed;

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) =>
      pushed.add(route);
}
