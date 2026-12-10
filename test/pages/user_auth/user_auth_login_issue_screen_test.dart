import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/pages/user_auth/user_auth.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_login_issue_screen.dart';
import 'package:daufootytipping/widgets/app_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Notes each route that replaces another.
class _ReplaceObserver extends NavigatorObserver {
  final List<Route<Object?>> replacements = <Route<Object?>>[];

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) {
    if (newRoute != null) {
      replacements.add(newRoute);
    }
  }
}

void main() {
  Future<void> pump(
    WidgetTester tester, {
    String message = 'We can\'t sign you in right now.',
    VoidCallback? onRetry,
    bool displaySignOutButton = true,
    Future<bool> Function(Uri url)? openUrl,
    Color msgColor = Colors.red,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        // The test font is wider than a real one: shrink it so the existing fixed-width
        // buttons are not what these tests are about.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(0.7)),
          child: child ?? fail('MaterialApp built no child'),
        ),
        home: LoginIssueScreen(
          message: message,
          onRetry: onRetry,
          displaySignOutButton: displaySignOutButton,
          openUrl: openUrl ?? (Uri url) async => true,
          msgColor: msgColor,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('shows the message with Retry, Sign Out and Get help', (
    tester,
  ) async {
    await pump(tester, onRetry: () {});
    expect(find.text('We can\'t sign you in right now.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Sign Out'), findsOneWidget);
    expect(find.text(LoginIssueScreen.getHelpLabel), findsOneWidget);
  });

  testWidgets('Get help opens the support site', (tester) async {
    final opened = <Uri>[];
    await pump(
      tester,
      openUrl: (Uri url) async {
        opened.add(url);
        return true;
      },
    );
    await tester.tap(find.text(LoginIssueScreen.getHelpLabel));
    await tester.pump();
    expect(opened, [Uri.parse(p.supportUrl)]);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets(
    'a support site that cannot be opened is explained, with its address',
    (tester) async {
      await pump(tester, openUrl: (Uri url) async => false);
      await tester.tap(find.text(LoginIssueScreen.getHelpLabel));
      await tester.pump();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining(p.supportUrl), findsOneWidget);
    },
  );

  testWidgets('a launcher that throws is handled the same way', (tester) async {
    await pump(
      tester,
      openUrl: (Uri url) async => throw StateError('no browser'),
    );
    await tester.tap(find.text(LoginIssueScreen.getHelpLabel));
    await tester.pump();
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets(
    'every error screen offers help, even with no Retry and no Sign Out',
    (tester) async {
      await pump(tester, displaySignOutButton: false);
      expect(find.text('Retry'), findsNothing);
      expect(find.text('Sign Out'), findsNothing);
      expect(find.text(LoginIssueScreen.getHelpLabel), findsOneWidget);
    },
  );

  testWidgets('Retry still retries', (tester) async {
    var retried = 0;
    await pump(tester, onRetry: () => retried++);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(retried, 1);
  });

  testWidgets(
    'on a short screen (a phone in landscape) it scrolls instead of overflowing',
    (tester) async {
      tester.view.physicalSize = const Size(800, 320);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pump(tester, onRetry: () {});
      expect(tester.takeException(), isNull);
      final scrollable = find.byType(SingleChildScrollView);
      expect(scrollable, findsOneWidget);
      await tester.dragUntilVisible(
        find.text(LoginIssueScreen.getHelpLabel),
        scrollable,
        const Offset(0, -100),
      );
      expect(find.text(LoginIssueScreen.getHelpLabel), findsOneWidget);
    },
  );

  testWidgets('Sign Out replaces this screen, through the auth fade route, '
      'with the sign-in page set to sign out', (tester) async {
    final observer = _ReplaceObserver();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(0.7)),
          child: child ?? fail('MaterialApp built no child'),
        ),
        home: LoginIssueScreen(
          message: 'Offline',
          openUrl: (Uri url) async => true,
        ),
      ),
    );
    await tester.tap(find.text('Sign Out'));
    await tester.pump();

    expect(observer.replacements, [isA<PageRouteBuilder<Object?>>()]);
    // A new route is built offstage on its first frame.
    final page = tester.widget<UserAuthPage>(
      find.byType(UserAuthPage, skipOffstage: false),
    );
    expect(
      (page.isUserLoggingOut, page.createLinkedTipper, page.googleClientId),
      (true, false, ''),
    );
    // Only where Sign Out leads is checked here. The sign-in page starts its
    // own sign out, which fails without Firebase and is caught there; taking
    // the page down keeps that failure off the screen.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the message sits on a card in the given colour, in white', (
    tester,
  ) async {
    await pump(tester, message: 'Offline', msgColor: Colors.orange);

    final card = tester.widget<Card>(
      find.ancestor(of: find.text('Offline'), matching: find.byType(Card)),
    );
    expect(card.color, Colors.orange);
    final text = tester.widget<Text>(find.text('Offline'));
    expect(text.style?.color, Colors.white);
    expect(text.textAlign, TextAlign.center);
  });

  test('the message card is red unless told otherwise', () {
    expect(const LoginIssueScreen(message: 'Offline').msgColor, Colors.red);
  });

  for (final (retry, signOut) in [
    (true, true),
    (true, false),
    (false, true),
    (false, false),
  ]) {
    testWidgets('with Retry ${retry ? 'shown' : 'hidden'} and Sign Out '
        '${signOut ? 'shown' : 'hidden'}, the icon, message and buttons keep '
        'their spacing, Get help last', (tester) async {
      await pump(
        tester,
        onRetry: retry ? () {} : null,
        displaySignOutButton: signOut,
      );

      final top = tester.getTopLeft(find.byType(SingleChildScrollView)).dy;
      final icon = tester.getRect(find.byType(AppIcon));
      final card = tester.getRect(find.byType(Card));
      Rect button(String label) => tester.getRect(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(OutlinedButton),
        ),
      );
      final buttons = [
        if (retry) button('Retry'),
        if (signOut) button('Sign Out'),
        button(LoginIssueScreen.getHelpLabel),
      ];
      expect(icon.top - top, 70, reason: 'space above the icon');
      expect(card.top - icon.bottom, 40, reason: 'icon to message');
      expect(buttons.first.top - card.bottom, 20, reason: 'message to buttons');
      expect(
        [
          for (var i = 1; i < buttons.length; i++)
            buttons[i].top - buttons[i - 1].bottom,
        ],
        List<double>.filled(buttons.length - 1, 12),
        reason: 'between buttons',
      );
    });
  }

  testWidgets('each button shows its icon before its label, at its width', (
    tester,
  ) async {
    await pump(tester, onRetry: () {});

    Finder button(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byType(OutlinedButton),
    );
    for (final (label, icon) in [
      ('Retry', Icons.refresh),
      ('Sign Out', Icons.logout),
      (LoginIssueScreen.getHelpLabel, Icons.help_outline),
    ]) {
      final iconFinder = find.descendant(
        of: button(label),
        matching: find.byIcon(icon),
      );
      expect(iconFinder, findsOneWidget, reason: label);
      expect(
        tester.getTopRight(iconFinder).dx,
        lessThanOrEqualTo(tester.getTopLeft(find.text(label)).dx),
        reason: label,
      );
    }
    expect(tester.getSize(button('Retry')).width, 150);
    expect(tester.getSize(button('Sign Out')).width, 150);
    expect(
      tester.getTopLeft(find.text(LoginIssueScreen.getHelpLabel)).dx -
          tester.getTopRight(find.byIcon(Icons.help_outline)).dx,
      4,
      reason: 'the gap between the help icon and its label',
    );
  });

  testWidgets('Get help is never narrower than the other buttons', (
    tester,
  ) async {
    // A tiny text scale makes its label shorter than 150.
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(0.2)),
          child: child ?? fail('MaterialApp built no child'),
        ),
        home: LoginIssueScreen(message: 'm', openUrl: (Uri url) async => true),
      ),
    );

    expect(
      tester
          .getSize(
            find.ancestor(
              of: find.text(LoginIssueScreen.getHelpLabel),
              matching: find.byType(OutlinedButton),
            ),
          )
          .width,
      150,
    );
  });

  testWidgets('a long message wraps within 300 wide', (tester) async {
    await pump(tester, message: 'A long explanation of the problem. ' * 8);

    final card = tester.getSize(find.byType(Card));
    expect(card.width, lessThanOrEqualTo(300));
    expect(card.width, greaterThan(280));
    expect(card.height, greaterThan(60), reason: 'it wraps onto more lines');
  });

  testWidgets('a short message sits on a narrow card, centred, with the text '
      '8 inside it', (tester) async {
    await pump(tester, message: 'Offline');

    final card = tester.getRect(
      find.descendant(of: find.byType(Card), matching: find.byType(Material)),
    );
    final text = tester.getRect(find.text('Offline'));
    final screen = tester.getRect(find.byType(SingleChildScrollView));
    expect(card.width, lessThan(200));
    expect(card.center.dx, moreOrLessEquals(screen.center.dx, epsilon: 1));
    expect(
      (
        text.left - card.left,
        text.top - card.top,
        card.right - text.right,
        card.bottom - text.bottom,
      ),
      (8, 8, 8, 8),
    );
  });

  testWidgets('Retry and Sign Out centre their icon and label', (tester) async {
    await pump(tester, onRetry: () {});

    for (final label in ['Retry', 'Sign Out']) {
      final button = tester.getRect(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(OutlinedButton),
        ),
      );
      final icon = tester.getRect(
        find.descendant(
          of: find.ancestor(
            of: find.text(label),
            matching: find.byType(OutlinedButton),
          ),
          matching: find.byType(Icon),
        ),
      );
      final text = tester.getRect(find.text(label));
      expect(text.left, icon.right, reason: '$label sits against its icon');
      expect(
        icon.left - button.left,
        moreOrLessEquals(button.right - text.right, epsilon: 1),
        reason: label,
      );
    }
  });

  testWidgets('Get help grows to fit a long label', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child ?? fail('MaterialApp built no child'),
        ),
        home: LoginIssueScreen(
          message: 'm',
          displaySignOutButton: false,
          openUrl: (Uri url) async => true,
        ),
      ),
    );

    final button = tester.getRect(
      find.ancestor(
        of: find.text(LoginIssueScreen.getHelpLabel),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(button.width, greaterThan(200));
    expect(
      tester.getRect(find.text(LoginIssueScreen.getHelpLabel)).right,
      lessThanOrEqualTo(button.right),
    );
    expect(tester.takeException(), isNull);
  });
}
