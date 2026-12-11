import 'package:daufootytipping/widgets/app_nav/app_glass_style.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/load_tips_fonts.dart';
import 'app_table_fixture.dart';

class _TableViewport {
  const _TableViewport({
    this.width = 360,
    this.height = 520,
    this.scale = 1,
    this.direction = TextDirection.ltr,
  });

  final double width;
  final double height;
  final double scale;
  final TextDirection direction;
}

Future<void> _pumpTable(
  WidgetTester tester, {
  _TableViewport viewport = const _TableViewport(),
  int frozen = 1,
  List<AppRow>? rows,
  AppSort? sort,
  void Function(int, bool)? onSort,
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: Scaffold(
        body: Directionality(
          textDirection: viewport.direction,
          child: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(viewport.scale)),
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: const Key('table-picture'),
                child: SizedBox(
                  width: viewport.width,
                  height: viewport.height,
                  child: AppTable(
                    columns: tableColumns,
                    rows: rows ?? tableRows(),
                    frozenLeading: frozen,
                    sort: sort,
                    onSort: onSort,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => loadTipsFonts(includeFallbacks: true));

  for (final width in [360.0, 768.0, 1280.0]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets('component golden $width at $scale', (tester) async {
        await _pumpTable(
          tester,
          viewport: _TableViewport(width: width, scale: scale),
          frozen: 2,
          sort: const AppSort(column: 1, ascending: true),
          onSort: (_, _) {},
        );
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byKey(const Key('table-picture')),
          matchesGoldenFile('goldens/app-table-${width.toInt()}-$scale.png'),
        );
      });
    }
  }

  testWidgets('the horizontal scrollbar ignores ambient bottom padding', (
    tester,
  ) async {
    // The floating controls add their room to MediaQuery.padding. A scrollbar
    // insets itself by it unless told not to, which lifted this one over the
    // rows instead of leaving it in its lane at the bottom.
    tester.view.physicalSize = const Size(250, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: MediaQuery(
          data: const MediaQueryData(padding: EdgeInsets.only(bottom: 90)),
          child: Scaffold(
            body: AppTable(columns: tableColumns, rows: tableRows()),
          ),
        ),
      ),
    );

    final bars = tester.widgetList<RawScrollbar>(find.byType(RawScrollbar));
    final horizontal = bars.firstWhere(
      (bar) => bar.scrollbarOrientation == ScrollbarOrientation.bottom,
    );
    expect(horizontal.padding, EdgeInsets.zero);
  });

  testWidgets('scrollbars take the nav green unless given a colour', (
    tester,
  ) async {
    Future<Set<Color?>> thumbs({Color? scrollbarColour}) async {
      tester.view.physicalSize = const Size(250, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: Scaffold(
            body: AppTable(
              columns: tableColumns,
              rows: tableRows(),
              scrollbarColour: scrollbarColour,
            ),
          ),
        ),
      );
      return {
        for (final bar in tester.widgetList<RawScrollbar>(
          find.byType(RawScrollbar),
        ))
          bar.thumbColor,
      };
    }

    expect(await thumbs(), {AppGlassStyle.light.selectedFill});
    expect(await thumbs(scrollbarColour: Colors.red), {Colors.red});
  });

  testWidgets('the heading carries on over the scrollbar lane', (tester) async {
    await _pumpTable(tester, viewport: const _TableViewport(width: 360));

    // The background spans the pane, lane included, so the scrollbar starts
    // under the heading and the top corners match on both sides.
    expect(
      tester.getSize(find.byKey(const Key('appTableHeaderBackground'))).width,
      360,
    );
  });

  testWidgets('sort toggles controlled direction and rows remain tappable', (
    tester,
  ) async {
    (int, bool)? requested;
    var taps = 0;
    await _pumpTable(
      tester,
      rows: tableRows(onTap: () => taps++),
      sort: const AppSort(column: 1, ascending: true),
      onSort: (c, a) => requested = (c, a),
    );
    await tester.tap(find.text('Rank'));
    expect(requested, (1, false));
    await tester.tap(find.text('Name'));
    expect(requested, (0, true));
    await tester.tap(find.text('Tipper 1'));
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the first tap opens a column the way it is read', (
    tester,
  ) async {
    (int, bool)? requested;
    await _pumpTable(
      tester,
      // Sorting is controlled, so Name stays the sorted column here and every
      // other heading is being tapped for the first time.
      sort: const AppSort(column: 0, ascending: true),
      onSort: (c, a) => requested = (c, a),
    );
    // Figures are asked "who has the most" before "who has the least".
    await tester.tap(find.text('Total points'));
    expect(requested, (2, false));
    await tester.tap(find.text('Margins'));
    expect(requested, (4, false));
    // A standing is already an order: first place is the low number.
    await tester.tap(find.text('Rank'));
    expect(requested, (1, true));
    // The sorted column toggles, as it always has.
    await tester.tap(find.text('Name'));
    expect(requested, (0, false));
    expect(tester.takeException(), isNull);
  });

  testWidgets('header stays fixed while two frozen cells track vertical rows', (
    tester,
  ) async {
    await _pumpTable(
      tester,
      viewport: const _TableViewport(scale: 2),
      frozen: 2,
    );
    final headerY = tester.getTopLeft(find.text('Name')).dy;
    final vertical = tester.widget<ListView>(find.byType(ListView)).controller;
    expect(vertical, isNotNull);
    vertical?.jumpTo(300);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Name')).dy, headerY);
    final horizontal = tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller;
    final nameX = tester.getTopLeft(find.text('Name')).dx;
    final rankX = tester.getTopLeft(find.text('Rank')).dx;
    final pointsX = tester.getTopLeft(find.text('Total points')).dx;
    horizontal?.jumpTo(40);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Name')).dx, closeTo(nameX, 0.01));
    expect(tester.getTopLeft(find.text('Rank')).dx, closeTo(rankX, 0.01));
    expect(tester.getTopLeft(find.text('Total points')).dx, lessThan(pointsX));
    expect(tester.takeException(), isNull);
  });

  testWidgets('full names remain available through semantics and tooltips', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await _pumpTable(tester);
      expect(find.byTooltip('Alexandra Montgomery'), findsOneWidget);
      expect(find.bySemanticsLabel('Alexandra Montgomery'), findsWidgets);
      expect(find.bySemanticsLabel('Up one place'), findsWidgets);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('empty rows, resize and RTL scrolling do not overflow', (
    tester,
  ) async {
    await _pumpTable(tester, rows: []);
    expect(tester.takeException(), isNull);
    await _pumpTable(
      tester,
      viewport: const _TableViewport(direction: TextDirection.rtl, scale: 3.2),
      frozen: 2,
    );
    final horizontal = tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller;
    horizontal?.jumpTo(40);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _pumpTable(tester, viewport: const _TableViewport(width: 1280));
    expect(horizontal?.offset, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('short landscape panes at large text remain scrollable', (
    tester,
  ) async {
    await _pumpTable(
      tester,
      viewport: const _TableViewport(width: 360, height: 200, scale: 3.2),
      frozen: 2,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'scrollbars have their own lanes and custom cells keep their size',
    (tester) async {
      await _pumpTable(
        tester,
        viewport: const _TableViewport(scale: 2),
        frozen: 2,
      );
      final viewport = tester.getRect(find.byKey(const Key('table-picture')));
      final horizontal = tester.getRect(find.byType(SingleChildScrollView));
      expect(
        horizontal.right,
        closeTo(viewport.right - AppTableLayout.scrollbarLane, 0.01),
      );
      expect(
        horizontal.bottom,
        closeTo(viewport.bottom - AppTableLayout.scrollbarLane, 0.01),
      );
      final arrow = find.byIcon(Icons.arrow_upward).first;
      expect(tester.getSize(arrow), const Size(20, 20));
    },
  );

  testWidgets(
    'horizontal dragging preserves frozen row taps and highlighting',
    (tester) async {
      var taps = 0;
      await _pumpTable(
        tester,
        viewport: const _TableViewport(scale: 2),
        frozen: 2,
        rows: tableRows(onTap: () => taps++),
      );
      final horizontal = tester
          .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
          .controller;
      final before = tester.getTopLeft(find.text('Tipper 1'));
      await tester.drag(
        find.byKey(const ValueKey('row-0')),
        const Offset(-80, 0),
      );
      await tester.pumpAndSettle();
      expect(horizontal?.offset, greaterThan(0));
      expect(tester.getTopLeft(find.text('Tipper 1')), before);
      await tester.tap(find.text('Tipper 1'));
      expect(taps, 1);
      final coloured = tester.widgetList<Material>(
        find.descendant(
          of: find.byKey(const ValueKey('row-1')),
          matching: find.byType(Material),
        ),
      );
      expect(
        coloured
            .where((material) => material.color == Colors.lightGreen.shade100)
            .length,
        2,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('large datasets build only visible rows', (tester) async {
    await _pumpTable(tester, rows: tableRows(count: 1000));
    expect(find.byKey(const ValueKey('row-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('row-999')), findsNothing);
    final vertical = tester.widget<ListView>(find.byType(ListView)).controller;
    vertical?.jumpTo(vertical.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('row-999')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('text tooltips appear only for values that are shortened', (
    tester,
  ) async {
    await _pumpTable(tester);
    expect(find.byTooltip('Alexandra Montgomery'), findsOneWidget);
    expect(find.byTooltip('3'), findsNothing);
    await _pumpTable(tester, viewport: const _TableViewport(width: 1280));
    expect(find.byTooltip('Alexandra Montgomery'), findsNothing);
  });

  testWidgets('the vertical track covers the rows, not the heading', (
    tester,
  ) async {
    await _pumpTable(
      tester,
      viewport: const _TableViewport(scale: 2),
      frozen: 2,
    );
    final bar = tester.getRect(
      find.byKey(const Key('appTableVerticalScrollbar')),
    );
    final list = tester.getRect(find.byType(ListView));
    final position =
        (tester.widget<ListView>(find.byType(ListView)).controller ??
                fail('The list has no scroll controller'))
            .position;
    // RawScrollbar measures its track from the scrollable's viewport rather
    // than from its own box, so a bar wrapping the heading as well subtracts
    // that height twice -- once because the rows exclude it, again from any
    // padding meant to clear it -- and the thumb stops a heading short of the
    // last row. Its box has to be the rows.
    expect(bar.top, list.top);
    expect(bar.height, closeTo(position.viewportDimension, 0.01));
  });

  testWidgets('short tables do not request a permanent vertical thumb', (
    tester,
  ) async {
    await _pumpTable(tester, rows: tableRows(count: 5));
    expect(
      tester
          .widget<RawScrollbar>(
            find.byKey(const Key('appTableVerticalScrollbar')),
          )
          .thumbVisibility,
      isFalse,
    );
    await _pumpTable(tester);
    expect(
      tester
          .widget<RawScrollbar>(
            find.byKey(const Key('appTableVerticalScrollbar')),
          )
          .thumbVisibility,
      isTrue,
    );
  });

  testWidgets('frozen and scrolling halves expose one accessible row action', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await _pumpTable(tester, rows: tableRows(onTap: () {}), frozen: 2);
      var taps = 0;
      void count(SemanticsNode node) {
        if (node.getSemanticsData().hasAction(SemanticsAction.tap)) taps++;
        node.visitChildren((child) {
          count(child);
          return true;
        });
      }

      count(tester.getSemantics(find.byKey(const ValueKey('row-0'))));
      expect(taps, 1);
    } finally {
      handle.dispose();
    }
  });

  Future<void> pumpBare(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a table that fills its height needs a bounded one', (
    tester,
  ) async {
    await pumpBare(
      tester,
      SingleChildScrollView(
        child: AppTable(columns: tableColumns, rows: tableRows(count: 3)),
      ),
    );

    expect(
      tester.takeException(),
      isA<FlutterError>().having(
        (error) => error.message,
        'message',
        contains('AppTable requires a bounded height'),
      ),
    );
  });

  testWidgets('a table fitted to its rows is the height of them', (
    tester,
  ) async {
    await pumpBare(
      tester,
      SingleChildScrollView(
        child: SizedBox(
          width: 1280,
          child: AppTable(
            columns: tableColumns,
            rows: tableRows(count: 3),
            fitToRows: true,
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    final heading = tester
        .getSize(find.byKey(const Key('appTableHeaderBackground')))
        .height;
    final row = tester.getSize(find.byKey(const ValueKey('row-0'))).height;
    expect(
      tester.getSize(find.byType(AppTable)).height,
      closeTo(heading + row * 3, 0.01),
    );
    expect(
      tester
          .widget<RawScrollbar>(
            find.byKey(const Key('appTableVerticalScrollbar')),
          )
          .thumbVisibility,
      isFalse,
    );
  });

  testWidgets('a table with no rows shows what it is given instead', (
    tester,
  ) async {
    await pumpBare(
      tester,
      const SizedBox(
        width: 600,
        height: 400,
        child: AppTable(
          columns: tableColumns,
          rows: [],
          empty: Text('Nothing to show'),
        ),
      ),
    );

    expect(find.text('Nothing to show'), findsOneWidget);
    expect(find.text('Name'), findsOneWidget, reason: 'the heading stays');
  });

  testWidgets('a cell shows as many lines as it allows, later ones styled '
      'apart', (tester) async {
    const later = TextStyle(color: Colors.red);
    await pumpBare(
      tester,
      const SizedBox(
        width: 600,
        height: 400,
        child: AppTable(
          columns: [AppColumn.text('Name'), AppColumn.numeric('Score')],
          rows: [
            AppRow(
              cells: [
                AppCell.text(
                  'First\nSecond\nThird',
                  maxLines: 2,
                  laterLinesStyle: later,
                ),
                AppCell.text('1\n200', maxLines: 2),
              ],
            ),
          ],
        ),
      ),
    );

    expect(find.text('First'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);
    expect(find.text('Third'), findsNothing);
    expect(tester.widget<Text>(find.text('Second')).style?.color, Colors.red);
    expect(
      tester.widget<Text>(find.text('First')).style?.color,
      isNot(Colors.red),
    );
    // A numeric cell's lines line up on their right, as numbers do.
    expect(
      tester.getTopRight(find.text('1')).dx,
      closeTo(tester.getTopRight(find.text('200')).dx, 0.01),
    );
    expect(tester.widget<Text>(find.text('200')).textAlign, TextAlign.end);
  });

  testWidgets('scrolling a cut-short heading is not news to the page', (
    tester,
  ) async {
    // The floating controls listen for the page's scrolling; reading a long
    // heading is not scrolling the page.
    var pageScrolls = 0;
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: Scaffold(
          body: NotificationListener<ScrollNotification>(
            onNotification: (_) {
              pageScrolls++;
              return false;
            },
            child: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(3.2)),
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 360,
                  height: 200,
                  child: AppTable(
                    columns: tableColumns,
                    rows: tableRows(),
                    frozenLeading: 2,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    pageScrolls = 0;
    final headingScroller = find.ancestor(
      of: find.text('Name'),
      matching: find.byType(SingleChildScrollView),
    );
    expect(headingScroller, findsOneWidget);

    await tester.drag(headingScroller, const Offset(0, -40));
    await tester.pumpAndSettle();

    expect(
      tester.widget<SingleChildScrollView>(headingScroller).controller?.offset,
      greaterThan(0),
      reason: 'the heading scrolled',
    );
    expect(pageScrolls, 0);
    expect(tester.takeException(), isNull);
  });
}
