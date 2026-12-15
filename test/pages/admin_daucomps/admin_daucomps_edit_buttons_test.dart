import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/services/comp_admin_actions.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_buttons.dart';
import 'package:daufootytipping/view_models/admin_comp_editor.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockCompAdminActions extends Mock implements CompAdminActions {}

class MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class MockConfigViewModel extends Mock implements ConfigViewModel {}

class MockGamesViewModel extends Mock implements GamesViewModel {}

class MockDatabaseReference extends Mock implements DatabaseReference {}

class MockDatabaseEvent extends Mock implements DatabaseEvent {}

class MockDataSnapshot extends Mock implements DataSnapshot {}

/// Stands in for the corner action the edit page offers: a button that runs the
/// same update flow, so these tests keep exercising the flow itself.
class _RunUpdatesHarness extends StatelessWidget {
  const _RunUpdatesHarness({required this.editor});

  final AdminCompEditor editor;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: () => runAdminUpdates(context: context, editor: editor),
      child: const Text('Run Updates'),
    );
  }
}

void main() {
  late MockDAUCompsViewModel dauCompsViewModel;
  late _MockCompAdminActions compAdminActions;
  late MockConfigViewModel configViewModel;
  late MockGamesViewModel gamesViewModel;
  late DAUComp comp;
  late AdminCompEditor editor;

  setUp(() {
    dauCompsViewModel = MockDAUCompsViewModel();
    compAdminActions = _MockCompAdminActions();
    configViewModel = MockConfigViewModel();
    gamesViewModel = MockGamesViewModel();

    comp = DAUComp(
      dbkey: 'comp-1',
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );

    when(() => dauCompsViewModel.addListener(any())).thenReturn(null);
    when(() => dauCompsViewModel.removeListener(any())).thenReturn(null);
    when(() => dauCompsViewModel.dispose()).thenReturn(null);
    when(() => dauCompsViewModel.selectedDAUComp).thenReturn(comp);
    when(() => dauCompsViewModel.unassignedGames).thenReturn(const []);
    when(() => dauCompsViewModel.splitRoundGames).thenReturn(const []);
    when(() => compAdminActions.isDownloading).thenReturn(false);
    when(() => dauCompsViewModel.otherViewModelsLoadComplete)
        .thenAnswer((_) async {});
    when(() => dauCompsViewModel.gamesViewModel).thenReturn(gamesViewModel);
    when(gamesViewModel.getGames).thenAnswer((_) async => const []);
    when(() => compAdminActions.downloadFixtures(comp))
        .thenAnswer((_) async => 'Fixture download complete.');
    when(() => compAdminActions.rescore(comp))
        .thenAnswer((_) async => 'Backend rescore complete.');

    editor = AdminCompEditor(
      comp: comp,
      configViewModel: configViewModel,
      isSavedActive: () => false,
      adminViewModel: dauCompsViewModel,
      actions: compAdminActions,
    );
    addTearDown(editor.dispose);
  });

  testWidgets(
    'shows manual repair steps with fixture download off by default',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: _RunUpdatesHarness(editor: editor)),
        ),
      );

      await tester.tap(find.text('Run Updates'));
      await tester.pumpAndSettle();

      expect(find.text('Run admin updates'), findsOneWidget);
      expect(
        find.text(
          'Fixture downloads and scoring updates are normally handled automatically. Use these manual repair steps only when you see fixture, scoring, or average point issues.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, 'Download fixtures'),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, 'Recalculate scoring'),
            )
            .value,
        isTrue,
      );
      expect(find.textContaining('Fixture status'), findsNothing);
      expect(find.text('Nothing to do'), findsNothing);
      expect(find.text('Rebuild game averages'), findsNothing);
    },
  );

  testWidgets('runs manual scoring through the backend', (tester) async {
    final busyStates = <bool>[];
    editor.addListener(() {
      if (busyStates.isEmpty || busyStates.last != editor.busy) {
        busyStates.add(editor.busy);
      }
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: _RunUpdatesHarness(editor: editor)),
      ),
    );

    await tester.tap(find.text('Run Updates'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    expect(busyStates, contains(true));
    expect(find.text('Backend rescore complete.'), findsOneWidget);
    verifyNever(() => compAdminActions.downloadFixtures(comp));
    verify(() => compAdminActions.rescore(comp)).called(1);

    expect(busyStates.last, false);
  });

  testWidgets('skips UI scoring after backend fixture download', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: _RunUpdatesHarness(editor: editor)),
      ),
    );

    await tester.tap(find.text('Run Updates'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckboxListTile, 'Download fixtures'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    verify(() => compAdminActions.downloadFixtures(comp)).called(1);
    verifyNever(() => compAdminActions.rescore(comp));
    expect(find.text('Fixture download complete.'), findsOneWidget);
  });

  testWidgets('shows progress dialog while manual admin update is running', (
    tester,
  ) async {
    final reportCompleter = Completer<String>();
    when(() => compAdminActions.rescore(comp))
        .thenAnswer((_) => reportCompleter.future);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: _RunUpdatesHarness(editor: editor)),
      ),
    );

    await tester.tap(find.text('Run Updates'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();

    expect(find.text('Running updates'), findsOneWidget);
    expect(find.text('Updating scores...'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    reportCompleter.complete('Backend rescore complete.');
    await tester.pumpAndSettle();

    expect(find.text('Backend rescore complete.'), findsOneWidget);
  });

  testWidgets('shows configuration detail for a rescore StateError', (
    tester,
  ) async {
    when(() => compAdminActions.rescore(comp))
        .thenThrow(StateError('Backend scoring URL is not configured.'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: _RunUpdatesHarness(editor: editor)),
      ),
    );

    await tester.tap(find.text('Run Updates'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Backend scoring URL is not configured.'),
      findsOneWidget,
    );
  });

  testWidgets('shows the backend completion message once', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: _RunUpdatesHarness(editor: editor)),
      ),
    );

    await tester.tap(find.text('Run Updates'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();

    expect(find.text('Backend rescore complete.'), findsOneWidget);
  });

  testWidgets('shows applied fixture status from the new schema', (
    tester,
  ) async {
    final mockStatusRef = MockDatabaseReference();
    final mockStatusEvent = MockDatabaseEvent();
    final mockStatusSnapshot = MockDataSnapshot();
    final controller = StreamController<DatabaseEvent>();
    final now = DateTime.now().toUtc();

    when(() => mockStatusRef.onValue).thenAnswer((_) => controller.stream);
    when(() => mockStatusEvent.snapshot).thenReturn(mockStatusSnapshot);
    when(() => mockStatusSnapshot.value).thenReturn({
      'state': 'applied',
      'lastCheckedAt': now.subtract(const Duration(hours: 3)).toIso8601String(),
      'lastAppliedAt': now.subtract(const Duration(days: 1)).toIso8601String(),
      'message': 'Fixture data loaded.',
    });

    addTearDown(controller.close);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FixtureDownloadStatusBanner(
            comp: comp,
            statusReference: mockStatusRef,
          ),
        ),
      ),
    );

    controller.add(mockStatusEvent);
    await tester.pumpAndSettle();

    expect(find.text('Fixture changes applied'), findsOneWidget);
    expect(
      find.textContaining('Fixture changes last applied 1 day ago.'),
      findsOneWidget,
    );
  });

  testWidgets('shows nothing_to_do status from the new schema', (tester) async {
    final mockStatusRef = MockDatabaseReference();
    final mockStatusEvent = MockDatabaseEvent();
    final mockStatusSnapshot = MockDataSnapshot();
    final controller = StreamController<DatabaseEvent>();
    final now = DateTime.now().toUtc();

    when(() => mockStatusRef.onValue).thenAnswer((_) => controller.stream);
    when(() => mockStatusEvent.snapshot).thenReturn(mockStatusSnapshot);
    when(() => mockStatusSnapshot.value).thenReturn({
      'state': 'nothing_to_do',
      'lastCheckedAt': now.subtract(const Duration(hours: 2)).toIso8601String(),
      'message': 'No started games without fixture results were found.',
    });

    addTearDown(controller.close);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FixtureDownloadStatusBanner(
            comp: comp,
            statusReference: mockStatusRef,
          ),
        ),
      ),
    );

    controller.add(mockStatusEvent);
    await tester.pumpAndSettle();

    expect(find.text('Nothing to do'), findsOneWidget);
    expect(find.textContaining('Last checked 2 hours ago.'), findsOneWidget);
  });
}
