import 'dart:async';

import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/pages/admin_teams/admin_teams_edit.dart';
import 'package:daufootytipping/view_models/app_controls_viewmodel.dart';
import 'package:daufootytipping/view_models/team_logos_viewmodel.dart';
import 'package:daufootytipping/view_models/teams_viewmodel.dart';
import 'package:daufootytipping/widgets/team_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../../support/app_controls_test_app.dart';
import '../../support/load_tips_fonts.dart';

class _MockTeamsViewModel extends Mock implements TeamsViewModel {}

void main() {
  setUpAll(() async {
    await loadTipsFonts();
    registerFallbackValue(
      Team(dbkey: 'nrl-fallback', name: 'Fallback', league: League.nrl),
    );
  });

  late _MockTeamsViewModel teamsViewModel;
  late AppControlsViewModel appControls;
  late Team team;
  // What the edit page returns when it pops, set once the page is opened.
  Future<bool?>? pageResult;

  setUp(() async {
    pageResult = null;
    await di.reset();
    appControls = registerAppControlsViewModel();
    teamsViewModel = _MockTeamsViewModel();
    when(() => teamsViewModel.editTeam(any())).thenAnswer((_) async {});
    di.registerSingleton<TeamLogosViewModel>(
      TeamLogosViewModel(source: () => Stream.value(const {})),
    );
    team = Team(
      dbkey: 'nrl-Perth Bears',
      name: 'Perth Bears',
      league: League.nrl,
    );
  });

  tearDown(() async {
    await di.reset();
    appControls.dispose();
  });

  Future<void> openEditPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      appWithControls(
        appControls,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              pageResult = Navigator.of(context).push<bool>(
                MaterialPageRoute<bool>(
                  builder: (_) => TeamEditPage(team, teamsViewModel),
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('renders team name field, logo preview, and disabled Save', (
    tester,
  ) async {
    await openEditPage(tester);

    expect(find.text('Edit Team'), findsOneWidget);
    expect(find.text('Name:'), findsOneWidget);
    expect(find.text('Perth Bears'), findsOneWidget);
    expect(find.text('Logo:'), findsOneWidget);
    final logo = tester.widget<TeamLogo>(find.byType(TeamLogo));
    expect(logo.teamDbKey, 'nrl-Perth Bears');
    expect(logo.teamName, 'Perth Bears');
    expect(logo.size, 48);
    expect(find.text('Upload logo'), findsOneWidget);
    expect(find.byIcon(Icons.save_outlined), findsOneWidget);
  });

  testWidgets('enables Save only when name differs and validates non-empty', (
    tester,
  ) async {
    await openEditPage(tester);

    await tester.enterText(find.byType(TextFormField), 'Western Bears');
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.save), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), 'Perth Bears');
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.save_outlined), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.save));
    await tester.pumpAndSettle();

    expect(find.text('Please enter a team name'), findsOneWidget);
    verifyNever(() => teamsViewModel.editTeam(any()));
  });

  testWidgets('saves edited team, disables controls in flight, and pops true', (
    tester,
  ) async {
    final saveCompleter = Completer<void>();
    when(() => teamsViewModel.editTeam(any()))
        .thenAnswer((_) => saveCompleter.future);
    await openEditPage(tester);

    await tester.enterText(find.byType(TextFormField), 'Western Bears');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.save));
    await tester.pump();
    await tester.pump();

    expect(find.byIcon(Icons.hourglass_bottom), findsOneWidget);
    expect(
      tester.widget<TextFormField>(find.byType(TextFormField)).enabled,
      isFalse,
    );
    final uploadButton = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Upload logo'),
        matching: find.byWidgetPredicate((w) => w is OutlinedButton),
      ),
    );
    expect(uploadButton.onPressed, isNull);

    saveCompleter.complete();
    await tester.pumpAndSettle();

    final captured =
        verify(() => teamsViewModel.editTeam(captureAny())).captured.single
            as Team;
    expect(captured.name, 'Western Bears');
    expect(captured.dbkey, 'nrl-Perth Bears');
    expect(captured.league, League.nrl);
    expect(await pageResult, isTrue);
  });

  testWidgets('shows error dialog when saving fails and re-enables editing', (
    tester,
  ) async {
    when(() => teamsViewModel.editTeam(any()))
        .thenThrow(Exception('network error'));
    await openEditPage(tester);

    await tester.enterText(find.byType(TextFormField), 'Western Bears');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.save));
    await tester.pumpAndSettle();

    expect(find.text('Failed to update the team record'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('Edit Team'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(find.byType(TextFormField)).enabled,
      isTrue,
    );
    expect(find.byIcon(Icons.save), findsOneWidget);
  });
}
