import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/scoring_roundstats.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundleaderboard.dart';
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

/// One tipper's round, by the columns the leaderboard shows.
typedef _Line = ({
  String name,
  int rank,
  int nrl,
  int afl,
  int aflMargins,
  int nrlMargins,
  int aflUps,
  int nrlUps,
});

// Ties tell each column's tie-break apart: Alice and carol share rank 2,
// Alice and bob share NRL 5 and margins 1, Alice and Dave share UPS 1, and
// the AFL scores pair off. The map lists them out of every order.
const List<_Line> _lines = [
  (
    name: 'Dave',
    rank: 4,
    nrl: 4,
    afl: 4,
    aflMargins: 0,
    nrlMargins: 0,
    aflUps: 1,
    nrlUps: 0,
  ),
  (
    name: 'carol',
    rank: 2,
    nrl: 7,
    afl: 3,
    aflMargins: 2,
    nrlMargins: 2,
    aflUps: 0,
    nrlUps: 0,
  ),
  (
    name: 'bob',
    rank: 1,
    nrl: 5,
    afl: 4,
    aflMargins: 0,
    nrlMargins: 1,
    aflUps: 2,
    nrlUps: 0,
  ),
  (
    name: 'Alice',
    rank: 2,
    nrl: 5,
    afl: 3,
    aflMargins: 1,
    nrlMargins: 0,
    aflUps: 0,
    nrlUps: 1,
  ),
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
  aflPoints: line.afl,
  aflMaxPoints: 0,
  aflMarginTips: line.aflMargins,
  aflMarginUPS: line.aflUps,
  nrlPoints: line.nrl,
  nrlMaxPoints: 0,
  nrlMarginTips: line.nrlMargins,
  nrlMarginUPS: line.nrlUps,
  rank: line.rank,
  rankChange: 0,
  nrlTipsOutstanding: 0,
  aflTipsOutstanding: 0,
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
    // The comps view model passes on every stats change, and a new stats view
    // model when the comp changes.
    when(() => comps.addListener(any())).thenAnswer(
      (invocation) =>
          listeners.add(invocation.positionalArguments.first as VoidCallback),
    );
    when(() => comps.removeListener(any())).thenAnswer((_) {});
    when(() => comps.statsViewModel).thenReturn(statsViewModel);
    when(() => statsViewModel.addListener(any())).thenAnswer((_) {});
    when(() => statsViewModel.removeListener(any())).thenAnswer((_) {});
    when(() => statsViewModel.hasLiveScoresInUse).thenReturn(false);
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
    await tester.pumpWidget(const MaterialApp(home: StatRoundLeaderboard(3)));
    await tester.pumpAndSettle();
  }

  testWidgets('opens ranked, ties by name', (tester) async {
    await pumpPage(tester);
    expect(names(tester), ['bob', 'Alice', 'carol', 'Dave']);
  });

  // Each sort runs on the tippers as listed and reversed, and comes out the
  // same from both: no tie depends on the order the rows arrive in.
  const sorts = <(int, bool, List<String>)>[
    (0, true, ['Alice', 'bob', 'carol', 'Dave']),
    (0, false, ['Dave', 'carol', 'bob', 'Alice']),
    // Rank ties by name, both read backwards when descending.
    (1, true, ['bob', 'Alice', 'carol', 'Dave']),
    (1, false, ['Dave', 'carol', 'Alice', 'bob']),
    // Total is rank read from the other end.
    (2, true, ['Dave', 'carol', 'Alice', 'bob']),
    (2, false, ['bob', 'Alice', 'carol', 'Dave']),
    // NRL ties by name, A to Z whichever way the points run.
    (3, true, ['Dave', 'Alice', 'bob', 'carol']),
    (3, false, ['carol', 'Alice', 'bob', 'Dave']),
    // AFL, margins and UPS tie by name from A to Z too.
    (4, true, ['Alice', 'carol', 'bob', 'Dave']),
    (4, false, ['bob', 'Dave', 'Alice', 'carol']),
    (5, true, ['Dave', 'Alice', 'bob', 'carol']),
    (5, false, ['carol', 'Alice', 'bob', 'Dave']),
    (6, true, ['carol', 'Alice', 'Dave', 'bob']),
    (6, false, ['bob', 'Alice', 'Dave', 'carol']),
    // The navigation column does not sort, so it lists by name.
    (7, true, ['Alice', 'bob', 'carol', 'Dave']),
    (7, false, ['Alice', 'bob', 'carol', 'Dave']),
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

  testWidgets('a fresh leaderboard keeps the chosen sort', (tester) async {
    await pumpPage(tester);
    await sortBy(tester, 3, false);
    // carol drops from the most NRL points to the fewest.
    board = [
      for (final line in _lines)
        line.name == 'carol'
            ? (
                name: line.name,
                rank: line.rank,
                nrl: 1,
                afl: line.afl,
                aflMargins: line.aflMargins,
                nrlMargins: line.nrlMargins,
                aflUps: line.aflUps,
                nrlUps: line.nrlUps,
              )
            : line,
    ];
    for (final listener in listeners) {
      listener();
    }
    await tester.pump();
    expect(names(tester), ['Alice', 'bob', 'Dave', 'carol']);
  });

  testWidgets('a comp change shows the new comp\'s stats', (tester) async {
    await pumpPage(tester);
    final newStats = _MockStatsViewModel();
    when(() => newStats.addListener(any())).thenAnswer((_) {});
    when(() => newStats.removeListener(any())).thenAnswer((_) {});
    when(() => newStats.hasLiveScoresInUse).thenReturn(false);
    when(() => newStats.standings).thenReturn(
      Standings(
        roundLeaderboards: {
          3: {_tipper('Zed'): _stats(_lines.first)},
        },
      ),
    );
    when(() => comps.statsViewModel).thenReturn(newStats);
    for (final listener in listeners) {
      listener();
    }
    await tester.pump();
    // A tap on a heading redraws from the stats now in place too.
    await sortBy(tester, 0, true);
    expect(names(tester), ['Zed']);
  });

  testWidgets('each picture is 30pt and tagged with the round and tipper', (
    tester,
  ) async {
    await pumpPage(tester);
    final row = table(tester).rows.first;
    await tester.pumpWidget(
      MaterialApp(home: Center(child: row.cells.first.leading)),
    );
    expect(tester.widget<Hero>(find.byType(Hero)).tag, '3-key-bob');
    expect(tester.getSize(find.byType(CircleAvatar)), const Size(30, 30));
  });
}
