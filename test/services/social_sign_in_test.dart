import 'package:daufootytipping/services/social_sign_in.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockAuth extends Mock implements FirebaseAuth {}

class _MockUser extends Mock implements User {}

class _MockNative extends Mock implements NativeCredentials {}

class _FakeProvider extends Fake implements AuthProvider {}

class _FakeAuthCredential extends Fake implements AuthCredential {}

class _FakeOAuthCredential extends Fake implements OAuthCredential {}

class _FakeUserCredential extends Fake implements UserCredential {}

void main() {
  late _MockAuth auth;
  late _MockUser user;
  late _MockNative native;
  final credential = _FakeOAuthCredential();

  setUpAll(() {
    registerFallbackValue(_FakeProvider());
    registerFallbackValue(_FakeAuthCredential());
    registerFallbackValue(SocialProvider.google);
  });

  setUp(() {
    auth = _MockAuth();
    user = _MockUser();
    native = _MockNative();
    when(
      () => native.credentialFor(
        any(),
        googleClientId: any(named: 'googleClientId'),
      ),
    ).thenAnswer((_) async => credential);
    when(() => auth.signInWithCredential(any()))
        .thenAnswer((_) async => _FakeUserCredential());
    when(() => auth.signInWithProvider(any()))
        .thenAnswer((_) async => _FakeUserCredential());
    when(() => auth.signInWithPopup(any()))
        .thenAnswer((_) async => _FakeUserCredential());
    when(() => user.reauthenticateWithCredential(any()))
        .thenAnswer((_) async => _FakeUserCredential());
    when(() => user.reauthenticateWithProvider(any()))
        .thenAnswer((_) async => _FakeUserCredential());
    when(() => user.reauthenticateWithPopup(any()))
        .thenAnswer((_) async => _FakeUserCredential());
  });

  SocialSignIn on(TargetPlatform platform, {bool isWeb = false}) =>
      SocialSignIn(
        auth: auth,
        native: native,
        isWeb: isWeb,
        platform: platform,
      );

  group('provider ids', () {
    test('Google and Apple are known, anything else is not', () {
      expect(
        SocialProvider.fromProviderId('google.com'),
        SocialProvider.google,
      );
      expect(SocialProvider.fromProviderId('apple.com'), SocialProvider.apple);
      expect(SocialProvider.fromProviderId('password'), isNull);
    });
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    group('on ${platform.name}', () {
      for (final provider in SocialProvider.values) {
        test('${provider.name}: signing in again uses the native sheet, '
            'as signing in does', () async {
          await on(platform).reauthenticate(user, provider);
          await on(platform).signIn(provider);

          verify(() => user.reauthenticateWithCredential(credential)).called(1);
          verify(() => auth.signInWithCredential(credential)).called(1);
          verifyNever(() => user.reauthenticateWithProvider(any()));
          verifyNever(() => auth.signInWithProvider(any()));
        });
      }

      test('Google sign-in passes the configured client', () async {
        await on(platform)
            .signIn(SocialProvider.google, googleClientId: ' client-id ');

        verify(
          () => native.credentialFor(
            SocialProvider.google,
            googleClientId: 'client-id',
          ),
        ).called(1);
      });

      test('an empty configured client leaves the app its own', () async {
        await on(platform).signIn(SocialProvider.google, googleClientId: ' ');

        verify(() => native.credentialFor(SocialProvider.google)).called(1);
      });
    });
  }

  group('on Android', () {
    test('Apple uses Firebase\'s own flow, with email and name', () async {
      await on(TargetPlatform.android)
          .reauthenticate(user, SocialProvider.apple);
      await on(TargetPlatform.android).signIn(SocialProvider.apple);

      final reauthProvider = verify(
        () => user.reauthenticateWithProvider(captureAny()),
      ).captured.single;
      final signInProvider = verify(() => auth.signInWithProvider(captureAny()))
          .captured
          .single;
      for (final provider in [reauthProvider, signInProvider]) {
        expect(
          provider,
          isA<AppleAuthProvider>().having(
            (p) => p.scopes,
            'scopes',
            containsAll(<String>['email', 'name']),
          ),
        );
      }
      verifyNever(() => native.credentialFor(any()));
    });

    test('Google uses the native sheet, without the iOS client', () async {
      await on(TargetPlatform.android)
          .reauthenticate(user, SocialProvider.google);
      await on(TargetPlatform.android)
          .signIn(SocialProvider.google, googleClientId: 'client-id');

      verify(() => user.reauthenticateWithCredential(credential)).called(1);
      verify(() => auth.signInWithCredential(credential)).called(1);
      verify(() => native.credentialFor(SocialProvider.google)).called(2);
    });
  });

  group('on the web', () {
    for (final provider in SocialProvider.values) {
      test('${provider.name} uses a popup for both', () async {
        final web = on(TargetPlatform.iOS, isWeb: true);
        await web.reauthenticate(user, provider);
        await web.signIn(provider);

        verify(() => user.reauthenticateWithPopup(any())).called(1);
        verify(() => auth.signInWithPopup(any())).called(1);
        verifyNever(() => native.credentialFor(any()));
      });
    }
  });

  test('closing the native sheet is passed on, and nothing signs in', () async {
    when(() => native.credentialFor(any()))
        .thenAnswer((_) async => throw const SocialSignInCancelled());

    await expectLater(
      on(TargetPlatform.iOS).reauthenticate(user, SocialProvider.google),
      throwsA(isA<SocialSignInCancelled>()),
    );
    verifyNever(() => user.reauthenticateWithCredential(any()));
  });
}
