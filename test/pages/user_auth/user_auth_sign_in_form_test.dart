import 'dart:async';

import 'package:daufootytipping/pages/user_auth/user_auth_sign_in_form.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_sign_in_parts.dart';
import 'package:daufootytipping/services/social_sign_in.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

class _MockAuth extends Mock implements FirebaseAuth {}

class _MockSocialSignIn extends Mock implements SocialSignIn {}

class _FakeUserCredential extends Fake implements UserCredential {}

/// The sign-in page: Apple and Google, email and password, and help.
void main() {
  late _MockAuth auth;
  late _MockSocialSignIn social;

  setUpAll(() => registerFallbackValue(SocialProvider.google));

  setUp(() {
    auth = _MockAuth();
    social = _MockSocialSignIn();
    when(
      () => auth.signInWithEmailAndPassword(
        email: any(named: 'email'),
        password: any(named: 'password'),
      ),
    ).thenAnswer((_) async => _FakeUserCredential());
    when(
      () => auth.createUserWithEmailAndPassword(
        email: any(named: 'email'),
        password: any(named: 'password'),
      ),
    ).thenAnswer((_) async => _FakeUserCredential());
    when(() => auth.sendPasswordResetEmail(email: any(named: 'email')))
        .thenAnswer((_) async {});
    when(
      () => social.signIn(any(), googleClientId: any(named: 'googleClientId')),
    ).thenAnswer((_) async {});
  });

  Future<void> pumpForm(WidgetTester tester) async {
    tester.view.physicalSize = const Size(600, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UserAuthSignInForm(
            googleClientId: 'client',
            auth: auth,
            socialSignIn: social,
          ),
        ),
      ),
    );
  }

  Future<void> openEmailSignIn(WidgetTester tester) async {
    await tester.tap(find.textContaining('Tap here to sign in with email'));
    await tester.pumpAndSettle();
  }

  testWidgets('submitting with no email or password says both are needed', (
    tester,
  ) async {
    await pumpForm(tester);
    await openEmailSignIn(tester);

    // The password field submits the form from the keyboard.
    await tester.showKeyboard(find.byType(TextField).last);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text('Email and password are required.'), findsOneWidget);
  });

  testWidgets('a password reset with no email asks for the email', (
    tester,
  ) async {
    await pumpForm(tester);
    await openEmailSignIn(tester);
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();

    // In reset mode the email field submits the reset from the keyboard.
    await tester.showKeyboard(find.byType(TextField).first);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(
      find.text('Enter your email below to reset password.'),
      findsOneWidget,
    );
  });

  testWidgets('the help shows the app version', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'DAU Tips',
      packageName: 'com.example.dau',
      version: '1.2.3',
      buildNumber: '45',
      buildSignature: '',
    );
    await pumpForm(tester);

    await tester.tap(find.text('Need help? Tap here.'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('App Version: 1.2.3 (Build 45)'),
      findsOneWidget,
    );
  });

  Future<void> enterCredentials(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).first, ' me@example.com ');
    await tester.enterText(find.byType(TextField).last, 'secret');
  }

  ElevatedButton primaryButton(WidgetTester tester, String label) =>
      tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, label));

  group('email sign-in', () {
    testWidgets('signs in with the trimmed email, and is busy meanwhile', (
      tester,
    ) async {
      final signedIn = Completer<UserCredential>();
      when(
        () => auth.signInWithEmailAndPassword(
          email: any(named: 'email'),
          password: any(named: 'password'),
        ),
      ).thenAnswer((_) => signedIn.future);
      await pumpForm(tester);
      await openEmailSignIn(tester);
      await enterCredentials(tester);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pump();

      verify(
        () => auth.signInWithEmailAndPassword(
          email: 'me@example.com',
          password: 'secret',
        ),
      ).called(1);
      expect(primaryButton(tester, 'Sign In').onPressed, isNull);
      expect(
        tester
            .widget<Opacity>(
              find.ancestor(
                of: find.text('Sign in with Google'),
                matching: find.byType(Opacity),
              ),
            )
            .opacity,
        0.6,
      );

      signedIn.complete(_FakeUserCredential());
      await tester.pumpAndSettle();
      expect(primaryButton(tester, 'Sign In').onPressed, isNotNull);
    });

    final signInFailures = <String, String>{
      'invalid-email': 'Please enter a valid email address.',
      'user-disabled': 'This account has been disabled.',
      'user-not-found': 'Incorrect email or password.',
      'wrong-password': 'Incorrect email or password.',
      'invalid-credential': 'Incorrect email or password.',
      'invalid-login-credentials': 'Incorrect email or password.',
      'too-many-requests': 'Too many attempts. Please try again later.',
      'network-request-failed':
          'Network error. Check your connection and try again.',
      'operation-not-allowed': 'Email/password sign-in is not enabled.',
      'email-already-in-use': 'An account already exists with this email.',
      'weak-password': 'Password is too weak. Use at least 6 characters.',
      'something-else': 'Could not sign in. Please try again.',
    };
    for (final MapEntry(key: code, value: message) in signInFailures.entries) {
      testWidgets('a sign-in refused with $code says "$message"', (
        tester,
      ) async {
        when(
          () => auth.signInWithEmailAndPassword(
            email: any(named: 'email'),
            password: any(named: 'password'),
          ),
        ).thenThrow(FirebaseAuthException(code: code));
        await pumpForm(tester);
        await openEmailSignIn(tester);
        await enterCredentials(tester);

        await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
        await tester.pumpAndSettle();

        expect(find.text(message), findsOneWidget);
      });
    }

    testWidgets('a sign-in that fails some other way says so', (tester) async {
      when(
        () => auth.signInWithEmailAndPassword(
          email: any(named: 'email'),
          password: any(named: 'password'),
        ),
      ).thenThrow(StateError('broken'));
      await pumpForm(tester);
      await openEmailSignIn(tester);
      await enterCredentials(tester);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pumpAndSettle();

      expect(find.text('Email authentication failed.'), findsOneWidget);
    });
  });

  group('registering', () {
    Future<void> openRegister(WidgetTester tester) async {
      await pumpForm(tester);
      await openEmailSignIn(tester);
      await tester.tap(find.text('Need an email account? Register'));
      await tester.pumpAndSettle();
    }

    testWidgets('creates the account, and can go back to signing in', (
      tester,
    ) async {
      await openRegister(tester);
      expect(
        find.text('Optionally, you can register with your email and password.'),
        findsOneWidget,
      );
      expect(find.text('Forgot password?'), findsNothing);
      await enterCredentials(tester);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Register'));
      await tester.pumpAndSettle();

      verify(
        () => auth.createUserWithEmailAndPassword(
          email: 'me@example.com',
          password: 'secret',
        ),
      ).called(1);

      await tester.tap(find.text('Already have an account? Sign in'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ElevatedButton, 'Sign In'), findsOneWidget);
    });

    testWidgets('hiding the email options keeps the registration', (
      tester,
    ) async {
      await openRegister(tester);

      await tester.tap(find.text('Hide email sign-in options'));
      await tester.pumpAndSettle();
      await openEmailSignIn(tester);

      expect(find.widgetWithText(ElevatedButton, 'Register'), findsOneWidget);
      expect(
        find.textContaining('please register with your Apple or Google'),
        findsOneWidget,
      );
    });

    for (final MapEntry(key: code, value: message) in {
      'operation-not-allowed': 'Email/password registration is not enabled.',
      'email-already-in-use': 'An account already exists with this email.',
      'something-else': 'Could not create your account. Please try again.',
    }.entries) {
      testWidgets('a registration refused with $code says "$message"', (
        tester,
      ) async {
        when(
          () => auth.createUserWithEmailAndPassword(
            email: any(named: 'email'),
            password: any(named: 'password'),
          ),
        ).thenThrow(FirebaseAuthException(code: code));
        await openRegister(tester);
        await enterCredentials(tester);

        await tester.tap(find.widgetWithText(ElevatedButton, 'Register'));
        await tester.pumpAndSettle();

        expect(find.text(message), findsOneWidget);
      });
    }
  });

  group('password reset', () {
    const sent =
        'If an account exists for this email, a password reset link has '
        'been sent to your inbox.';

    Future<void> openReset(WidgetTester tester) async {
      await pumpForm(tester);
      await openEmailSignIn(tester);
      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), ' me@example.com ');
    }

    testWidgets('sends the link and says so, and can go back', (tester) async {
      await openReset(tester);
      expect(find.byType(TextField), findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Reset'));
      await tester.pumpAndSettle();

      verify(() => auth.sendPasswordResetEmail(email: 'me@example.com'))
          .called(1);
      expect(find.text(sent), findsNWidgets(2), reason: 'card and snackbar');

      await tester.tap(find.text('Back to sign in'));
      await tester.pumpAndSettle();
      expect(find.text(sent), findsOneWidget, reason: 'the snackbar alone');
      expect(find.byType(TextField), findsNWidgets(2));
    });

    for (final MapEntry(key: code, value: message) in {
      'invalid-email': 'Please enter a valid email address.',
      'user-not-found': 'No account was found for that email address.',
      'user-disabled': 'This account has been disabled.',
      'operation-not-allowed':
          'Password reset is not enabled for this project.',
      'too-many-requests': 'Too many attempts. Please try again later.',
      'network-request-failed':
          'Network error. Check your connection and try again.',
      'something-else': 'Failed to send password reset email.',
    }.entries) {
      testWidgets('a reset refused with $code says "$message"', (tester) async {
        when(() => auth.sendPasswordResetEmail(email: any(named: 'email')))
            .thenThrow(FirebaseAuthException(code: code));
        await openReset(tester);

        await tester.tap(find.widgetWithText(ElevatedButton, 'Reset'));
        await tester.pumpAndSettle();

        expect(find.text(message), findsOneWidget);
      });
    }

    testWidgets('Done straight after Reset sends one link, not two', (
      tester,
    ) async {
      final sending = Completer<void>();
      when(() => auth.sendPasswordResetEmail(email: any(named: 'email')))
          .thenAnswer((_) => sending.future);
      await openReset(tester);
      await tester.showKeyboard(find.byType(TextField));

      // No frame between the two, so the field has not seen the busy page.
      await tester.tap(find.widgetWithText(ElevatedButton, 'Reset'));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      sending.complete();
      await tester.pumpAndSettle();

      verify(() => auth.sendPasswordResetEmail(email: 'me@example.com'))
          .called(1);
    });

    testWidgets('hiding the email options leaves the reset', (tester) async {
      await openReset(tester);

      await tester.tap(find.text('Hide email sign-in options'));
      await tester.pumpAndSettle();
      await openEmailSignIn(tester);

      expect(find.widgetWithText(ElevatedButton, 'Sign In'), findsOneWidget);
    });

    testWidgets('a reset that fails some other way says so', (tester) async {
      when(() => auth.sendPasswordResetEmail(email: any(named: 'email')))
          .thenThrow(StateError('broken'));
      await openReset(tester);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Reset'));
      await tester.pumpAndSettle();

      expect(find.text('Could not send password reset email.'), findsOneWidget);
    });
  });

  testWidgets('the email options hide again, clearing any error', (
    tester,
  ) async {
    await pumpForm(tester);
    await openEmailSignIn(tester);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
    await tester.pumpAndSettle();
    expect(find.text('Email and password are required.'), findsOneWidget);

    await tester.tap(find.text('Hide email sign-in options'));
    await tester.pumpAndSettle();

    expect(find.text('Email and password are required.'), findsNothing);
    expect(
      find.textContaining('Tap here to sign in with email'),
      findsOneWidget,
    );
  });

  testWidgets('the email field moves on to the password', (tester) async {
    // Next used to move focus twice, past the password to Sign In.
    await pumpForm(tester);
    await openEmailSignIn(tester);

    await tester.showKeyboard(find.byType(TextField).first);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();

    final EditableText password = tester.widget<EditableText>(
      find.descendant(
        of: find.byType(TextField).last,
        matching: find.byType(EditableText),
      ),
    );
    expect(password.focusNode.hasFocus, isTrue);
  });

  group('Apple and Google', () {
    testWidgets('Google signs in with the configured client', (tester) async {
      await pumpForm(tester);

      await tester.tap(find.text('Sign in with Google'));
      await tester.pumpAndSettle();

      verify(
        () => social.signIn(SocialProvider.google, googleClientId: 'client'),
      ).called(1);
      expect(find.text('Google sign-in failed.'), findsNothing);
    });

    testWidgets('a closed sheet is not an error', (tester) async {
      when(
        () =>
            social.signIn(any(), googleClientId: any(named: 'googleClientId')),
      ).thenThrow(const SocialSignInCancelled());
      await pumpForm(tester);

      await tester.tap(find.text('Sign in with Google'));
      await tester.pumpAndSettle();

      expect(find.text('Google sign-in failed.'), findsNothing);
      expect(find.byType(Card), findsNothing);
    });

    for (final (label, provider, message) in [
      ('Google', 'Sign in with Google', 'Google sign-in failed.'),
      ('Apple', 'Sign in with Apple', 'Apple sign-in failed.'),
    ]) {
      testWidgets('a $label sign-in that fails says so', (tester) async {
        when(
          () => social.signIn(
            any(),
            googleClientId: any(named: 'googleClientId'),
          ),
        ).thenThrow(StateError('broken'));
        await pumpForm(tester);

        await tester.tap(find.text(provider));
        await tester.pumpAndSettle();

        expect(find.text(message), findsOneWidget);
      });
    }

    testWidgets('Google comes first, except on iOS where Apple does', (
      tester,
    ) async {
      await pumpForm(tester);
      expect(
        tester.getTopLeft(find.text('Sign in with Google')).dy,
        lessThan(tester.getTopLeft(find.byType(SignInWithAppleButton)).dy),
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await pumpForm(tester);
      await tester.pump();
      expect(
        tester.getTopLeft(find.byType(SignInWithAppleButton)).dy,
        lessThan(tester.getTopLeft(find.text('Sign in with Google')).dy),
      );
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('the web stats link', () {
    Future<void> pumpLink(WidgetTester tester, {bool enabled = true}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ViewStatsLink(
                auth: auth,
                enabled: enabled,
                colour: Colors.black,
              ),
            ),
          ),
        );

    testWidgets('signs in anonymously', (tester) async {
      when(() => auth.signInAnonymously())
          .thenAnswer((_) async => _FakeUserCredential());
      await pumpLink(tester);

      await tester.tap(find.text('Tap here to view Stats'));
      await tester.pumpAndSettle();

      verify(() => auth.signInAnonymously()).called(1);
    });

    testWidgets('says so when the sign-in fails', (tester) async {
      when(() => auth.signInAnonymously()).thenThrow(StateError('offline'));
      await pumpLink(tester);

      await tester.tap(find.text('Tap here to view Stats'));
      await tester.pumpAndSettle();

      expect(
        find.text('Anonymous sign-in failed: Bad state: offline'),
        findsOneWidget,
      );
    });

    testWidgets('cannot be tapped while a sign-in is in progress', (
      tester,
    ) async {
      await pumpLink(tester, enabled: false);

      expect(
        tester.widget<TextButton>(find.byType(TextButton)).onPressed,
        isNull,
      );
    });
  });

  testWidgets('the fields stand out in dark mode', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    late SignInColours colours;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            colours = SignInColours.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(colours.inputText, Colors.white);
    expect(colours.inputFill, const Color(0xFF1E2A1F));
    expect(colours.inputLabel, Colors.white.withValues(alpha: 0.9));
    expect(colours.inputBorder, Colors.white.withValues(alpha: 0.55));
  });
}
