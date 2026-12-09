import 'package:daufootytipping/pages/user_auth/user_auth_sign_in_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// The email sign-in checks that run before Firebase is asked anything.
void main() {
  Future<void> pumpForm(WidgetTester tester) async {
    tester.view.physicalSize = const Size(600, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: UserAuthSignInForm(googleClientId: '')),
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
}
