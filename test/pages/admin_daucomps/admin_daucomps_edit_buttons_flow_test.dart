import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/services/comp_admin_actions.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_buttons.dart';
import 'package:daufootytipping/view_models/admin_comp_editor.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockCompAdminActions extends Mock implements CompAdminActions {}

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockConfigViewModel extends Mock implements ConfigViewModel {}

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _OwnedRunUpdatesButton extends StatefulWidget {
  const _OwnedRunUpdatesButton({required this.editor});

  final AdminCompEditor editor;

  @override
  State<_OwnedRunUpdatesButton> createState() => _OwnedRunUpdatesButtonState();
}

class _OwnedRunUpdatesButtonState extends State<_OwnedRunUpdatesButton> {
  @override
  void dispose() {
    widget.editor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: () => runAdminUpdates(context: context, editor: widget.editor),
      child: const Text('Run Updates'),
    );
  }
}

/// The checks, steps, messages and errors of the manual admin update flow.
void main() {
  late _MockDAUCompsViewModel viewModel;
  late _MockCompAdminActions compAdminActions;
  late _MockConfigViewModel configViewModel;
  late _MockGamesViewModel gamesViewModel;
  late DAUComp comp;
  late AdminCompEditor editor;
  late List<bool> holds;

  setUpAll(() {
    registerFallbackValue(
      DAUComp(
        dbkey: 'fallback',
        name: 'Fallback',
        aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
        nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
        daurounds: const [],
      ),
    );
  });

  setUp(() {
    viewModel = _MockDAUCompsViewModel();
    compAdminActions = _MockCompAdminActions();
    configViewModel = _MockConfigViewModel();
    gamesViewModel = _MockGamesViewModel();
    holds = [];
    comp = DAUComp(
      dbkey: 'comp-1',
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );
    when(() => viewModel.addListener(any())).thenReturn(null);
    when(() => viewModel.removeListener(any())).thenReturn(null);
    when(() => viewModel.dispose()).thenReturn(null);
    when(() => viewModel.selectedDAUComp).thenReturn(comp);
    when(() => viewModel.unassignedGames).thenReturn(const []);
    when(() => viewModel.splitRoundGames).thenReturn(const []);
    when(() => compAdminActions.isDownloading).thenReturn(false);
    when(() => viewModel.otherViewModelsLoadComplete).thenAnswer((_) async {});
    when(() => viewModel.gamesViewModel).thenReturn(gamesViewModel);
    when(gamesViewModel.getGames).thenAnswer((_) async => const []);
    when(() => compAdminActions.downloadFixtures(comp))
        .thenAnswer((_) async => 'Fixture download complete.');
    when(() => compAdminActions.rescore(comp))
        .thenAnswer((_) async => 'Backend rescore complete.');

    editor =
        AdminCompEditor(
          comp: comp,
          configViewModel: configViewModel,
          isSavedActive: () => false,
          adminViewModel: viewModel,
          actions: compAdminActions,
        )..addListener(() {
          if (holds.isEmpty || holds.last != editor.busy) {
            if (editor.busy || holds.isNotEmpty) {
              holds.add(editor.busy);
            }
          }
        });
  });

  /// Opens the steps dialog from a page that stands in for the edit page.
  Future<void> openSteps(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: _OwnedRunUpdatesButton(editor: editor)),
      ),
    );
    await tester.tap(find.text('Run Updates'));
    await tester.pumpAndSettle();
  }

  Future<void> toggle(WidgetTester tester, String step) async {
    await tester.tap(find.widgetWithText(CheckboxListTile, step));
    await tester.pump();
  }

  Future<void> run(WidgetTester tester) async {
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();
  }

  SnackBar snackBar(WidgetTester tester) =>
      tester.widget<SnackBar>(find.byType(SnackBar));

  void expectNothingRan() {
    verifyNever(() => compAdminActions.downloadFixtures(any()));
    verifyNever(() => compAdminActions.rescore(any()));
    expect(holds, isEmpty);
  }

  testWidgets('a download already running stops it before the dialog', (
    tester,
  ) async {
    when(() => compAdminActions.isDownloading).thenReturn(true);

    await openSteps(tester);

    expect(find.text('Run admin updates'), findsNothing);
    expect(find.text('Fixture download already in progress'), findsOneWidget);
    expect(snackBar(tester).backgroundColor, League.afl.colour);
    expectNothingRan();
  });

  testWidgets('Cancel runs nothing', (tester) async {
    await openSteps(tester);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Run admin updates'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expectNothingRan();
  });

  testWidgets('with no step ticked it asks for one and runs nothing', (
    tester,
  ) async {
    await openSteps(tester);
    await toggle(tester, 'Recalculate scoring');
    expect(
      tester
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, 'Recalculate scoring'),
          )
          .value,
      isFalse,
    );

    await run(tester);

    expect(find.text('Select at least one update step.'), findsOneWidget);
    expect(snackBar(tester).backgroundColor, Colors.orange);
    expectNothingRan();
  });

  testWidgets('fixtures alone download, show progress, then the result', (
    tester,
  ) async {
    final download = Completer<String>();
    when(() => compAdminActions.downloadFixtures(comp))
        .thenAnswer((_) => download.future);
    await openSteps(tester);
    await toggle(tester, 'Download fixtures');
    await toggle(tester, 'Recalculate scoring');

    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(holds, [true]);
    expect(find.text('Downloading fixtures...'), findsOneWidget);

    download.complete('Fixture download complete.');
    await tester.pumpAndSettle();

    verifyNever(() => compAdminActions.rescore(any()));
    expect(find.text('Running updates'), findsNothing);
    expect(find.text('Fixture download complete.'), findsOneWidget);
    expect(snackBar(tester).backgroundColor, Colors.green);
    expect(snackBar(tester).duration, const Duration(seconds: 4));
    expect(holds, [true, false]);
  });

  testWidgets('both steps skip UI rescore because backend download rescores', (
    tester,
  ) async {
    await openSteps(tester);
    await toggle(tester, 'Download fixtures');

    await run(tester);

    verify(() => compAdminActions.downloadFixtures(comp)).called(1);
    verifyNever(() => compAdminActions.rescore(any()));
    expect(find.text('Fixture download complete.'), findsOneWidget);
    expect(find.text('Backend rescore complete.'), findsNothing);
  });

  testWidgets('scoring alone runs backend rescore with progress', (
    tester,
  ) async {
    final rescore = Completer<String>();
    when(() => compAdminActions.rescore(comp))
        .thenAnswer((_) => rescore.future);
    await openSteps(tester);
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('Updating scores...'), findsOneWidget);
    verifyNever(() => compAdminActions.downloadFixtures(any()));

    rescore.complete('Backend rescore complete.');
    await tester.pumpAndSettle();
    verify(() => compAdminActions.rescore(comp)).called(1);
    expect(find.text('Backend rescore complete.'), findsOneWidget);
  });

  testWidgets('a failed download stops the rescore', (tester) async {
    when(() => compAdminActions.downloadFixtures(comp))
        .thenAnswer((_) async => throw Exception('socket closed'));
    await openSteps(tester);
    await toggle(tester, 'Download fixtures');

    await run(tester);

    verifyNever(() => compAdminActions.rescore(any()));
    expect(
      find.text('Could not update scores. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('an error while the progress shows closes it', (tester) async {
    final rescore = Completer<String>();
    when(() => compAdminActions.rescore(comp))
        .thenAnswer((_) => rescore.future);
    await openSteps(tester);
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Running updates'), findsOneWidget);

    rescore.completeError(Exception('socket closed'));
    await tester.pumpAndSettle();

    expect(find.text('Running updates'), findsNothing);
    expect(find.text('Run Updates'), findsOneWidget);
    expect(
      find.text('Could not update scores. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'a StateError during update closes progress and leaves page open',
    (tester) async {
      when(() => compAdminActions.rescore(comp))
          .thenThrow(StateError('cannot hold'));
      await openSteps(tester);

      await run(tester);

      expect(find.text('Running updates'), findsNothing);
      expect(find.text('Run Updates'), findsOneWidget);
      expect(
        find.text('Could not update scores (cannot hold). Please try again.'),
        findsOneWidget,
      );
      expect(holds, [true, false]);
    },
  );

  testWidgets('a page closed mid-update is left alone', (tester) async {
    final rescore = Completer<String>();
    when(() => compAdminActions.rescore(comp))
        .thenAnswer((_) => rescore.future);
    await openSteps(tester);
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('Running updates'), findsOneWidget);

    // A different root, so the page and its dialog are gone.
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Text('elsewhere'),
      ),
    );
    rescore.complete('Backend rescore complete.');
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(holds, [true]);
  });

  testWidgets('a page closed before the progress dialog opens skips updates', (
    tester,
  ) async {
    await openSteps(tester);
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Text('elsewhere'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));

    expect(tester.takeException(), isNull);
    verifyNever(() => compAdminActions.downloadFixtures(any()));
    verifyNever(() => compAdminActions.rescore(any()));
    expect(holds, isEmpty);
  });

  group('a failed update closes the progress and says why', () {
    Future<void> failWith(
      WidgetTester tester,
      Object error, {
      bool fixturesOnly = false,
    }) async {
      when(() => compAdminActions.rescore(comp)).thenThrow(error);
      when(() => compAdminActions.downloadFixtures(comp)).thenThrow(error);
      await openSteps(tester);
      if (fixturesOnly) {
        await toggle(tester, 'Download fixtures');
        await toggle(tester, 'Recalculate scoring');
      }
      await run(tester);
      expect(find.text('Running updates'), findsNothing);
      expect(snackBar(tester).backgroundColor, Colors.orange);
      expect(snackBar(tester).duration, const Duration(seconds: 6));
      expect(holds, [true, false]);
    }

    testWidgets('a backend error with detail', (tester) async {
      await failWith(
        tester,
        FirebaseFunctionsException(message: ' boom ', code: 'internal'),
      );

      expect(
        find.text(
          'Could not update scores (internal: boom). Please try again.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a backend error with no detail', (tester) async {
      await failWith(
        tester,
        FirebaseFunctionsException(message: '  ', code: 'unavailable'),
      );

      expect(
        find.text('Could not update scores (unavailable). Please try again.'),
        findsOneWidget,
      );
    });

    testWidgets('any other error while scoring', (tester) async {
      await failWith(tester, Exception('socket closed'));

      expect(
        find.text('Could not update scores. Please try again.'),
        findsOneWidget,
      );
    });

    testWidgets('any other error while only downloading', (tester) async {
      await failWith(tester, Exception('socket closed'), fixturesOnly: true);

      expect(
        find.text('Could not complete the update. Please try again.'),
        findsOneWidget,
      );
    });
  });
}
