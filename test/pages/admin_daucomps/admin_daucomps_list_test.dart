import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_list.dart';
import 'package:daufootytipping/view_models/app_controls_viewmodel.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../../mocks/mock_daucomps_viewmodel.dart';
import '../../support/app_controls_test_app.dart';

void main() {
  late MockDAUCompsViewModel dauCompsViewModel;
  late AppControlsViewModel appControls;

  setUp(() async {
    await di.reset();
    appControls = registerAppControlsViewModel();
    addTearDown(appControls.dispose);
    dauCompsViewModel = MockDAUCompsViewModel();
    when(() => dauCompsViewModel.addListener(any())).thenAnswer((_) {});
    when(() => dauCompsViewModel.removeListener(any())).thenAnswer((_) {});
    di.registerSingleton<DAUCompsViewModel>(dauCompsViewModel);
  });

  tearDown(() async {
    await di.reset();
  });

  void loaded(List<DAUComp> comps) {
    // One future, as the view model gives: its initial load happens once.
    final Future<void> loadComplete = Future<void>.value();
    when(() => dauCompsViewModel.initialDAUCompLoadComplete)
        .thenAnswer((_) => loadComplete);
    when(() => dauCompsViewModel.daucomps).thenReturn(comps);
  }

  Future<void> pumpList(WidgetTester tester) async {
    await tester.pumpWidget(
      appWithControls(appControls, home: const DAUCompsListPage()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists the comps by name, newest first', (tester) async {
    loaded([
      _comp('c1', 'DAU 2024'),
      _comp('c3', 'DAU 2026'),
      _comp('c2', 'DAU 2025'),
    ]);

    await pumpList(tester);

    final names = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((tile) => (tile.title as Text?)?.data)
        .toList();
    expect(names, ['DAU 2026', 'DAU 2025', 'DAU 2024']);
    expect(find.text('No Records'), findsNothing);
  });

  testWidgets('a change to the comps does not show the spinner again', (
    tester,
  ) async {
    final listeners = <VoidCallback>[];
    when(() => dauCompsViewModel.addListener(any())).thenAnswer(
      (invocation) =>
          listeners.add(invocation.positionalArguments.first as VoidCallback),
    );
    loaded([_comp('c1', 'DAU 2026')]);

    await pumpList(tester);
    expect(find.text('DAU 2026'), findsOneWidget);
    expect(listeners, isNotEmpty, reason: 'the page listens for changes');

    when(() => dauCompsViewModel.daucomps)
        .thenReturn([_comp('c1', 'DAU 2026 renamed')]);
    for (final listener in listeners) {
      listener();
    }
    await tester.pump();

    // The first frame after the change shows it, with no spinner between.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('DAU 2026 renamed'), findsOneWidget);
  });

  testWidgets('shows No Records when there are no comps', (tester) async {
    loaded(const []);

    await pumpList(tester);

    expect(find.text('No Records'), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('shows the spinner until the comps have loaded', (tester) async {
    final load = Completer<void>();
    when(() => dauCompsViewModel.initialDAUCompLoadComplete)
        .thenAnswer((_) => load.future);
    when(() => dauCompsViewModel.daucomps)
        .thenReturn([_comp('c1', 'DAU 2026')]);

    await tester.pumpWidget(
      appWithControls(appControls, home: const DAUCompsListPage()),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('DAU 2026'), findsNothing);

    load.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('DAU 2026'), findsOneWidget);
  });
}

DAUComp _comp(String dbKey, String name) {
  return DAUComp(
    dbkey: dbKey,
    name: name,
    aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
    nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
    daurounds: [],
  );
}
