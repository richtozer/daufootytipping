import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/scoring_roundwinners.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_roundwinners.dart';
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

// Ties tell each column's (round, name) tie-break apart:
// - Round 1: Alice and bob tie (name tie-break puts Alice before bob).
// - Total 10: r1 Alice, r1 bob, r2 Carol (round tie-break puts r1 before r2).
// - NRL 5: r1 Alice, r2 Carol.
// - AFL 5: r1 bob, r2 Carol.
// - Margins 2: r1 Alice, r1 bob, r2 Carol.
// - UPS 1: r1 Alice, r3 Dave.
const List<_Line> _lines = [
  (
    round: 3,
    name: 'Dave',
    nrl: 2,
    afl: 2,
    aflMargins: 0,
    nrlMargins: 0,
    aflUps: 1,
    nrlUps: 0,
  ),
  (
    round: 2,
    name: 'Carol',
    nrl: 5,
    afl: 5,
    aflMargins: 1,
    nrlMargins: 1,
    aflUps: 3,
    nrlUps: 0,
  ),
  (
    round: 1,
    name: 'bob',
    nrl: 3,
    afl: 5,
    aflMargins: 2,
    nrlMargins: 0,
    aflUps: 0,
    nrlUps: 0,
  ),
  (
    round: 1,
    name: 'Alice',
    nrl: 5,
    afl: 3,
    aflMargins: 1,
    nrlMargins: 1,
    aflUps: 0,
    nrlUps: 1,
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
    when(() => statsViewModel.roundWinners)
        .thenAnswer((_) => _buildWinners(winners));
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
    (0, true, [('1', 'Alice'), ('1', 'bob'), ('2', 'Carol'), ('3', 'Dave')]),
    (0, false, [('3', 'Dave'), ('2', 'Carol'), ('1', 'Alice'), ('1', 'bob')]),
    (1, true, [('1', 'Alice'), ('1', 'bob'), ('2', 'Carol'), ('3', 'Dave')]),
    (1, false, [('3', 'Dave'), ('2', 'Carol'), ('1', 'bob'), ('1', 'Alice')]),
    // Total: Dave=4, Alice=8, bob=8 (r1), Carol=10 (r2).
    (2, true, [('3', 'Dave'), ('1', 'Alice'), ('1', 'bob'), ('2', 'Carol')]),
    (2, false, [('2', 'Carol'), ('1', 'Alice'), ('1', 'bob'), ('3', 'Dave')]),
    // NRL: Dave=2, bob=3, Alice=5 (r1), Carol=5 (r2).
    (3, true, [('3', 'Dave'), ('1', 'bob'), ('1', 'Alice'), ('2', 'Carol')]),
    (3, false, [('1', 'Alice'), ('2', 'Carol'), ('1', 'bob'), ('3', 'Dave')]),
    // AFL: Dave=2, Alice=3, bob=5 (r1), Carol=5 (r2).
    (4, true, [('3', 'Dave'), ('1', 'Alice'), ('1', 'bob'), ('2', 'Carol')]),
    (4, false, [('1', 'bob'), ('2', 'Carol'), ('1', 'Alice'), ('3', 'Dave')]),
    // Margins: Dave=0, Alice=2 (r1), bob=2 (r1), Carol=2 (r2).
    (5, true, [('3', 'Dave'), ('1', 'Alice'), ('1', 'bob'), ('2', 'Carol')]),
    (5, false, [('1', 'Alice'), ('1', 'bob'), ('2', 'Carol'), ('3', 'Dave')]),
    // UPS: bob=0, Alice=1 (r1), Dave=1 (r3), Carol=3.
    (6, true, [('1', 'bob'), ('1', 'Alice'), ('3', 'Dave'), ('2', 'Carol')]),
    (6, false, [('2', 'Carol'), ('1', 'Alice'), ('3', 'Dave'), ('1', 'bob')]),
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
