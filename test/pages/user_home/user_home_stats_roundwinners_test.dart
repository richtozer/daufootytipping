import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/scoring_roundwinners.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundwinners.dart';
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

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockStatsViewModel extends Mock implements StatsViewModel {}

class _MockTippersViewModel extends Mock implements TippersViewModel {}

typedef _Line = ({
  int round,
  String name,
  int nrl,
  int afl,
  int aflMargins,
  int nrlMargins,
  int aflUps,
  int nrlUps,
});

// Ties tell (round, name) apart from name-only tie-breaking:
// - Round 1 ties ('mia' < 'Zed' case-insensitively) vs Round 2 ('Alice'):
//   round order beats alphabetical across rounds (mia, Zed before Alice).
// - Total 10: r1 mia, r1 Zed, r2 Alice.
// - NRL 5: r1 Zed, r2 Alice.
// - AFL 5: r1 Zed, r2 Alice.
// - Margins 2: r1 mia, r1 Zed, r2 Alice.
// - UPS 1: r1 Zed, r3 bob.
const List<_Line> _lines = [
  (
    round: 3,
    name: 'bob',
    nrl: 2,
    afl: 2,
    aflMargins: 0,
    nrlMargins: 0,
    aflUps: 1,
    nrlUps: 0,
  ),
  (
    round: 2,
    name: 'Alice',
    nrl: 5,
    afl: 5,
    aflMargins: 1,
    nrlMargins: 1,
    aflUps: 3,
    nrlUps: 0,
  ),
  (
    round: 1,
    name: 'Zed',
    nrl: 5,
    afl: 5,
    aflMargins: 1,
    nrlMargins: 1,
    aflUps: 0,
    nrlUps: 1,
  ),
  (
    round: 1,
    name: 'mia',
    nrl: 3,
    afl: 7,
    aflMargins: 2,
    nrlMargins: 0,
    aflUps: 0,
    nrlUps: 0,
  ),
];

Tipper _tipper(String name) => Tipper(
  dbkey: 'key-$name',
  compsPaidFor: const <DAUComp>[],
  authuid: 'auth-$name',
  email: '$name@example.com',
  name: name,
  tipperRole: TipperRole.tipper,
);

RoundWinnerEntry _entry(_Line line) => RoundWinnerEntry(
  roundNumber: line.round,
  tipper: _tipper(line.name),
  total: line.nrl + line.afl,
  nRL: line.nrl,
  aFL: line.afl,
  aflMargins: line.aflMargins,
  nrlMargins: line.nrlMargins,
  aflUPS: line.aflUps,
  nrlUPS: line.nrlUps,
);

Map<int, List<RoundWinnerEntry>> _buildWinners(List<_Line> lines) {
  final map = <int, List<RoundWinnerEntry>>{};
  for (final line in lines) {
    map.putIfAbsent(line.round, () => []).add(_entry(line));
  }
  return map;
}

void main() {
  late _MockStatsViewModel statsViewModel;
  late List<_Line> winners;

  setUp(() async {
    await di.reset();
    registerAppControlsViewModel();
    statsViewModel = _MockStatsViewModel();
    final tippersViewModel = _MockTippersViewModel();
    final comps = _MockDAUCompsViewModel();
    winners = _lines;

    when(() => comps.addListener(any())).thenAnswer((_) {});
    when(() => comps.removeListener(any())).thenAnswer((_) {});
    when(() => comps.statsViewModel).thenReturn(statsViewModel);
    when(() => statsViewModel.hasLiveScoresInUse).thenReturn(false);
    when(() => statsViewModel.standings)
        .thenAnswer((_) => Standings(roundWinners: _buildWinners(winners)));
    when(() => tippersViewModel.selectedTipper)
        .thenReturn(_tipper('Someone else'));

    di.registerSingleton<DAUCompsViewModel>(comps);
    di.registerSingleton<TippersViewModel>(tippersViewModel);
  });

  tearDown(di.reset);

  AppTable table(WidgetTester tester) =>
      tester.widget<AppTable>(find.byType(AppTable));

  List<(String, String?)> rowsSummary(WidgetTester tester) => [
    for (final row in table(tester).rows)
      (row.cells.first.text ?? '', row.cells[1].text),
  ];

  // Expected (round, winner) pairs for all 7 columns ascending & descending.
  const sorts = <(int, bool, List<(String, String)>)>[
    (0, true, [('1', 'mia'), ('1', 'Zed'), ('2', 'Alice'), ('3', 'bob')]),
    (0, false, [('3', 'bob'), ('2', 'Alice'), ('1', 'mia'), ('1', 'Zed')]),
    (1, true, [('2', 'Alice'), ('3', 'bob'), ('1', 'mia'), ('1', 'Zed')]),
    (1, false, [('1', 'Zed'), ('1', 'mia'), ('3', 'bob'), ('2', 'Alice')]),
    // Total: bob=4, mia=10 (r1), Zed=10 (r1), Alice=10 (r2).
    (2, true, [('3', 'bob'), ('1', 'mia'), ('1', 'Zed'), ('2', 'Alice')]),
    (2, false, [('1', 'mia'), ('1', 'Zed'), ('2', 'Alice'), ('3', 'bob')]),
    // NRL: bob=2, mia=3, Zed=5 (r1), Alice=5 (r2).
    (3, true, [('3', 'bob'), ('1', 'mia'), ('1', 'Zed'), ('2', 'Alice')]),
    (3, false, [('1', 'Zed'), ('2', 'Alice'), ('1', 'mia'), ('3', 'bob')]),
    // AFL: bob=2, Zed=5 (r1), Alice=5 (r2), mia=7.
    (4, true, [('3', 'bob'), ('1', 'Zed'), ('2', 'Alice'), ('1', 'mia')]),
    (4, false, [('1', 'mia'), ('1', 'Zed'), ('2', 'Alice'), ('3', 'bob')]),
    // Margins: bob=0, mia=2 (r1), Zed=2 (r1), Alice=2 (r2).
    (5, true, [('3', 'bob'), ('1', 'mia'), ('1', 'Zed'), ('2', 'Alice')]),
    (5, false, [('1', 'mia'), ('1', 'Zed'), ('2', 'Alice'), ('3', 'bob')]),
    // UPS: mia=0, Zed=1 (r1), bob=1 (r3), Alice=3.
    (6, true, [('1', 'mia'), ('1', 'Zed'), ('3', 'bob'), ('2', 'Alice')]),
    (6, false, [('2', 'Alice'), ('1', 'Zed'), ('3', 'bob'), ('1', 'mia')]),
  ];

  for (final (column, ascending, expected) in sorts) {
    for (final (order, lines) in [
      ('as listed', _lines),
      ('reversed', _lines.reversed.toList()),
    ]) {
      testWidgets(
        'column $column ${ascending ? 'up' : 'down'} with winners $order sorts $expected',
        (tester) async {
          winners = lines;
          await tester.pumpWidget(const MaterialApp(home: StatRoundWinners()));
          await tester.pumpAndSettle();

          final onSort = table(tester).onSort ?? fail('Table is not sortable');
          onSort(column, ascending);
          await tester.pump();

          expect(rowsSummary(tester), expected);
          expect(table(tester).sort?.column, column);
          expect(table(tester).sort?.ascending, ascending);
        },
      );
    }
  }
}
