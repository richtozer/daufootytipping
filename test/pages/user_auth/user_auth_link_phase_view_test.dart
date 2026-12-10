import 'package:daufootytipping/pages/user_auth/app_loading_screen.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_link_phase_view.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_login_issue_screen.dart';
import 'package:daufootytipping/view_models/sign_in_link_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockController extends Mock implements SignInLinkController {}

void main() {
  late _MockController controller;
  late List<VoidCallback> listeners;
  late List<BuildContext> askedForAlias;

  setUp(() {
    controller = _MockController();
    listeners = [];
    askedForAlias = [];
    when(() => controller.addListener(any())).thenAnswer(
      (invocation) =>
          listeners.add(invocation.positionalArguments.first as VoidCallback),
    );
    when(() => controller.removeListener(any())).thenAnswer((_) {});
    when(() => controller.message).thenReturn(null);
    when(() => controller.retry()).thenAnswer((_) async {});
  });

  Future<void> pumpView(WidgetTester tester, LinkPhase phase) async {
    when(() => controller.phase).thenReturn(phase);
    await tester.pumpWidget(
      MaterialApp(
        // The test font is wider than a real one: shrink it so the issue
        // screen's fixed-width buttons fit.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(0.7)),
          child: child ?? fail('MaterialApp built no child'),
        ),
        home: UserAuthLinkPhaseView(
          controller: controller,
          onNeedsAlias: askedForAlias.add,
        ),
      ),
    );
  }

  String issueMessage(WidgetTester tester) =>
      tester.widget<LoginIssueScreen>(find.byType(LoginIssueScreen)).message;

  testWidgets('shows a spinner while the tipper is being found', (
    tester,
  ) async {
    await pumpView(tester, LinkPhase.resolving);

    expect(find.byType(AppLoadingScreen), findsOneWidget);
    expect(askedForAlias, isEmpty);
  });

  testWidgets('opens the home page once the tipper is linked', (tester) async {
    await pumpView(tester, LinkPhase.ready);
    // The home page cannot be built without the app's services behind it,
    // so it fails at once asking for the first of them. That failure is
    // how this test sees that the home page is what the view builds.
    expect(
      tester.takeException(),
      isA<StateError>().having(
        (error) => error.message,
        'message',
        contains('DAUCompsViewModel is not registered'),
      ),
    );
    expect(find.byType(AppLoadingScreen), findsNothing);
    expect(find.byType(LoginIssueScreen), findsNothing);
    expect(askedForAlias, isEmpty);
  });

  testWidgets('asks for an alias on each build while one is needed', (
    tester,
  ) async {
    await pumpView(tester, LinkPhase.needsAlias);

    expect(askedForAlias, hasLength(1));
    expect(
      find.ancestor(
        of: find.byWidget(askedForAlias.single.widget),
        matching: find.byType(UserAuthLinkPhaseView),
      ),
      findsOneWidget,
    );
    expect(find.byType(AppLoadingScreen), findsNothing);
    expect(find.byType(LoginIssueScreen), findsNothing);

    for (final listener in List.of(listeners)) {
      listener();
    }
    await tester.pump();
    expect(askedForAlias, hasLength(2));
  });

  group('when the tipper cannot be reached', () {
    testWidgets('says so and offers a retry', (tester) async {
      await pumpView(tester, LinkPhase.unavailable);

      expect(
        issueMessage(tester),
        'Could not sign you in right now. Please try again.',
      );
      tester
          .widget<LoginIssueScreen>(find.byType(LoginIssueScreen))
          .onRetry
          ?.call();
      verify(() => controller.retry()).called(1);
    });

    testWidgets("shows the controller's message when it has one", (
      tester,
    ) async {
      when(() => controller.message).thenReturn('Server is down');
      await pumpView(tester, LinkPhase.unavailable);

      expect(issueMessage(tester), 'Server is down');
    });
  });

  group('when sign-in is refused', () {
    testWidgets('says so with no retry', (tester) async {
      await pumpView(tester, LinkPhase.refused);

      expect(
        issueMessage(tester),
        'Something went wrong signing you in. Please try again. If it keeps '
        'happening, tap Get help.',
      );
      expect(
        tester.widget<LoginIssueScreen>(find.byType(LoginIssueScreen)).onRetry,
        isNull,
      );
    });

    testWidgets("shows the controller's message when it has one", (
      tester,
    ) async {
      when(() => controller.message).thenReturn('Account is blocked');
      await pumpView(tester, LinkPhase.refused);

      expect(issueMessage(tester), 'Account is blocked');
    });
  });

  testWidgets('redraws when the controller moves on', (tester) async {
    await pumpView(tester, LinkPhase.resolving);
    expect(find.byType(AppLoadingScreen), findsOneWidget);

    when(() => controller.phase).thenReturn(LinkPhase.refused);
    for (final listener in List.of(listeners)) {
      listener();
    }
    await tester.pump();

    expect(find.byType(LoginIssueScreen), findsOneWidget);
  });
}
