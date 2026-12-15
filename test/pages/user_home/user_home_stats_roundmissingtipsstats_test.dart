import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundmissingtipsstats.dart';
import 'package:daufootytipping/services/stats_standings_calculator.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../../support/app_controls_test_app.dart';

class _MockStatsViewModel extends Mock implements StatsViewModel {}

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockTippersViewModel extends Mock implements TippersViewModel {}

/// One tipper's tips still to make in the round.
typedef _Line = ({String name, int nrl, int afl});

// Ties tell whether a column breaks them: Dave and carol both need 3 tips,
// bob, Alice and Eve 2; Dave and Alice need 1 NRL tip, carol and Eve none;
// Dave and Eve need 2 AFL tips. The list is in no column's order, so the
// page has to sort it.
const List<_Line> _lines = [
  (name: 'bob', nrl: 2, afl: 0),
  (name: 'Dave', nrl: 1, afl: 2),
  (name: 'Alice', nrl: 1, afl: 1),
  (name: 'carol', nrl: 0, afl: 3),
  (name: 'Eve', nrl: 0, afl: 2),
];

Tipper _tipper(String name) => Tipper(
  dbkey: 'key-$name',
  compsPaidFor: <DAUComp>[],
  authuid: 'auth-$name',
  email: '$name@example.com',
  name: name,
  tipperRole: TipperRole.tipper,
);

RoundStats _stats(_Line line) => RoundStats(
  roundNumber: 3,
  aflPoints: 0,
  aflMaxPoints: 0,
  aflMarginTips: 0,
  aflMarginUPS: 0,
  nrlPoints: 0,
  nrlMaxPoints: 0,
  nrlMarginTips: 0,
  nrlMarginUPS: 0,
  rank: 0,
  rankChange: 0,
  nrlTipsOutstanding: line.nrl,
  aflTipsOutstanding: line.afl,
);

void main() {
  late _MockDAUCompsViewModel comps;
  late _MockStatsViewModel statsViewModel;
  late List<VoidCallback> listeners;
  late List<_Line> board;

  setUp(() async {
    await di.reset();
    registerAppControlsViewModel();
    statsViewModel = _MockStatsViewModel();
    final tippersViewModel = _MockTippersViewModel();
    comps = _MockDAUCompsViewModel();
    listeners = [];
    board = _lines;
    // The comps view model passes on every stats change.
    when(() => comps.addListener(any())).thenAnswer(
      (invocation) =>
          listeners.add(invocation.positionalArguments.first as VoidCallback),
    );
    when(() => comps.removeListener(any())).thenAnswer((_) {});
    when(() => comps.statsViewModel).thenReturn(statsViewModel);
    when(() => statsViewModel.standings).thenAnswer(
      (_) => Standings(
        roundLeaderboards: {
          3: {for (final line in board) _tipper(line.name): _stats(line)},
        },
      ),
    );
    when(() => tippersViewModel.selectedTipper)
        .thenReturn(_tipper('Someone else'));
    di.registerSingleton<TippersViewModel>(tippersViewModel);
    di.registerSingleton<DAUCompsViewModel>(comps);
  });

  tearDown(() => di.reset());

  AppTable table(WidgetTester tester) =>
      tester.widget<AppTable>(find.byType(AppTable));

  List<String?> names(WidgetTester tester) => [
    for (final row in table(tester).rows) row.cells.first.text,
  ];

  Future<void> sortBy(WidgetTester tester, int column, bool ascending) async {
    final onSort = table(tester).onSort ?? fail('The table is not sortable');
    onSort(column, ascending);
    await tester.pump();
  }

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: RoundMissingTipsStats(3)));
    await tester.pumpAndSettle();
  }

  testWidgets('opens with the most tips needed first', (tester) async {
    await pumpPage(tester);
    expect(names(tester), ['carol', 'Dave', 'Alice', 'bob', 'Eve']);
    expect(table(tester).sort?.column, 1);
    expect(table(tester).sort?.ascending, isFalse);
  });

  // Each sort runs on the tippers as listed and reversed, and comes out the
  // same from both: every column breaks ties by name from A to Z.
  const sorts = <(int, bool, List<String>)>[
    (0, true, ['Alice', 'bob', 'carol', 'Dave', 'Eve']),
    (0, false, ['Eve', 'Dave', 'carol', 'bob', 'Alice']),
    (1, true, ['Alice', 'bob', 'Eve', 'carol', 'Dave']),
    (1, false, ['carol', 'Dave', 'Alice', 'bob', 'Eve']),
    (2, true, ['carol', 'Eve', 'Alice', 'Dave', 'bob']),
    (2, false, ['bob', 'Alice', 'Dave', 'carol', 'Eve']),
    (3, true, ['bob', 'Alice', 'Dave', 'Eve', 'carol']),
    (3, false, ['carol', 'Dave', 'Eve', 'Alice', 'bob']),
  ];
  for (final (column, ascending, expected) in sorts) {
    for (final (order, lines) in [
      ('as listed', _lines),
      ('reversed', _lines.reversed.toList()),
    ]) {
      testWidgets(
        'column $column ${ascending ? 'up' : 'down'} with tippers $order sorts $expected',
        (tester) async {
          board = lines;
          await pumpPage(tester);
          await sortBy(tester, column, ascending);
          expect(names(tester), expected);
          expect(table(tester).sort?.column, column);
          expect(table(tester).sort?.ascending, ascending);
        },
      );
    }
  }

  testWidgets('a comp change shows the new comp\'s stats', (tester) async {
    await pumpPage(tester);
    final newStats = _MockStatsViewModel();
    when(() => newStats.addListener(any())).thenAnswer((_) {});
    when(() => newStats.removeListener(any())).thenAnswer((_) {});
    when(() => newStats.hasLiveScoresInUse).thenReturn(false);
    when(() => newStats.standings).thenReturn(Standings.empty);
    when(() => comps.statsViewModel).thenReturn(newStats);
    for (final listener in listeners) {
      listener();
    }
    await tester.pump();
    expect(find.text('No one has tipped round 3 yet.'), findsOneWidget);
  });

  testWidgets('a fresh leaderboard keeps the chosen sort', (tester) async {
    await pumpPage(tester);
    await sortBy(tester, 3, false);
    expect(names(tester), ['carol', 'Dave', 'Eve', 'Alice', 'bob']);
    // bob goes from the fewest AFL tips needed to the most.
    board = [
      for (final line in _lines)
        line.name == 'bob' ? (name: line.name, nrl: line.nrl, afl: 5) : line,
    ];
    for (final listener in listeners) {
      listener();
    }
    await tester.pump();
    expect(names(tester), ['bob', 'carol', 'Dave', 'Eve', 'Alice']);
  });

  testWidgets('each picture is 30pt and tagged with the round and tipper', (
    tester,
  ) async {
    await pumpPage(tester);
    final row = table(tester).rows.first;
    await tester.pumpWidget(
      MaterialApp(home: Center(child: row.cells.first.leading)),
    );
    expect(tester.widget<Hero>(find.byType(Hero)).tag, '3-key-carol');
    expect(tester.getSize(find.byType(CircleAvatar)), const Size(30, 30));
  });
}
