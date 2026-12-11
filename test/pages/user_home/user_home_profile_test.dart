import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_auth/user_auth.dart';
import 'package:daufootytipping/pages/user_home/user_home_profile.dart';
import 'package:daufootytipping/pages/user_home/user_home_profile_adminfunctions.dart';
import 'package:daufootytipping/services/connection_loss_monitor.dart';
import 'package:daufootytipping/services/package_info_service.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_panel_card.dart';
import 'package:daufootytipping/widgets/connection_loss_profile_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:watch_it/watch_it.dart';

class _MockTippersViewModel extends Mock implements TippersViewModel {}

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockPackageInfoService extends Mock implements PackageInfoService {}

void main() {
  late Tipper tipper;
  late _MockDAUCompsViewModel compsViewModel;
  late _MockTippersViewModel tippersViewModel;

  /// Whatever listens to each view model.
  final listeners = <Listenable, List<VoidCallback>>{};
  void notifyListeners(Listenable listenable) {
    for (final listener in [...?listeners[listenable]]) {
      listener();
    }
  }

  final activeComp = DAUComp(
    dbkey: 'comp-1',
    name: 'DAU Footy Tipping 2026',
    aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
    nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
    daurounds: const [],
  );
  late StreamController<bool?> connection;
  late ConnectionLossMonitor monitor;

  /// [signedIn] is the tipper the link established (the one that carries the
  /// login, role and anonymous flag). [publicListCopy] is that tipper's entry
  /// in the public list, which after the purge carries none of those.
  Future<void> pumpProfile(
    WidgetTester tester, {
    required double width,
    Tipper? signedIn,
    Tipper? publicListCopy,
    bool activeCompExists = true,
    NavigatorObserver? observer,
  }) async {
    await di.reset();
    tipper =
        signedIn ??
        Tipper(
          dbkey: 'tipper-1',
          authuid: 'auth-1',
          email: 'comm@example.com',
          logon: 'toaster@example.com',
          name: 'toaster',
          tipperRole: TipperRole.tipper,
          compsPaidFor: const [],
        );
    listeners.clear();
    void listen(Listenable listenable) {
      final own = listeners[listenable] = [];
      when(() => listenable.addListener(any())).thenAnswer(
        (invocation) =>
            own.add(invocation.positionalArguments.first as VoidCallback),
      );
      when(() => listenable.removeListener(any())).thenAnswer(
        (invocation) => own.remove(invocation.positionalArguments.first),
      );
    }

    final tippers = tippersViewModel = _MockTippersViewModel();
    listen(tippers);
    when(() => tippers.authenticatedTipper).thenReturn(tipper);
    when(() => tippers.tippers).thenReturn([publicListCopy ?? tipper]);
    when(() => tippers.selectedTipper).thenReturn(tipper);
    final comps = compsViewModel = _MockDAUCompsViewModel();
    listen(comps);
    when(() => comps.activeDAUComp)
        .thenReturn(activeCompExists ? activeComp : null);
    when(() => comps.selectedDAUComp).thenReturn(activeComp);
    final packageInfo = _MockPackageInfoService();
    when(() => packageInfo.packageInfo).thenAnswer(
      (_) async => PackageInfo(
        appName: 'DAU Tips',
        packageName: 'coach.interview.daufootytipping',
        version: '1.4.1',
        buildNumber: '713',
      ),
    );
    connection = StreamController<bool?>.broadcast();
    monitor = ConnectionLossMonitor(
      connectionStates: connection.stream,
      threshold: const Duration(milliseconds: 20),
    );
    addTearDown(() async {
      monitor.dispose();
      await connection.close();
    });
    // Connected, as the app is once it has started, so no wait is pending.
    connection.add(true);
    di.registerSingleton<ConnectionLossMonitor>(monitor);
    di.registerSingleton<TippersViewModel>(tippers);
    di.registerSingleton<DAUCompsViewModel>(comps);
    di.registerSingleton<PackageInfoService>(packageInfo);

    tester.view.physicalSize = Size(width, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [?observer],
        home: const Scaffold(body: Profile()),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  tearDown(() async => di.reset());

  testWidgets('is as wide as the Stats page, and no wider', (tester) async {
    await pumpProfile(tester, width: 1000);

    for (final card in find.byType(AppPanelCard).evaluate()) {
      expect(
        tester.getSize(find.byWidget(card.widget)).width,
        kFormContentWidth,
      );
    }
  });

  group('after the purge, the public list copy has no identity fields', () {
    Tipper purgedListCopy() => Tipper(
      dbkey: 'tipper-1',
      authuid: '',
      email: null,
      name: 'toaster',
      tipperRole: TipperRole.tipper,
      compsPaidFor: const [],
    );

    testWidgets('the login comes from the signed-in tipper', (tester) async {
      await pumpProfile(tester, width: 1000, publicListCopy: purgedListCopy());

      expect(find.text('toaster@example.com'), findsOneWidget);
    });

    testWidgets('an administrator still gets the admin functions', (
      tester,
    ) async {
      final admin = Tipper(
        dbkey: 'tipper-1',
        authuid: 'auth-1',
        email: 'comm@example.com',
        logon: 'toaster@example.com',
        name: 'toaster',
        tipperRole: TipperRole.admin,
        compsPaidFor: const [],
      );
      await pumpProfile(
        tester,
        width: 1000,
        signedIn: admin,
        publicListCopy: purgedListCopy(),
      );

      expect(find.byType(AdminFunctionsWidget), findsOneWidget);
    });

    testWidgets('a guest cannot edit an alias', (tester) async {
      final guest = Tipper(
        dbkey: 'tipper-1',
        authuid: 'auth-1',
        email: null,
        name: 'toaster',
        tipperRole: TipperRole.tipper,
        compsPaidFor: const [],
        isAnonymous: true,
      );
      await pumpProfile(
        tester,
        width: 1000,
        signedIn: guest,
        publicListCopy: purgedListCopy(),
      );

      final edit = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Edit'),
      );
      expect(edit.onPressed, isNull);
    });
  });

  testWidgets('a long prompt flows in the width available, not a fixed box', (
    tester,
  ) async {
    await pumpProfile(tester, width: 1000);

    final prompt = tester.getSize(
      find.textContaining('Tipper in a previous year?'),
    );
    // Flows across the card instead of wrapping in a box of its own.
    expect(prompt.width, greaterThan(350));
  });

  group('connection lost card', () {
    // The monitor lives in the test's fake-time zone, so advance that clock.
    Future<void> loseConnection(WidgetTester tester) async {
      connection.add(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
    }

    testWidgets('is not there while the connection is fine', (tester) async {
      await pumpProfile(tester, width: 1000);
      connection.add(true);
      await tester.pump();

      expect(find.text(ConnectionLossProfileCard.heading), findsNothing);
    });

    testWidgets('appears below the other cards once the connection is lost', (
      tester,
    ) async {
      await pumpProfile(tester, width: 1000);
      await loseConnection(tester);

      expect(find.text(ConnectionLossProfileCard.heading), findsOneWidget);
      final lowestPanelBottom = find
          .byType(AppPanelCard)
          .evaluate()
          .map((card) => tester.getBottomLeft(find.byWidget(card.widget)).dy)
          .reduce((a, b) => a > b ? a : b);
      expect(
        tester.getTopLeft(find.byType(ConnectionLossProfileCard)).dy,
        greaterThanOrEqualTo(lowestPanelBottom),
      );
    });

    testWidgets('is as wide as the other cards on the page', (tester) async {
      await pumpProfile(tester, width: 1000);
      await loseConnection(tester);

      final card = tester.getSize(
        find.descendant(
          of: find.byType(ConnectionLossProfileCard),
          matching: find.byType(Card),
        ),
      );
      expect(card.width, kFormContentWidth);
      for (final panel in find.byType(AppPanelCard).evaluate()) {
        expect(tester.getSize(find.byWidget(panel.widget)).width, card.width);
      }
    });

    testWidgets('fills a narrower screen too', (tester) async {
      // Narrower than the page's 500 cap, where the card shrinks with the
      // others. (Test fonts are wider than the real ones, and at a phone's
      // 390 the existing competition dropdown overflows in a test.)
      await pumpProfile(tester, width: 470);
      await loseConnection(tester);

      expect(
        tester.getSize(find.byType(ConnectionLossProfileCard)).width,
        tester.getSize(find.byType(AppPanelCard).first).width,
      );
    });

    testWidgets('has nothing to dismiss it with', (tester) async {
      await pumpProfile(tester, width: 1000);
      await loseConnection(tester);

      expect(
        find.descendant(
          of: find.byType(ConnectionLossProfileCard),
          matching: find.byType(IconButton),
        ),
        findsNothing,
      );
    });
  });

  Tipper tipperWith({
    String name = 'toaster',
    List<DAUComp> paidFor = const [],
  }) => Tipper(
    dbkey: 'tipper-1',
    authuid: 'auth-1',
    email: 'comm@example.com',
    logon: 'toaster@example.com',
    name: name,
    tipperRole: TipperRole.tipper,
    compsPaidFor: paidFor,
  );

  testWidgets('a tipper with no name is asked for one', (tester) async {
    await pumpProfile(tester, width: 1000, signedIn: tipperWith(name: ''));
    await tester.pump();

    expect(find.text('Create Tipper Alias'), findsOneWidget);
  });

  // Every rebuild while the name was empty asked again, stacking dialogs.
  testWidgets('a tipper with no name is asked once, however often the page '
      'redraws', (tester) async {
    await pumpProfile(tester, width: 1000, signedIn: tipperWith(name: ''));
    await tester.pump();
    for (var change = 0; change < 3; change++) {
      notifyListeners(tippersViewModel);
      await tester.pump();
      await tester.pump();
    }

    expect(find.text('Create Tipper Alias'), findsOneWidget);
  });

  testWidgets('another tipper record with no name is asked too', (
    tester,
  ) async {
    await pumpProfile(tester, width: 1000, signedIn: tipperWith(name: ''));
    await tester.pump();
    // As a save does, close the first tipper's dialog.
    Navigator.of(tester.element(find.text('Create Tipper Alias'))).pop();
    await tester.pumpAndSettle();

    final other = Tipper(
      dbkey: 'tipper-2',
      authuid: 'auth-1',
      email: 'comm@example.com',
      logon: 'toaster@example.com',
      name: '',
      tipperRole: TipperRole.tipper,
      compsPaidFor: const [],
    );
    when(() => tippersViewModel.authenticatedTipper).thenReturn(other);
    when(() => tippersViewModel.tippers).thenReturn([other]);
    notifyListeners(tippersViewModel);
    await tester.pump();
    await tester.pump();

    expect(find.text('Create Tipper Alias'), findsOneWidget);
  });

  testWidgets('Edit opens the alias dialog', (tester) async {
    await pumpProfile(tester, width: 1000);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Edit'));
    await tester.pump();

    expect(find.text('Edit Tipper Alias'), findsOneWidget);
  });

  testWidgets('Sign Out replaces the page with signing out', (tester) async {
    final observer = _ReplacementObserver();
    await pumpProfile(tester, width: 1000, observer: observer);
    final context = tester.element(find.byType(Profile));

    await tester.tap(find.widgetWithText(ElevatedButton, 'Sign Out'));
    expect(
      observer.replacement,
      isA<PageRouteBuilder<Object?>>().having(
        (route) => route.pageBuilder(
          context,
          kAlwaysCompleteAnimation,
          kAlwaysCompleteAnimation,
        ),
        'page',
        isA<UserAuthPage>()
            .having((page) => page.isUserLoggingOut, 'signing out', isTrue)
            .having((page) => page.createLinkedTipper, 'links', isFalse),
      ),
    );
    // Leave before the sign-in page builds, as it would sign out for real.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('says so when there is no active competition', (tester) async {
    await pumpProfile(tester, width: 1000, activeCompExists: false);

    expect(
      find.textContaining('There are no active competitions'),
      findsOneWidget,
    );
    expect(find.byType(DropdownButton<DAUComp>), findsNothing);
  });

  testWidgets('lists the comps paid for, newest first, and opens the one '
      'chosen', (tester) async {
    DAUComp comp(String year) => DAUComp(
      dbkey: 'comp-$year',
      name: 'DAU Footy Tipping $year',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );
    final older = comp('2024');
    final old = comp('2025');
    await pumpProfile(
      tester,
      width: 1000,
      signedIn: tipperWith(paidFor: [older, old]),
    );
    when(() => compsViewModel.changeDisplayedDAUComp(old, false))
        .thenAnswer((_) async {});

    await tester.tap(find.byType(DropdownButton<DAUComp>));
    await tester.pumpAndSettle();
    final items = tester
        .widget<DropdownButton<DAUComp>>(find.byType(DropdownButton<DAUComp>))
        .items;
    expect(items?.map((item) => item.value?.name), [
      'DAU Footy Tipping 2026',
      'DAU Footy Tipping 2025',
      'DAU Footy Tipping 2024',
    ]);
    await tester.tap(find.text('DAU Footy Tipping 2025').last);
    await tester.pumpAndSettle();

    verify(() => compsViewModel.changeDisplayedDAUComp(old, false)).called(1);
  });

  testWidgets('Delete Account asks for confirmation', (tester) async {
    await pumpProfile(tester, width: 1000);

    await tester.tap(find.textContaining('Delete'));
    await tester.pump();

    expect(find.text('Confirm Account Deletion'), findsOneWidget);
  });

  testWidgets('shows a comp once it is chosen', (tester) async {
    final old = DAUComp(
      dbkey: 'comp-2025',
      name: 'DAU Footy Tipping 2025',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: const [],
    );
    await pumpProfile(
      tester,
      width: 1000,
      signedIn: tipperWith(paidFor: [old]),
    );

    when(() => compsViewModel.selectedDAUComp).thenReturn(old);
    notifyListeners(compsViewModel);
    await tester.pump();

    expect(
      tester
          .widget<DropdownButton<DAUComp>>(find.byType(DropdownButton<DAUComp>))
          .value,
      old,
    );
  });

  testWidgets('shows a new alias once it is saved', (tester) async {
    await pumpProfile(tester, width: 1000);

    final renamed = tipperWith(name: 'toasted');
    when(() => tippersViewModel.authenticatedTipper).thenReturn(renamed);
    when(() => tippersViewModel.tippers).thenReturn([renamed]);
    notifyListeners(tippersViewModel);
    await tester.pump();

    expect(find.text('toasted'), findsOneWidget);
  });
}

/// Keeps the route that replaced another.
class _ReplacementObserver extends NavigatorObserver {
  Route<Object?>? replacement;

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) {
    replacement = newRoute;
  }
}
