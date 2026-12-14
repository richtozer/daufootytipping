import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_stats_table.dart';
import 'package:daufootytipping/theme_data.dart';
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

typedef _RowData = ({Tipper tipper, int round, int points});

Tipper _tipper(String name) => Tipper(
  dbkey: 'key-$name',
  compsPaidFor: const <DAUComp>[],
  authuid: 'auth-$name',
  email: '$name@example.com',
  name: name,
  tipperRole: TipperRole.tipper,
);

void main() {
  late _MockDAUCompsViewModel comps;
  late _MockStatsViewModel stats;
  late _MockTippersViewModel tippers;
  late List<VoidCallback> compsListeners;
  late Tipper alice;
  late Tipper bob;
  late Tipper carol;

  setUp(() async {
    await di.reset();
    registerAppControlsViewModel();
    comps = _MockDAUCompsViewModel();
    stats = _MockStatsViewModel();
    tippers = _MockTippersViewModel();
    compsListeners = [];
    alice = _tipper('Alice');
    bob = _tipper('bob');
    carol = _tipper('Carol');

    when(() => comps.addListener(any())).thenAnswer(
      (invocation) => compsListeners.add(
        invocation.positionalArguments.first as VoidCallback,
      ),
    );
    when(() => comps.removeListener(any())).thenAnswer(
      (invocation) =>
          compsListeners.remove(invocation.positionalArguments.first),
    );
    when(() => comps.statsViewModel).thenReturn(stats);
    when(() => stats.hasLiveScoresInUse).thenReturn(false);
    when(() => stats.gamesWithLiveScores).thenReturn(const []);
    when(() => tippers.selectedTipper).thenReturn(alice);

    di.registerSingleton<DAUCompsViewModel>(comps);
    di.registerSingleton<TippersViewModel>(tippers);
  });

  tearDown(di.reset);

  void notifyComps() {
    for (final listener in List<VoidCallback>.of(compsListeners)) {
      listener();
    }
  }

  AppTable table(WidgetTester tester) =>
      tester.widget<AppTable>(find.byType(AppTable));

  List<String?> names(WidgetTester tester) => [
    for (final row in table(tester).rows) row.cells.first.text,
  ];

  Widget buildSubject({
    required List<_RowData> Function(StatsViewModel) entries,
    StatsTableEmpty empty = const StatsTableEmpty.table(),
    AppSort initialSort = const AppSort(column: 2, ascending: false),
    Object? Function(_RowData)? bandBy,
    bool showBanner = false,
    int frozenLeading = 1,
  }) {
    return StatsTable<_RowData>(
      columns: const [
        AppColumn.text('Name', sortable: true),
        AppColumn.numeric('Round', sortable: true),
        AppColumn.numeric('Points', sortable: true),
        AppColumn.navigation(),
      ],
      sortKeys: [
        (e) => e.tipper.name.toLowerCase(),
        (e) => e.round,
        (e) => e.points,
        null,
      ],
      tieBreakKeys: [(e) => e.round, (e) => e.tipper.name.toLowerCase()],
      initialSort: initialSort,
      entries: entries,
      shownValues: (e) => [e.tipper, e.tipper.name, e.round, e.points],
      buildRow: (context, entry, selectedTipper, highlight) => AppRow(
        key: ValueKey((entry.round, entry.tipper.dbkey)),
        colour: entry.tipper == selectedTipper ? highlight : null,
        cells: [
          AppCell.text(entry.tipper.name),
          AppCell.text(entry.round.toString()),
          AppCell.text(entry.points.toString()),
          AppCell.navigation(),
        ],
      ),
      heading: (currentStats) => AppTableHeading(
        leading: const Icon(Icons.table_chart),
        title: currentStats == null ? 'No stats' : 'Test Table',
      ),
      empty: empty,
      showBanner: showBanner,
      frozenLeading: frozenLeading,
      bandBy: bandBy,
    );
  }

  Widget inApp(
    Widget child, {
    Brightness brightness = Brightness.light,
    double scale = 1.0,
  }) {
    return MaterialApp(
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          platformBrightness: brightness,
          textScaler: TextScaler.linear(scale),
        ),
        child: inner ?? fail('MaterialApp built no child'),
      ),
      home: child,
    );
  }

  testWidgets(
    'sorts by column and direction and switches comp on notification',
    (tester) async {
      final compOneRows = <_RowData>[
        (tipper: alice, round: 1, points: 5),
        (tipper: bob, round: 2, points: 10),
        (tipper: carol, round: 3, points: 7),
      ];
      final compTwoRows = <_RowData>[(tipper: alice, round: 1, points: 99)];

      await tester.pumpWidget(
        inApp(
          buildSubject(
            entries: (currentStats) =>
                identical(currentStats, stats) ? compOneRows : compTwoRows,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(names(tester), ['bob', 'Carol', 'Alice']);

      final onSort = table(tester).onSort ?? fail('Table should be sortable');
      onSort(0, true);
      await tester.pump();
      expect(names(tester), ['Alice', 'bob', 'Carol']);
      expect(table(tester).sort?.column, 0);
      expect(table(tester).sort?.ascending, isTrue);

      onSort(1, false);
      await tester.pump();
      expect(names(tester), ['Carol', 'bob', 'Alice']);

      final nextStats = _MockStatsViewModel();
      when(() => nextStats.hasLiveScoresInUse).thenReturn(false);
      when(() => nextStats.gamesWithLiveScores).thenReturn(const []);
      when(() => comps.statsViewModel).thenReturn(nextStats);
      notifyComps();
      await tester.pump();

      expect(names(tester), ['Alice']);

      when(() => comps.statsViewModel).thenReturn(null);
      notifyComps();
      await tester.pump();

      expect(find.text('No stats'), findsOneWidget);
      expect(table(tester).rows, isEmpty);
    },
  );

  testWidgets('empty modes render inFrame card and headingOnly when no rows', (
    tester,
  ) async {
    await tester.pumpWidget(
      inApp(
        buildSubject(
          entries: (_) => const [],
          empty: const StatsTableEmpty.inFrame(Text('Empty frame child')),
        ),
      ),
    );
    expect(find.text('Empty frame child'), findsOneWidget);
    expect(find.byType(AppTable), findsNothing);

    await tester.pumpWidget(
      inApp(
        buildSubject(
          entries: (_) => const [],
          empty: const StatsTableEmpty.headingOnly(),
        ),
      ),
    );
    expect(find.text('Test Table'), findsOneWidget);
    expect(find.byType(AppTableFrame), findsNothing);
    expect(find.byType(AppTable), findsNothing);
  });

  testWidgets('breaks ties in tieBreakKeys order regardless of arrival order', (
    tester,
  ) async {
    final dave = _tipper('Dave');
    final tiedRows = <_RowData>[
      (tipper: alice, round: 2, points: 10),
      (tipper: carol, round: 1, points: 10),
      (tipper: bob, round: 1, points: 10),
      (tipper: dave, round: 3, points: 5),
    ];

    for (final (index, arriving) in [
      tiedRows,
      tiedRows.reversed.toList(),
    ].indexed) {
      await tester.pumpWidget(
        inApp(
          KeyedSubtree(
            key: ValueKey(index),
            child: buildSubject(entries: (_) => arriving),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Points descending: round 1 (bob < Carol), round 2 (Alice), then Dave.
      expect(
        (table(tester).sort?.column, table(tester).sort?.ascending),
        (2, false),
      );
      expect(names(tester), ['bob', 'Carol', 'Alice', 'Dave']);

      final onSort = table(tester).onSort ?? fail('Table should be sortable');
      onSort(2, true);
      await tester.pump();
      // Points ascending: Dave first, ties still ordered by round then name.
      expect(
        (table(tester).sort?.column, table(tester).sort?.ascending),
        (2, true),
      );
      expect(names(tester), ['Dave', 'bob', 'Carol', 'Alice']);

      // Non-sortable column falls straight through to tieBreakKeys.
      onSort(3, false);
      await tester.pump();
      expect(
        (table(tester).sort?.column, table(tester).sort?.ascending),
        (3, false),
      );
      expect(names(tester), ['bob', 'Carol', 'Alice', 'Dave']);
    }
  });

  testWidgets(
    'empty table skips selectedTipper lookup across populated -> null -> populated',
    (tester) async {
      final rows = <_RowData>[
        (tipper: alice, round: 1, points: 5),
        (tipper: bob, round: 2, points: 10),
      ];

      await tester.pumpWidget(inApp(buildSubject(entries: (_) => rows)));
      await tester.pumpAndSettle();
      expect(names(tester), ['bob', 'Alice']);

      when(() => comps.statsViewModel).thenReturn(null);
      when(() => tippers.selectedTipper)
          .thenThrow(StateError('No tipper selected'));
      notifyComps();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('No stats'), findsOneWidget);
      expect(table(tester).rows, isEmpty);

      when(() => tippers.selectedTipper).thenReturn(alice);
      when(() => comps.statsViewModel).thenReturn(stats);
      notifyComps();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Test Table'), findsOneWidget);
      expect(names(tester), ['bob', 'Alice']);
    },
  );

  testWidgets(
    'bands by key in any sort order while keeping explicit highlights',
    (tester) async {
      final dave = _tipper('Dave');
      when(() => tippers.selectedTipper).thenReturn(carol);
      final rows = <_RowData>[
        (tipper: alice, round: 1, points: 5),
        (tipper: bob, round: 3, points: 12),
        (tipper: carol, round: 2, points: 9),
        (tipper: dave, round: 2, points: 8),
      ];

      await tester.pumpWidget(
        inApp(
          buildSubject(
            entries: (_) => rows,
            initialSort: const AppSort(column: 1, ascending: false),
            bandBy: (entry) => entry.round,
            frozenLeading: 2,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(AppTable));
      final band = Theme.of(context).colorScheme.surfaceContainerHigh;
      final highlight = appSelectionColor(context);

      expect(table(tester).frozenLeading, 2);
      // Round 3 (bob), Round 2 (Carol highlighted, Dave banded), Round 1 (Alice).
      expect(names(tester), ['bob', 'Carol', 'Dave', 'Alice']);
      expect(table(tester).rows.map((row) => row.colour).toList(), [
        Colors.transparent,
        highlight,
        band,
        Colors.transparent,
      ]);

      final onSort = table(tester).onSort ?? fail('Table should be sortable');
      onSort(0, true);
      await tester.pump();
      // Sorted by name: Alice (r1), bob (r3 -> band flips), Carol (r2 -> highlight),
      // Dave (r2 -> same round as Carol so band stays at transparent).
      expect(names(tester), ['Alice', 'bob', 'Carol', 'Dave']);
      expect(table(tester).rows.map((row) => row.colour).toList(), [
        Colors.transparent,
        band,
        highlight,
        Colors.transparent,
      ]);
    },
  );

  testWidgets(
    'retains row identity when unchanged and redraws on selection, brightness, scale and banner',
    (tester) async {
      final rows = <_RowData>[
        (tipper: alice, round: 1, points: 5),
        (tipper: bob, round: 2, points: 10),
      ];
      var liveScores = true;
      when(() => stats.hasLiveScoresInUse).thenAnswer((_) => liveScores);
      when(() => stats.gamesWithLiveScores).thenReturn(const []);

      Widget subject({
        Brightness brightness = Brightness.light,
        double scale = 1.0,
      }) => inApp(
        buildSubject(entries: (_) => rows, showBanner: true),
        brightness: brightness,
        scale: scale,
      );

      tester.view.physicalSize = const Size(480, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(subject());
      await tester.pumpAndSettle();
      expect(find.textContaining('live scores for 0 games'), findsOneWidget);

      final initialRows = table(tester).rows;
      notifyComps();
      await tester.pump();
      expect(identical(table(tester).rows, initialRows), isTrue);

      tester.view.physicalSize = const Size(900, 800);
      await tester.pumpWidget(subject());
      expect(identical(table(tester).rows, initialRows), isTrue);

      when(() => tippers.selectedTipper).thenReturn(bob);
      notifyComps();
      await tester.pump();
      expect(identical(table(tester).rows, initialRows), isFalse);
      final afterTipper = table(tester).rows;
      expect(afterTipper.first.colour, isNotNull);
      expect(afterTipper.last.colour, isNull);

      await tester.pumpWidget(subject(brightness: Brightness.dark));
      expect(identical(table(tester).rows, afterTipper), isFalse);
      final afterDark = table(tester).rows;

      await tester.pumpWidget(subject(brightness: Brightness.dark, scale: 1.5));
      expect(identical(table(tester).rows, afterDark), isFalse);

      liveScores = false;
      notifyComps();
      await tester.pump();
      expect(find.textContaining('live scores'), findsNothing);
    },
  );
}
