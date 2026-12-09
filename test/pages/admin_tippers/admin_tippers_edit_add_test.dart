import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:dau_shared/constants/identity_reasons.dart' as reasons;
import 'package:dau_shared/dau_shared.dart' show AdminUpdateTipperResult;
import 'package:daufootytipping/pages/admin_tippers/admin_failure_message.dart';
import 'package:daufootytipping/pages/admin_tippers/admin_tipper_merge.dart';
import 'package:daufootytipping/pages/admin_tippers/admin_tippers_edit_add.dart';
import 'package:daufootytipping/services/identity_service.dart';
import 'package:daufootytipping/services/write_acknowledgement.dart';
import 'package:daufootytipping/view_models/app_controls_viewmodel.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:mocktail/mocktail.dart';
import 'package:watch_it/watch_it.dart';

import '../../support/app_controls_test_app.dart';

class MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class MockTippersViewModel extends Mock implements TippersViewModel {}

class MockIdentityService extends Mock implements IdentityService {}

void main() {
  late MockDAUCompsViewModel mockDauCompsViewModel;
  late MockTippersViewModel mockTippersViewModel;
  late MockIdentityService identity;
  late Tipper tipper;
  late AppControlsViewModel appControls;

  Future<void> pumpEditPage(WidgetTester tester) async {
    // Pushed, as it is in the app, so the floating controls offer Back and Save.
    await tester.pumpWidget(
      // A Scaffold underneath, as the tippers list is in the app, so a snackbar
      // shown as the edit page closes has somewhere to appear.
      appWithControls(
        appControls,
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    );
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute<void>(
            builder: (_) => TipperAdminEditPage(mockTippersViewModel, tipper),
          ),
        );
    await tester.pumpAndSettle();
    await tester.pump();
    await tester.pump();
  }

  setUp(() async {
    await di.reset();
    di.allowReassignment = true;
    appControls = registerAppControlsViewModel();

    mockDauCompsViewModel = MockDAUCompsViewModel();
    mockTippersViewModel = MockTippersViewModel();

    tipper = Tipper(
      dbkey: 'tipper-1',
      authuid: 'auth-1',
      email: 'comm@example.com',
      logon: 'login@example.com',
      name: 'Test Tipper',
      tipperRole: TipperRole.admin,
      compsPaidFor: const [],
      acctLoggedOnUTC: DateTime.utc(2025, 3, 5, 23, 32, 50),
    );

    when(() => mockDauCompsViewModel.selectedDAUComp).thenReturn(null);
    when(() => mockDauCompsViewModel.getDAUcomps())
        .thenAnswer((_) async => <DAUComp>[]);

    when(() => mockTippersViewModel.updatePaidComps(any(), any()))
        .thenAnswer((_) async {});
    when(
      () => mockTippersViewModel.saveBatchOfTipperChangesToDb(
        acknowledgementLimit: any(named: 'acknowledgementLimit'),
      ),
    ).thenAnswer((_) async {});

    identity = MockIdentityService();
    when(
      () => identity.adminUpdateTipper(
        tipperId: any(named: 'tipperId'),
        name: any(named: 'name'),
        email: any(named: 'email'),
        role: any(named: 'role'),
      ),
    ).thenAnswer(
      (_) async =>
          const AdminUpdateTipperResult(tipperId: 'tipper-1', changed: []),
    );

    di.registerSingleton<DAUCompsViewModel>(mockDauCompsViewModel);
    di.registerSingleton<IdentityService>(identity);
  });

  tearDown(() async {
    await di.reset();
  });

  testWidgets('says when the person deleted their account, and only then', (
    tester,
  ) async {
    await pumpEditPage(tester);
    expect(
      find.byKey(const ValueKey('account-deleted-note')),
      findsNothing,
      reason: 'an ordinary tipper has no such note',
    );

    final deletedAt = DateTime.utc(2026, 11, 11, 12);
    tipper = Tipper(
      dbkey: 'tipper-2',
      authuid: '',
      email: null,
      name: 'Deleted tipper',
      tipperRole: TipperRole.tipper,
      compsPaidFor: const [],
      acctCreatedUTC: DateTime.utc(2025, 3, 4, 12),
      acctLoggedOnUTC: DateTime.utc(2026, 2, 1),
      accountDeletedUTC: deletedAt,
    );
    await pumpEditPage(tester);

    final note = find.byKey(const ValueKey('account-deleted-note'));
    expect(note, findsOneWidget);
    final date = DateFormat('dd MMM yy').format(deletedAt.toLocal());
    final joined = DateFormat('dd MMM yy')
        .format(DateTime.utc(2025, 3, 4, 12).toLocal());
    expect(
      tester.widget<Text>(note).data,
      allOf(
        contains('deleted their account on $date, having joined on $joined.'),
        contains('kept'),
      ),
    );

    tipper = Tipper(
      dbkey: 'tipper-2',
      authuid: '',
      email: null,
      name: 'Deleted tipper',
      tipperRole: TipperRole.tipper,
      compsPaidFor: const [],
      acctLoggedOnUTC: DateTime.utc(2026, 2, 1),
      accountDeletedUTC: deletedAt,
    );
    await pumpEditPage(tester);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('account-deleted-note')))
          .data,
      allOf(
        contains('deleted their account on $date.'),
        isNot(contains('joined')),
      ),
      reason: 'no join date on the record, so none is claimed',
    );
  });

  testWidgets('scrolls rather than overflowing on a short landscape screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(874, 402);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    when(() => mockDauCompsViewModel.getDAUcomps()).thenAnswer(
      (_) async => [
        for (var year = 2022; year <= 2026; year++)
          DAUComp(
            dbkey: 'comp-$year',
            name: 'Comp $year',
            aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
            nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
            daurounds: [],
          ),
      ],
    );

    await pumpEditPage(tester);

    expect(tester.takeException(), isNull);
    // The last comp is below the screen until the form is scrolled.
    expect(find.text('Comp 2022').hitTestable(), findsNothing);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    expect(find.text('Comp 2022').hitTestable(), findsOneWidget);
  });

  testWidgets('renders logon as read-only and shows last login time', (
    tester,
  ) async {
    await pumpEditPage(tester);

    final Finder logonFieldFinder = find.byKey(
      TipperAdminEditPage.logonFieldKey,
    );
    final Finder lastLoginFieldFinder = find.byKey(
      TipperAdminEditPage.lastLoginFieldKey,
    );
    final TextField logonField = tester.widget<TextField>(
      find.descendant(of: logonFieldFinder, matching: find.byType(TextField)),
    );
    final TextField lastLoginField = tester.widget<TextField>(
      find.descendant(
        of: lastLoginFieldFinder,
        matching: find.byType(TextField),
      ),
    );

    expect(logonFieldFinder, findsOneWidget);
    expect(lastLoginFieldFinder, findsOneWidget);
    expect(logonField.controller?.text, 'login@example.com');
    expect(
      lastLoginField.controller?.text,
      DateFormat('dd MMM yy HH:mm').format(
        (tipper.acctLoggedOnUTC ?? fail('The tipper has no last login time'))
            .toLocal(),
      ),
    );
    expect(logonField.readOnly, isTrue);
    expect(logonField.decoration?.border, InputBorder.none);
    expect(lastLoginField.decoration?.border, InputBorder.none);
    expect(find.text('Linked login email is read-only here'), findsNothing);
    expect(find.byKey(TipperAdminEditPage.emailInfoButtonKey), findsNothing);
  });

  testWidgets(
    'collapses logon row and shows info dialog when login and email match',
    (tester) async {
      tipper = Tipper(
        dbkey: 'tipper-1',
        authuid: 'auth-1',
        email: 'same@example.com',
        logon: 'same@example.com',
        name: 'Test Tipper',
        tipperRole: TipperRole.admin,
        compsPaidFor: const [],
        acctLoggedOnUTC: DateTime.utc(2025, 3, 5, 23, 32, 50),
      );

      await pumpEditPage(tester);

      expect(find.text('Logon:'), findsNothing);
      final TextFormField emailField = tester.widget<TextFormField>(
        find.byKey(TipperAdminEditPage.emailFieldKey),
      );
      expect(emailField.controller?.text, 'same@example.com');
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              widget.key == TipperAdminEditPage.emailInfoButtonKey,
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(TipperAdminEditPage.emailInfoButtonKey));
      await tester.pumpAndSettle();

      expect(
        find.text('Login and communications emails are the same'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextButton, 'OK'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'OK'));
      await tester.pumpAndSettle();
      expect(
        find.text('Login and communications emails are the same'),
        findsNothing,
      );
    },
  );

  Future<void> editEmail(WidgetTester tester, String email) async {
    await tester.enterText(
      find.byKey(TipperAdminEditPage.emailFieldKey),
      email,
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('save sends an email change to the server, and never the logon', (
    tester,
  ) async {
    await pumpEditPage(tester);

    await editEmail(tester, 'updated@example.com');
    await tester.tap(find.byIcon(Icons.save));
    await tester.pumpAndSettle();

    verify(
      () => identity.adminUpdateTipper(
        tipperId: 'tipper-1',
        name: null,
        email: 'updated@example.com',
        role: null,
      ),
    ).called(1);
    verifyNever(() => mockTippersViewModel.updatePaidComps(any(), any()));
  });

  testWidgets('a name change is sent on its own', (tester) async {
    await pumpEditPage(tester);

    await tester.enterText(
      find.byKey(TipperAdminEditPage.nameFieldKey),
      'New Name',
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byIcon(Icons.save));
    await tester.pumpAndSettle();

    verify(
      () => identity.adminUpdateTipper(
        tipperId: 'tipper-1',
        name: 'New Name',
        email: null,
        role: null,
      ),
    ).called(1);
  });

  testWidgets('taking away the admin role sends the role', (tester) async {
    await pumpEditPage(tester);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byIcon(Icons.save));
    await tester.pumpAndSettle();

    verify(
      () => identity.adminUpdateTipper(
        tipperId: 'tipper-1',
        name: null,
        email: null,
        role: TipperRole.tipper,
      ),
    ).called(1);
  });

  testWidgets('an unchanged form sends nothing', (tester) async {
    await pumpEditPage(tester);

    expect(
      tester
          .widget<InkResponse>(
            find.ancestor(
              of: find.byIcon(Icons.save),
              matching: find.byType(InkResponse),
            ),
          )
          .onTap,
      isNull,
    );
    verifyNever(
      () => identity.adminUpdateTipper(
        tipperId: any(named: 'tipperId'),
        name: any(named: 'name'),
        email: any(named: 'email'),
        role: any(named: 'role'),
      ),
    );
  });

  testWidgets(
    'a refusal from the server is explained and keeps the user here',
    (tester) async {
      when(
        () => identity.adminUpdateTipper(
          tipperId: any(named: 'tipperId'),
          name: any(named: 'name'),
          email: any(named: 'email'),
          role: any(named: 'role'),
        ),
      ).thenThrow(
        const IdentityFailure(
          kind: IdentityFailureKind.refused,
          code: 'failed-precondition',
          message: 'server words',
          reason: reasons.identityReasonLastAdmin,
        ),
      );
      await pumpEditPage(tester);

      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byIcon(Icons.save));
      await tester.pumpAndSettle();

      expect(find.textContaining('at least one administrator'), findsOneWidget);
      expect(find.textContaining('server words'), findsNothing);
      expect(find.byKey(TipperAdminEditPage.emailFieldKey), findsOneWidget);
    },
  );

  testWidgets('a save that fails says so and keeps the page open', (
    tester,
  ) async {
    when(
      () => identity.adminUpdateTipper(
        tipperId: any(named: 'tipperId'),
        name: any(named: 'name'),
        email: any(named: 'email'),
        role: any(named: 'role'),
      ),
    ).thenThrow(Exception('offline'));
    await pumpEditPage(tester);

    await editEmail(tester, 'updated@example.com');
    await tester.tap(find.byIcon(Icons.save));
    await tester.pumpAndSettle();

    expect(find.text('Failed to update Tipper record'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'OK'));
    await tester.pumpAndSettle();
    expect(find.text('Failed to update Tipper record'), findsNothing);
    expect(find.byType(TipperAdminEditPage), findsOneWidget);
  });

  testWidgets('a refused save shows the server\'s reason', (tester) async {
    const failure = IdentityFailure(
      kind: IdentityFailureKind.refused,
      code: 'invalid-argument',
      message: 'no',
      reason: reasons.identityReasonInvalidEmail,
    );
    when(
      () => identity.adminUpdateTipper(
        tipperId: any(named: 'tipperId'),
        name: any(named: 'name'),
        email: any(named: 'email'),
        role: any(named: 'role'),
      ),
    ).thenThrow(failure);
    await pumpEditPage(tester);

    await editEmail(tester, 'updated@example.com');
    await tester.tap(find.byIcon(Icons.save));
    await tester.pumpAndSettle();

    expect(find.text(adminFailureMessage(failure)), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'OK'));
    await tester.pumpAndSettle();
    expect(find.text(adminFailureMessage(failure)), findsNothing);
    expect(find.byType(TipperAdminEditPage), findsOneWidget);
  });

  testWidgets('a save the server has not confirmed is queued and closes', (
    tester,
  ) async {
    when(
      () => identity.adminUpdateTipper(
        tipperId: any(named: 'tipperId'),
        name: any(named: 'name'),
        email: any(named: 'email'),
        role: any(named: 'role'),
      ),
    ).thenThrow(const WriteNotConfirmedException('slow'));
    await pumpEditPage(tester);

    await editEmail(tester, 'updated@example.com');
    await tester.tap(find.byIcon(Icons.save));
    await tester.pumpAndSettle();

    expect(find.byType(TipperAdminEditPage), findsNothing);
    expect(find.textContaining('Your change is queued'), findsOneWidget);
  });

  testWidgets('Cancel on the discard prompt keeps the edit', (tester) async {
    await pumpEditPage(tester);
    await editEmail(tester, 'updated@example.com');

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(TipperAdminEditPage), findsOneWidget);
    expect(find.text('updated@example.com'), findsOneWidget);
  });

  testWidgets('submitting the name moves on to the email', (tester) async {
    await pumpEditPage(tester);

    await tester.showKeyboard(find.byKey(TipperAdminEditPage.nameFieldKey));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    final EditableText email = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(TipperAdminEditPage.emailFieldKey),
        matching: find.byType(EditableText),
      ),
    );
    expect(email.focusNode.hasFocus, isTrue);
  });

  group('paid ticks', () {
    final DAUComp comp = DAUComp(
      dbkey: 'comp-2026',
      name: 'DAU 2026',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );

    GestureTapCallback? saveTap(WidgetTester tester) => tester
        .widget<InkResponse>(
          find.ancestor(
            of: find.byIcon(Icons.save),
            matching: find.byType(InkResponse),
          ),
        )
        .onTap;

    Future<void> tickComp(WidgetTester tester) async {
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      // The floating controls take the page's new Save a frame later.
      await tester.pump();
      await tester.pump();
    }

    setUp(() {
      when(() => mockDauCompsViewModel.getDAUcomps())
          .thenAnswer((_) async => <DAUComp>[comp]);
    });

    testWidgets('a tick is a draft that only Save writes', (tester) async {
      await pumpEditPage(tester);
      expect(saveTap(tester), isNull);

      await tickComp(tester);

      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
      expect(saveTap(tester), isNotNull);
      verifyNever(() => mockTippersViewModel.updatePaidComps(any(), any()));

      await tester.tap(find.byIcon(Icons.save));
      await tester.pumpAndSettle();

      verify(
        () => mockTippersViewModel.updatePaidComps('tipper-1', <String>[
          'comp-2026',
        ]),
      ).called(1);
    });

    testWidgets(
      'a paid change the server has not answered tells the user it is queued and lets them leave',
      (tester) async {
        when(
          () => mockTippersViewModel.saveBatchOfTipperChangesToDb(
            acknowledgementLimit: any(named: 'acknowledgementLimit'),
          ),
        ).thenThrow(const WriteNotConfirmedException('tipper update'));
        await pumpEditPage(tester);

        await tickComp(tester);
        await tester.tap(find.byIcon(Icons.save));
        await tester.pumpAndSettle();

        expect(find.textContaining('is queued on this device'), findsOneWidget);
        expect(
          find.byKey(TipperAdminEditPage.emailFieldKey),
          findsNothing,
          reason: 'the screen closes instead of staying on a busy indicator',
        );
        verify(
          () => mockTippersViewModel.saveBatchOfTipperChangesToDb(
            acknowledgementLimit: defaultWriteAcknowledgementLimit,
          ),
        ).called(1);
      },
    );

    testWidgets(
      'a paid change the server rejects keeps the user on the screen',
      (tester) async {
        when(
          () => mockTippersViewModel.saveBatchOfTipperChangesToDb(
            acknowledgementLimit: any(named: 'acknowledgementLimit'),
          ),
        ).thenAnswer((_) async => throw Exception('permission denied'));
        await pumpEditPage(tester);

        await tickComp(tester);
        await tester.tap(find.byIcon(Icons.save));
        await tester.pumpAndSettle();

        expect(find.text('Failed to update Tipper record'), findsOneWidget);
        expect(find.byKey(TipperAdminEditPage.emailFieldKey), findsOneWidget);
      },
    );

    testWidgets(
      'an identity change and a paid change are both made, in that order',
      (tester) async {
        await pumpEditPage(tester);

        await editEmail(tester, 'updated@example.com');
        await tickComp(tester);
        await tester.tap(find.byIcon(Icons.save));
        await tester.pumpAndSettle();

        verifyInOrder([
          () => identity.adminUpdateTipper(
            tipperId: 'tipper-1',
            name: null,
            email: 'updated@example.com',
            role: null,
          ),
          () => mockTippersViewModel.updatePaidComps('tipper-1', <String>[
            'comp-2026',
          ]),
        ]);
      },
    );

    testWidgets('a refused identity change leaves the paid change unmade', (
      tester,
    ) async {
      when(
        () => identity.adminUpdateTipper(
          tipperId: any(named: 'tipperId'),
          name: any(named: 'name'),
          email: any(named: 'email'),
          role: any(named: 'role'),
        ),
      ).thenThrow(
        const IdentityFailure(
          kind: IdentityFailureKind.refused,
          code: 'invalid-argument',
          message: 'no',
          reason: reasons.identityReasonInvalidEmail,
        ),
      );
      await pumpEditPage(tester);

      await editEmail(tester, 'updated@example.com');
      await tickComp(tester);
      await tester.tap(find.byIcon(Icons.save));
      await tester.pumpAndSettle();

      verifyNever(() => mockTippersViewModel.updatePaidComps(any(), any()));
    });

    testWidgets('a paid change alone makes no identity call to the server', (
      tester,
    ) async {
      await pumpEditPage(tester);

      await tickComp(tester);
      await tester.tap(find.byIcon(Icons.save));
      await tester.pumpAndSettle();

      verifyNever(
        () => identity.adminUpdateTipper(
          tipperId: any(named: 'tipperId'),
          name: any(named: 'name'),
          email: any(named: 'email'),
          role: any(named: 'role'),
        ),
      );
      verify(
        () => mockTippersViewModel.updatePaidComps('tipper-1', <String>[
          'comp-2026',
        ]),
      ).called(1);
    });

    testWidgets('unticking again leaves nothing to save', (tester) async {
      await pumpEditPage(tester);

      await tickComp(tester);
      await tickComp(tester);

      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      expect(saveTap(tester), isNull);
    });

    testWidgets('discarding a tick leaves the tipper unpaid', (tester) async {
      await pumpEditPage(tester);
      await tickComp(tester);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();

      expect(find.byType(TipperAdminEditPage), findsNothing);
      expect(tipper.compsPaidFor, isEmpty);
      verifyNever(
        () => mockTippersViewModel.saveBatchOfTipperChangesToDb(
          acknowledgementLimit: any(named: 'acknowledgementLimit'),
        ),
      );
    });
  });

  testWidgets('Merge sits in the floating controls ahead of Save', (
    tester,
  ) async {
    await pumpEditPage(tester);

    expect(find.text('Merge'), findsOneWidget);
    expect(find.byType(ElevatedButton), findsNothing);
    expect(
      tester.getCenter(find.text('Merge')).dx,
      lessThan(tester.getCenter(find.byIcon(Icons.save)).dx),
    );
  });

  testWidgets('Merge opens the merge page for this tipper', (tester) async {
    when(() => mockTippersViewModel.tippers).thenReturn([tipper]);
    await pumpEditPage(tester);

    await tester.tap(find.text('Merge'));
    await tester.pumpAndSettle();

    final merge = tester.widget<AdminTipperMergeEditPage>(
      find.byType(AdminTipperMergeEditPage),
    );
    expect(merge.sourceTipper, same(tipper));
  });

  group('god mode action', () {
    late TippersViewModel realTippersViewModel;
    late Tipper authenticatedAdmin;

    setUp(() {
      realTippersViewModel = TippersViewModel(skipInit: true);
      authenticatedAdmin = Tipper(
        dbkey: 'admin-auth',
        authuid: 'auth-admin',
        email: 'admin@example.com',
        name: 'Admin',
        tipperRole: TipperRole.admin,
        compsPaidFor: const [],
      );
      realTippersViewModel.setLinkedTippersForTest(authenticatedAdmin);
      di.registerSingleton<TippersViewModel>(realTippersViewModel);
      when(() => mockDauCompsViewModel.selectedDAUComp).thenReturn(
        DAUComp(
          dbkey: 'comp-1',
          name: 'Comp',
          aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
          nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
          daurounds: const [],
        ),
      );
    });

    testWidgets(
      'waits for the tip view model refresh, then goes back to the tipper list',
      (tester) async {
        final refreshCompleter = Completer<void>();
        var notificationCount = 0;
        realTippersViewModel.addListener(() {
          notificationCount++;
        });
        when(() => mockDauCompsViewModel.selectedTipperChanged())
            .thenAnswer((_) => refreshCompleter.future);

        await pumpEditPage(tester);
        await tester.tap(find.text('God\nMode'));
        await tester.pump();

        expect(realTippersViewModel.selectedTipper, same(tipper));
        expect(notificationCount, 0);
        expect(find.byType(TipperAdminEditPage), findsOneWidget);

        refreshCompleter.complete();
        await tester.pumpAndSettle();

        expect(notificationCount, 1);
        expect(realTippersViewModel.inGodMode, isTrue);
        expect(find.byType(TipperAdminEditPage), findsNothing);
        verify(() => mockDauCompsViewModel.selectedTipperChanged()).called(1);
      },
    );

    testWidgets('exits god mode for the tipper it is on for', (tester) async {
      when(() => mockDauCompsViewModel.selectedTipperChanged())
          .thenAnswer((_) async {});
      await realTippersViewModel.changeSelectedTipperAfterRefresh(
        tipper,
        refreshSelectedTipperViewModels: () async {},
      );

      await pumpEditPage(tester);
      await tester.tap(find.text('Exit\nGod\nMode'));
      await tester.pumpAndSettle();

      expect(realTippersViewModel.selectedTipper, same(authenticatedAdmin));
      expect(realTippersViewModel.inGodMode, isFalse);
      expect(find.byType(TipperAdminEditPage), findsNothing);
    });

    testWidgets('stays on the page if the refresh fails', (tester) async {
      when(() => mockDauCompsViewModel.selectedTipperChanged())
          .thenAnswer((_) async => throw StateError('refresh failed'));

      await pumpEditPage(tester);
      await tester.tap(find.text('God\nMode'));
      await tester.pumpAndSettle();

      expect(realTippersViewModel.inGodMode, isFalse);
      expect(find.byType(TipperAdminEditPage), findsOneWidget);
      expect(
        find.text('Could not refresh tips for god mode. Please try again.'),
        findsOneWidget,
      );
    });
    testWidgets('an admin cannot god mode themselves', (tester) async {
      tipper = authenticatedAdmin;

      await pumpEditPage(tester);
      await tester.tap(find.text('God\nMode'));
      await tester.pump();

      expect(
        find.textContaining('admins cannot god mode themselves'),
        findsOneWidget,
      );
      expect(realTippersViewModel.inGodMode, isFalse);
      expect(find.byType(TipperAdminEditPage), findsOneWidget);
    });

    testWidgets('moving god mode from another tipper says so', (tester) async {
      when(() => mockDauCompsViewModel.selectedTipperChanged())
          .thenAnswer((_) async {});
      final other = Tipper(
        dbkey: 'tipper-2',
        authuid: 'auth-2',
        email: 'other@example.com',
        name: 'Other Tipper',
        tipperRole: TipperRole.tipper,
        compsPaidFor: const [],
      );
      await realTippersViewModel.changeSelectedTipperAfterRefresh(
        other,
        refreshSelectedTipperViewModels: () async {},
      );

      await pumpEditPage(tester);
      await tester.tap(find.text('God\nMode'));
      await tester.pumpAndSettle();

      expect(realTippersViewModel.selectedTipper, same(tipper));
      expect(find.byType(TipperAdminEditPage), findsNothing);
      expect(
        find.text('God mode changed from Other Tipper to Test Tipper'),
        findsOneWidget,
      );
    });
  });
}
