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

  Future<void> pumpList(WidgetTester tester) async {
    await tester.pumpWidget(
      appWithControls(appControls, home: const DAUCompsListPage()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists the comps by name, newest first', (tester) async {
    when(() => dauCompsViewModel.getDAUcomps()).thenAnswer(
      (_) async => [
        _comp('c1', 'DAU 2024'),
        _comp('c3', 'DAU 2026'),
        _comp('c2', 'DAU 2025'),
      ],
    );

    await pumpList(tester);

    final names = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((tile) => (tile.title as Text?)?.data)
        .toList();
    expect(names, ['DAU 2026', 'DAU 2025', 'DAU 2024']);
    expect(find.text('No Records'), findsNothing);
  });

  testWidgets('shows No Records when there are no comps', (tester) async {
    when(() => dauCompsViewModel.getDAUcomps()).thenAnswer((_) async => []);

    await pumpList(tester);

    expect(find.text('No Records'), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('shows No Records when the comps fail to load', (tester) async {
    when(() => dauCompsViewModel.getDAUcomps())
        .thenAnswer((_) => Future<List<DAUComp>>.error(StateError('offline')));

    await pumpList(tester);

    expect(find.text('No Records'), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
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
