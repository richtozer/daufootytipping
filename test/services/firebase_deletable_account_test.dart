import 'package:daufootytipping/services/account_deletion.dart';
import 'package:daufootytipping/services/firebase_deletable_account.dart';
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

class _FakeUserInfo extends Fake implements UserInfo {
  _FakeUserInfo(this.providerId);

  @override
  final String providerId;
}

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
    when(() => auth.currentUser).thenReturn(user);
    when(() => user.providerData).thenReturn([_FakeUserInfo('apple.com')]);
    when(
      () => native.credentialFor(
        any(),
        googleClientId: any(named: 'googleClientId'),
      ),
    ).thenAnswer((_) async => credential);
  });

  /// The account as the iOS app has it: the platform's own sign-in sheet.
  FirebaseDeletableAccount account() => FirebaseDeletableAccount(
    auth,
    SocialSignIn(
      auth: auth,
      native: native,
      isWeb: false,
      platform: TargetPlatform.iOS,
    ),
  );

  void reauthenticationAnswers(Future<UserCredential> Function() answer) {
    when(() => user.reauthenticateWithCredential(any()))
        .thenAnswer((_) => answer());
  }

  group('signing in again with Apple', () {
    test('works when Apple says it did, and asks Apple', () async {
      reauthenticationAnswers(() async => _FakeCredential());

      await account().reauthenticate();

      verify(() => native.credentialFor(SocialProvider.apple)).called(1);
      verify(() => user.reauthenticateWithCredential(credential)).called(1);
      verifyNever(() => user.reauthenticateWithProvider(any()));
    });

    for (final code in [
      'user-mismatch',
      'user-not-found',
      'invalid-credential',
      'invalid-verification-code',
      'invalid-verification-id',
      'network-request-failed',
    ]) {
      test(
        'a failure with $code stops the deletion, it is not taken as success',
        () async {
          reauthenticationAnswers(
            () async => throw FirebaseAuthException(code: code),
          );

          await expectLater(
            account().reauthenticate(),
            throwsA(
              isA<FirebaseAuthException>().having((e) => e.code, 'code', code),
            ),
          );
        },
      );
    }
  });

  group('signing in again with Google', () {
    setUp(
      () =>
          when(() => user.providerData)
              .thenReturn([_FakeUserInfo('google.com')]),
    );

    test('uses the Google sheet, not the web page iOS refuses', () async {
      reauthenticationAnswers(() async => _FakeCredential());

      await account().reauthenticate();

      verify(() => native.credentialFor(SocialProvider.google)).called(1);
      verify(() => user.reauthenticateWithCredential(credential)).called(1);
      verifyNever(() => user.reauthenticateWithProvider(any()));
    });

    test('passes a failure on', () async {
      reauthenticationAnswers(
        () async => throw FirebaseAuthException(code: 'invalid-credential'),
      );

      await expectLater(
        account().reauthenticate(),
        throwsA(isA<FirebaseAuthException>()),
      );
    });
  });

  group('backing out of the sign-in sheet', () {
    for (final provider in ['apple.com', 'google.com']) {
      for (final code in [
        'web-context-canceled',
        'canceled',
        'popup-closed-by-user',
      ]) {
        test(
          '$provider: closing it ($code) is told apart from a failure',
          () async {
            when(() => user.providerData).thenReturn([_FakeUserInfo(provider)]);
            reauthenticationAnswers(
              () async => throw FirebaseAuthException(code: code),
            );

            await expectLater(
              account().reauthenticate(),
              throwsA(isA<SignInAgainCancelled>()),
            );
          },
        );
      }

      test('$provider: closing the native sheet is told apart', () async {
        when(() => user.providerData).thenReturn([_FakeUserInfo(provider)]);
        when(() => native.credentialFor(any()))
            .thenAnswer((_) async => throw const SocialSignInCancelled());

        await expectLater(
          account().reauthenticate(),
          throwsA(isA<SignInAgainCancelled>()),
        );
        verifyNever(() => user.reauthenticateWithCredential(any()));
      });
    }
  });

  group('an account that cannot sign in again', () {
    test('one with another provider is told so', () async {
      when(() => user.providerData).thenReturn([_FakeUserInfo('password')]);

      await expectLater(
        account().reauthenticate(),
        throwsA(isA<SignInAgainUnsupported>()),
      );
    });

    test('one with no provider is told so', () async {
      when(() => user.providerData).thenReturn(const <UserInfo>[]);

      await expectLater(
        account().reauthenticate(),
        throwsA(isA<SignInAgainUnsupported>()),
      );
    });

    test('nobody signed in throws', () async {
      when(() => auth.currentUser).thenReturn(null);

      await expectLater(account().reauthenticate(), throwsStateError);
    });
  });

  group('deleting the account', () {
    test('a provider that wants a fresher sign-in is told apart', () async {
      when(() => user.delete()).thenAnswer(
        (_) async => throw FirebaseAuthException(code: 'requires-recent-login'),
      );

      await expectLater(
        account().delete(),
        throwsA(isA<RecentSignInRequired>()),
      );
    });

    test('any other failure is passed on as it is', () async {
      when(() => user.delete()).thenAnswer(
        (_) async =>
            throw FirebaseAuthException(code: 'network-request-failed'),
      );

      await expectLater(
        account().delete(),
        throwsA(isA<FirebaseAuthException>()),
      );
    });

    test('succeeds when the provider deletes it', () async {
      when(() => user.delete()).thenAnswer((_) async {});

      await account().delete();

      verify(() => user.delete()).called(1);
    });
  });

  test('the last sign-in time comes from the account\'s metadata', () {
    final signedIn = DateTime.utc(2027, 3, 12, 6);
    when(() => user.metadata).thenReturn(
      UserMetadata(
        signedIn.millisecondsSinceEpoch,
        signedIn.millisecondsSinceEpoch,
      ),
    );

    expect(account().lastSignInTime?.toUtc(), signedIn);
  });
}

class _FakeCredential extends Fake implements UserCredential {}
