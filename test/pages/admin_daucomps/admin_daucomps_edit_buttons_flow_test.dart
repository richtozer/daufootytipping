import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_buttons.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

/// The checks, steps, messages and errors of the manual admin update flow.
void main() {
  late _MockDAUCompsViewModel viewModel;
  late DAUComp comp;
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
    holds = [];
    comp = DAUComp(
      dbkey: 'comp-1',
      name: 'Test Comp',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );
    when(() => viewModel.isDownloading).thenReturn(false);
    when(() => viewModel.lastFixtureDownloadRanViaCloudFunction)
        .thenReturn(false);
    when(() => viewModel.getNetworkFixtureData(comp))
        .thenAnswer((_) async => 'Fixture download complete.');
    when(() => viewModel.rescoreWithBackend(comp))
        .thenAnswer((_) async => 'Backend rescore complete.');
  });

  /// Opens the steps dialog from a page that stands in for the edit page.
  /// [onDisableBack] stands in for the page's hold, which records by default.
  Future<void> openSteps(
    WidgetTester tester, {
    ValueChanged<bool>? onDisableBack,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => runAdminUpdates(
                context: context,
                dauCompsViewModel: viewModel,
                daucomp: comp,
                onDisableBack: onDisableBack ?? holds.add,
              ),
              child: const Text('Run Updates'),
            ),
          ),
        ),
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
    verifyNever(() => viewModel.getNetworkFixtureData(any()));
    verifyNever(() => viewModel.rescoreWithBackend(any()));
    expect(holds, isEmpty);
  }

  testWidgets('a download already running stops it before the dialog', (
    tester,
  ) async {
    when(() => viewModel.isDownloading).thenReturn(true);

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
    when(() => viewModel.getNetworkFixtureData(comp))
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

    verifyNever(() => viewModel.rescoreWithBackend(any()));
    expect(find.text('Running updates'), findsNothing);
    expect(find.text('Fixture download complete.'), findsOneWidget);
    expect(snackBar(tester).backgroundColor, Colors.green);
    expect(snackBar(tester).duration, const Duration(seconds: 4));
    expect(holds, [true, false]);
  });

  testWidgets('both steps show the scoring result, not the download one', (
    tester,
  ) async {
    await openSteps(tester);
    await toggle(tester, 'Download fixtures');

    await run(tester);

    verify(() => viewModel.getNetworkFixtureData(comp)).called(1);
    verify(() => viewModel.rescoreWithBackend(comp)).called(1);
    expect(find.text('Backend rescore complete.'), findsOneWidget);
    expect(find.text('Fixture download complete.'), findsNothing);
  });

  testWidgets('scoring alone rescores even after a backend download', (
    tester,
  ) async {
    // Left over from an earlier download: this run downloads nothing.
    when(() => viewModel.lastFixtureDownloadRanViaCloudFunction)
        .thenReturn(true);
    await openSteps(tester);

    await run(tester);

    verifyNever(() => viewModel.getNetworkFixtureData(any()));
    verify(() => viewModel.rescoreWithBackend(comp)).called(1);
    expect(find.text('Backend rescore complete.'), findsOneWidget);
  });

  testWidgets('both steps run in order, with the progress following', (
    tester,
  ) async {
    final download = Completer<String>();
    final rescore = Completer<String>();
    when(() => viewModel.getNetworkFixtureData(comp))
        .thenAnswer((_) => download.future);
    when(() => viewModel.rescoreWithBackend(comp))
        .thenAnswer((_) => rescore.future);
    await openSteps(tester);
    await toggle(tester, 'Download fixtures');
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('Downloading fixtures...'), findsOneWidget);
    verifyNever(() => viewModel.rescoreWithBackend(any()));

    download.complete('Fixture download complete.');
    await tester.pump();
    expect(find.text('Updating scores...'), findsOneWidget);

    rescore.complete('Backend rescore complete.');
    await tester.pumpAndSettle();
    expect(find.text('Backend rescore complete.'), findsOneWidget);
  });

  testWidgets('the backend download is judged once it has run', (tester) async {
    var ranOnBackend = false;
    when(() => viewModel.lastFixtureDownloadRanViaCloudFunction)
        .thenAnswer((_) => ranOnBackend);
    when(() => viewModel.getNetworkFixtureData(comp)).thenAnswer((_) async {
      ranOnBackend = true;
      return 'Fixture download complete.';
    });
    await openSteps(tester);
    await toggle(tester, 'Download fixtures');

    await run(tester);

    verifyNever(() => viewModel.rescoreWithBackend(any()));
    expect(find.text('Fixture download complete.'), findsOneWidget);
  });

  testWidgets('a failed download stops the rescore', (tester) async {
    when(() => viewModel.getNetworkFixtureData(comp))
        .thenAnswer((_) async => throw Exception('socket closed'));
    await openSteps(tester);
    await toggle(tester, 'Download fixtures');

    await run(tester);

    verifyNever(() => viewModel.rescoreWithBackend(any()));
    expect(
      find.text('Could not update scores. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('an error while the progress shows closes it', (tester) async {
    final rescore = Completer<String>();
    when(() => viewModel.rescoreWithBackend(comp))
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

  testWidgets('an error before the progress shows leaves the page open', (
    tester,
  ) async {
    await openSteps(
      tester,
      onDisableBack: (hold) {
        holds.add(hold);
        if (hold) throw StateError('cannot hold');
      },
    );

    await run(tester);

    expect(find.text('Running updates'), findsNothing);
    expect(find.text('Run Updates'), findsOneWidget);
    expect(
      find.text('Could not update scores (cannot hold). Please try again.'),
      findsOneWidget,
    );
    expect(holds, [true, false]);
    verifyNever(() => viewModel.rescoreWithBackend(any()));
  });

  testWidgets('a page closed mid-update is left alone', (tester) async {
    final rescore = Completer<String>();
    when(() => viewModel.rescoreWithBackend(comp))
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

  group('a failed update closes the progress and says why', () {
    Future<void> failWith(
      WidgetTester tester,
      Object error, {
      bool fixturesOnly = false,
    }) async {
      when(() => viewModel.rescoreWithBackend(comp)).thenThrow(error);
      when(() => viewModel.getNetworkFixtureData(comp)).thenThrow(error);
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
