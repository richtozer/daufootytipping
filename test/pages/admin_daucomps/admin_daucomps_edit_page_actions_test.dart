import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/services/comp_admin_actions.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_datetimepickerfield.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_form.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_rounds_table.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_warning.dart';
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/view_models/app_controls_viewmodel.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/widgets/app_admin_page.dart';
import 'package:daufootytipping/widgets/app_nav/app_glass_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../../support/app_controls_test_app.dart';

class _MockCompAdminActions extends Mock implements CompAdminActions {}

class _MockDauCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _MockConfigViewModel extends Mock implements ConfigViewModel {}

/// What the comp edit page does with the admin's actions: the active switch,
/// form edits, round start edits, the information button and Save.
void main() {
  late _MockDauCompsViewModel globalDauCompsViewModel;
  late _MockDauCompsViewModel pageDauCompsViewModel;
  late _MockCompAdminActions compAdminActions;
  late _MockConfigViewModel configViewModel;
  late AppControlsViewModel appControls;
  late DAURound viewedRound;
  late DAUComp activeComp;
  late DAUComp viewedComp;

  setUpAll(() {
    registerFallbackValue(CompDraft());
  });

  setUp(() async {
    await di.reset();
    appControls = registerAppControlsViewModel();
    globalDauCompsViewModel = _MockDauCompsViewModel();
    pageDauCompsViewModel = _MockDauCompsViewModel();
    compAdminActions = _MockCompAdminActions();
    final gamesViewModel = _MockGamesViewModel();
    viewedRound = _round(3, DateTime.utc(2024, 3, 14));
    activeComp = _comp('active-comp', [_round(26, DateTime.utc(2026, 3, 1))]);
    viewedComp = _comp('viewed-comp', [viewedRound]);

    when(() => globalDauCompsViewModel.activeDAUComp).thenReturn(activeComp);
    when(() => pageDauCompsViewModel.addListener(any())).thenAnswer((_) {});
    when(() => pageDauCompsViewModel.removeListener(any())).thenAnswer((_) {});
    when(() => pageDauCompsViewModel.selectedDAUComp).thenReturn(viewedComp);
    when(() => pageDauCompsViewModel.unassignedGames).thenReturn(const []);
    when(() => pageDauCompsViewModel.splitRoundGames).thenReturn(const []);
    when(() => compAdminActions.isDownloading).thenReturn(false);
    when(() => pageDauCompsViewModel.otherViewModelsLoadComplete)
        .thenAnswer((_) async {});
    when(() => pageDauCompsViewModel.gamesViewModel).thenReturn(gamesViewModel);
    when(() => pageDauCompsViewModel.linkGamesWithRounds(any()))
        .thenAnswer((_) async {});
    when(() => gamesViewModel.addListener(any())).thenAnswer((_) {});
    when(() => gamesViewModel.removeListener(any())).thenAnswer((_) {});
    when(gamesViewModel.getGames).thenAnswer((_) async => const []);
    di.registerSingleton<DAUCompsViewModel>(globalDauCompsViewModel);
    configViewModel = _MockConfigViewModel();
    when(() => configViewModel.setConfigCurrentDAUComp(any()))
        .thenAnswer((_) async {});
    di.registerSingleton<ConfigViewModel>(configViewModel);
  });

  tearDown(() async {
    await di.reset();
  });

  /// Opens the page on [comp], or on a new comp when null, over a home page,
  /// so it can close.
  Future<void> openPage(WidgetTester tester, DAUComp? comp) async {
    await tester.pumpWidget(
      appWithControls(appControls, home: const Text('home')),
    );
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            MaterialPageRoute<void>(
              builder: (_) => DAUCompsEditPage(
                comp,
                adminDauCompsViewModel: pageDauCompsViewModel,
                actions: compAdminActions,
              ),
            ),
          ),
    );
    await tester.pumpAndSettle();
  }

  AppGlassAction saveAction(WidgetTester tester) => tester
      .widget<AppAdminPage>(find.byType(AppAdminPage))
      .actions
      .singleWhere((action) => action.label == 'Save');

  bool canLeave(WidgetTester tester) => tester
      .widget<PopScope<Object?>>(
        find.descendant(
          of: find.byType(DAUCompsEditPage),
          matching: find.byWidgetPredicate((widget) => widget is PopScope),
        ),
      )
      .canPop;

  AdminDaucompsEditForm form(WidgetTester tester) =>
      tester.widget<AdminDaucompsEditForm>(find.byType(AdminDaucompsEditForm));

  testWidgets('the page redraws when its view model changes', (tester) async {
    final listeners = <VoidCallback>[];
    when(() => pageDauCompsViewModel.addListener(any())).thenAnswer(
      (invocation) =>
          listeners.add(invocation.positionalArguments.first as VoidCallback),
    );
    await openPage(tester, viewedComp);
    expect(find.text(kUnassignedGamesWarningTitle), findsNothing);

    when(() => pageDauCompsViewModel.unassignedGames).thenReturn([
      Game(
        dbkey: 'nrl-00-001',
        league: League.nrl,
        homeTeam: Team(dbkey: 'home-0', name: 'Home', league: League.nrl),
        awayTeam: Team(dbkey: 'away-0', name: 'Away', league: League.nrl),
        location: 'Test Stadium',
        startTimeUTC: DateTime.utc(2024, 3, 1),
        fixtureRoundNumber: 0,
        fixtureMatchNumber: 1,
      ),
    ]);
    for (final listener in List.of(listeners)) {
      listener();
    }
    await tester.pump();

    expect(find.text(kUnassignedGamesWarningTitle), findsOneWidget);
  });

  group('the active switch', () {
    testWidgets('marking a comp active turns Save on, and back off again', (
      tester,
    ) async {
      await openPage(tester, viewedComp);
      expect(saveAction(tester).onPressed, isNull);

      form(tester).onActiveStatusChangedLocally(true);
      await tester.pump();
      expect(form(tester).isLocallyMarkedActive, isTrue);
      expect(saveAction(tester).onPressed, isNotNull);

      form(tester).onActiveStatusChangedLocally(false);
      await tester.pump();
      expect(form(tester).isLocallyMarkedActive, isFalse);
      expect(saveAction(tester).onPressed, isNull);
    });

    testWidgets('switching the active comp on again changes nothing', (
      tester,
    ) async {
      await openPage(tester, activeComp);

      form(tester).onActiveStatusChangedLocally(true);
      await tester.pump();

      expect(form(tester).isLocallyMarkedActive, isTrue);
      expect(find.byType(SnackBar), findsNothing);
      expect(saveAction(tester).onPressed, isNull);
    });

    testWidgets('a new comp starts inactive, even with no active comp', (
      tester,
    ) async {
      when(() => globalDauCompsViewModel.activeDAUComp).thenReturn(null);
      when(() => pageDauCompsViewModel.selectedDAUComp).thenReturn(null);

      await openPage(tester, null);

      expect(form(tester).isLocallyMarkedActive, isFalse);
      expect(find.byType(AdminDaucompsEditRoundsTable), findsNothing);
      expect(find.text('Counts of games grouped by DAU round:'), findsNothing);
    });

    testWidgets('the active comp cannot be switched off', (tester) async {
      await openPage(tester, activeComp);
      expect(form(tester).isLocallyMarkedActive, isTrue);

      form(tester).onActiveStatusChangedLocally(false);
      await tester.pump();

      expect(form(tester).isLocallyMarkedActive, isTrue);
      expect(saveAction(tester).onPressed, isNull);
      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.backgroundColor, Colors.orange);
      expect(
        find.text(
          'You cannot turn off the active comp. Instead, edit another comp to '
          'be active.',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('a form edit that changes nothing leaves Save off', (
    tester,
  ) async {
    await openPage(tester, viewedComp);

    await tester.enterText(find.byType(TextFormField).first, viewedComp.name);
    await tester.pump();

    expect(saveAction(tester).onPressed, isNull);
  });

  testWidgets('a refused round start shows why and changes nothing', (
    tester,
  ) async {
    await openPage(tester, viewedComp);
    final missingRound = _round(9, DateTime.utc(2024, 5, 1));

    tester
        .widget<AdminDaucompsEditRoundsTable>(
          find.byType(AdminDaucompsEditRoundsTable),
        )
        .onRoundDateChanged(missingRound, DateTime.utc(2024, 5, 2));
    await tester.pump();

    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.backgroundColor, Colors.red);
    expect(find.text('Round 9 was not found.'), findsOneWidget);
    expect(missingRound.adminOverrideRoundStartDate, isNull);
    verifyNever(() => pageDauCompsViewModel.linkGamesWithRounds(any()));
    expect(saveAction(tester).onPressed, isNull);
  });

  testWidgets(
    'an accepted round start turns Save on without mutating the comp',
    (tester) async {
      await openPage(tester, viewedComp);

      tester
          .widget<AdminDaucompsEditRoundsTable>(
            find.byType(AdminDaucompsEditRoundsTable),
          )
          .onRoundDateChanged(viewedRound, DateTime.utc(2024, 3, 13));
      await tester.pump();

      expect(
        tester
            .widget<DateTimePickerField>(find.byKey(const ValueKey('start-3')))
            .controller
            .text,
        'Wed 13/3',
      );
      expect(viewedRound.adminOverrideRoundStartDate, isNull);
      expect(saveAction(tester).onPressed, isNotNull);
      verifyNever(() => pageDauCompsViewModel.linkGamesWithRounds(any()));
    },
  );

  testWidgets('the information button explains the round start dates', (
    tester,
  ) async {
    await openPage(tester, viewedComp);
    expect(find.text('Counts of games grouped by DAU round:'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pumpAndSettle();

    expect(find.text('Information'), findsOneWidget);
    expect(
      find.textContaining('This is a list of round start dates (0:00 UTC).'),
      findsOneWidget,
    );

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('Information'), findsNothing);
    expect(find.byType(DAUCompsEditPage), findsOneWidget);
  });

  testWidgets('Back with unsaved edits asks first, and Discard leaves', (
    tester,
  ) async {
    await openPage(tester, viewedComp);
    await tester.enterText(find.byType(TextFormField).first, 'Renamed Comp');
    await tester.pump();

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.byType(DAUCompsEditPage), findsOneWidget);
    expect(
      find.text(
        'You have unsaved changes. Do you really want to discard them?',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(DAUCompsEditPage), findsNothing);
  });

  testWidgets('Back on a half-filled new comp asks first', (tester) async {
    when(() => pageDauCompsViewModel.selectedDAUComp).thenReturn(null);
    await openPage(tester, null);
    await tester.enterText(find.byType(TextFormField).first, 'New Comp');
    await tester.pump();

    expect(saveAction(tester).onPressed, isNull);
    expect(canLeave(tester), isFalse);
  });

  group('Save', () {
    Future<void> rename(WidgetTester tester) async {
      await openPage(tester, viewedComp);
      await tester.enterText(find.byType(TextFormField).first, 'Renamed Comp');
      await tester.pump();
    }

    void answerSave(Future<CompSaveOutcome> Function() answer) {
      when(
        () => compAdminActions.save(
          baseline: any(named: 'baseline'),
          draft: any(named: 'draft'),
          existingComp: any(named: 'existingComp'),
          baseRounds: any(named: 'baseRounds'),
          onCompSaved: any(named: 'onCompSaved'),
          forceDownload: any(named: 'forceDownload'),
        ),
      ).thenAnswer((invocation) async {
        // Like the real saver, report a written record to onCompSaved.
        final outcome = await answer();
        final comp = invocation.namedArguments[#existingComp] as DAUComp?;
        final compKey = comp?.dbkey ?? outcome.newComp?.dbkey;
        final onCompSaved =
            invocation.namedArguments[#onCompSaved]
                as Future<void> Function(String)?;
        if (outcome.recordSaved && compKey != null) {
          await onCompSaved?.call(compKey);
        }
        return outcome;
      });
    }

    testWidgets('holds the page while the save runs', (tester) async {
      final saving = Completer<CompSaveOutcome>();
      answerSave(() => saving.future);
      await rename(tester);
      // An unsaved edit holds Back until the admin says to discard it.
      expect(canLeave(tester), isFalse);

      saveAction(tester).onPressed?.call();
      await tester.pump();

      expect(saveAction(tester).onPressed, isNull);
      expect(canLeave(tester), isFalse);
      await tester.tap(find.byIcon(Icons.arrow_back), warnIfMissed: false);
      await tester.pump();
      expect(find.text('Discard'), findsNothing);

      saving.complete(const CompSaveOutcome.failed('No luck'));
      await tester.pump();
      await tester.pump();

      // The failed save leaves unsaved edits intact, so Save and Back prompt stay active.
      expect(saveAction(tester).onPressed, isNotNull);
      expect(canLeave(tester), isFalse);
      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.backgroundColor, Colors.red);
    });

    testWidgets(
      'shows progress while saving, says when the fixtures download, and '
      'closes it before the page closes',
      (tester) async {
        final listeners = <VoidCallback>[];
        when(() => pageDauCompsViewModel.addListener(any())).thenAnswer(
          (invocation) => listeners.add(
            invocation.positionalArguments.single as VoidCallback,
          ),
        );
        final saving = Completer<CompSaveOutcome>();
        answerSave(() => saving.future);
        await rename(tester);

        saveAction(tester).onPressed?.call();
        await tester.pump();
        await tester.pump();

        expect(find.text('Saving comp'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(
          find.text('Checking the fixture links and saving the comp...'),
          findsOneWidget,
        );

        when(() => compAdminActions.isDownloading).thenReturn(true);
        for (final listener in List.of(listeners)) {
          listener();
        }
        await tester.pump();
        expect(
          find.text('Downloading fixtures. This can take a minute or two...'),
          findsOneWidget,
        );

        when(() => compAdminActions.isDownloading).thenReturn(false);
        saving.complete(const CompSaveOutcome.saved('Saved it'));
        await tester.pumpAndSettle();

        expect(find.text('Saving comp'), findsNothing);
        expect(find.byType(DAUCompsEditPage), findsNothing);
        expect(find.text('home'), findsOneWidget);
      },
    );

    testWidgets('a failed save closes the progress and keeps the page', (
      tester,
    ) async {
      answerSave(() async => const CompSaveOutcome.failed('No luck'));
      await rename(tester);

      saveAction(tester).onPressed?.call();
      await tester.pumpAndSettle();

      expect(find.text('Saving comp'), findsNothing);
      expect(find.byType(DAUCompsEditPage), findsOneWidget);
      expect(find.text('No luck'), findsOneWidget);
    });

    testWidgets('a saved comp shows the message in green and closes', (
      tester,
    ) async {
      answerSave(() async => const CompSaveOutcome.saved('Saved it'));
      await rename(tester);

      saveAction(tester).onPressed?.call();
      await tester.pump();
      await tester.pump();

      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.backgroundColor, Colors.green);
      expect(snackBar.duration, const Duration(seconds: 4));
      expect(find.text('Saved it'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byType(DAUCompsEditPage), findsNothing);
    });

    testWidgets('an empty end date is sent as none', (tester) async {
      answerSave(() async => const CompSaveOutcome.failed('stop'));
      await rename(tester);

      saveAction(tester).onPressed?.call();
      await tester.pump();

      final draft =
          verify(
                () => compAdminActions.save(
                  baseline: any(named: 'baseline'),
                  draft: captureAny(named: 'draft'),
                  existingComp: viewedComp,
                  baseRounds: viewedComp.daurounds,
                  onCompSaved: any(named: 'onCompSaved'),
                  forceDownload: any(named: 'forceDownload'),
                ),
              ).captured.single
              as CompDraft;
      expect(
        (
          draft.nrlRegularCompEndDate,
          draft.aflRegularCompEndDate,
          draft.parseCutoffs().nrl,
          draft.parseCutoffs().afl,
        ),
        ('', '', null, null),
      );
      expect(draft.roundStartOverrides, {3: null});
    });

    testWidgets('saving the active comp leaves it the active comp', (
      tester,
    ) async {
      answerSave(() async => const CompSaveOutcome.saved('Saved it'));
      when(() => pageDauCompsViewModel.selectedDAUComp).thenReturn(activeComp);
      await openPage(tester, activeComp);
      await tester.enterText(find.byType(TextFormField).first, 'Renamed');
      await tester.pump();

      saveAction(tester).onPressed?.call();
      await tester.pumpAndSettle();

      expect(find.text('Failed to update the DAU Comp record'), findsNothing);
      expect(find.byType(DAUCompsEditPage), findsNothing);
      verifyNever(() => configViewModel.setConfigCurrentDAUComp(any()));
    });

    testWidgets('saving a comp marked active makes it the active comp', (
      tester,
    ) async {
      answerSave(() async => const CompSaveOutcome.saved('Saved it'));
      await openPage(tester, viewedComp);
      form(tester).onActiveStatusChangedLocally(true);
      await tester.pump();

      saveAction(tester).onPressed?.call();
      await tester.pumpAndSettle();

      verify(() => configViewModel.setConfigCurrentDAUComp('viewed-comp'))
          .called(1);
      expect(find.byType(DAUCompsEditPage), findsNothing);
    });

    testWidgets('a new comp is saved as new, with no rounds yet', (
      tester,
    ) async {
      answerSave(() async => const CompSaveOutcome.failed('stop'));
      when(() => globalDauCompsViewModel.activeDAUComp).thenReturn(null);
      when(() => pageDauCompsViewModel.selectedDAUComp).thenReturn(null);
      await openPage(tester, null);
      expect(saveAction(tester).onPressed, isNull);

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'New Comp');
      await tester.enterText(fields.at(1), 'https://example.com/a');
      await tester.enterText(fields.at(2), 'https://example.com/b');
      await tester.pump();

      saveAction(tester).onPressed?.call();
      await tester.pump();

      final draft =
          verify(
                () => compAdminActions.save(
                  baseline: any(named: 'baseline'),
                  draft: captureAny(named: 'draft'),
                  existingComp: null,
                  baseRounds: <DAURound>[],
                  onCompSaved: any(named: 'onCompSaved'),
                  forceDownload: any(named: 'forceDownload'),
                ),
              ).captured.single
              as CompDraft;
      expect(draft.name, 'New Comp');
      expect(
        {draft.aflFixtureJsonURL, draft.nrlFixtureJsonURL},
        {'https://example.com/a', 'https://example.com/b'},
      );
    });

    testWidgets('a form missing its name is not saved', (tester) async {
      answerSave(() async => const CompSaveOutcome.saved('Saved it'));
      await openPage(tester, viewedComp);
      await tester.enterText(find.byType(TextFormField).first, '');
      await tester.pump();
      expect(saveAction(tester).onPressed, isNotNull);

      saveAction(tester).onPressed?.call();
      await tester.pumpAndSettle();

      expect(find.text('Please enter a DAU Comp name'), findsOneWidget);
      verifyNever(
        () => compAdminActions.save(
          baseline: any(named: 'baseline'),
          draft: any(named: 'draft'),
          existingComp: any(named: 'existingComp'),
          baseRounds: any(named: 'baseRounds'),
          onCompSaved: any(named: 'onCompSaved'),
          forceDownload: any(named: 'forceDownload'),
        ),
      );
      // The edit is still unsaved, so Back still asks first.
      expect(canLeave(tester), isFalse);
      expect(find.byType(DAUCompsEditPage), findsOneWidget);
    });

    testWidgets('a save that throws says so and keeps the page open', (
      tester,
    ) async {
      answerSave(() async => throw Exception('database down'));
      await rename(tester);

      saveAction(tester).onPressed?.call();
      await tester.pumpAndSettle();

      expect(find.text('Failed to update the DAU Comp record'), findsOneWidget);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(find.text('Failed to update the DAU Comp record'), findsNothing);
      expect(find.text('Saving comp'), findsNothing);
      expect(find.byType(DAUCompsEditPage), findsOneWidget);
      expect(canLeave(tester), isFalse);
    });
  });
}

DAUComp _comp(String dbKey, List<DAURound> rounds) {
  return DAUComp(
    dbkey: dbKey,
    name: 'Comp $dbKey',
    aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
    nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
    daurounds: rounds,
  );
}

DAURound _round(int number, DateTime start) {
  return DAURound(
    dAUroundNumber: number,
    firstGameKickOffUTC: start,
    lastGameKickOffUTC: start.add(const Duration(days: 3)),
    games: <Game>[
      Game(
        dbkey: 'nrl-${number.toString().padLeft(2, '0')}-001',
        league: League.nrl,
        homeTeam: Team(dbkey: 'home-$number', name: 'Home', league: League.nrl),
        awayTeam: Team(dbkey: 'away-$number', name: 'Away', league: League.nrl),
        location: 'Test Stadium',
        startTimeUTC: start,
        fixtureRoundNumber: number,
        fixtureMatchNumber: 1,
      ),
    ],
  );
}
