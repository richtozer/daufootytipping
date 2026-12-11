import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

/// The providers a tipper signs in with, other than email and password.
enum SocialProvider {
  google('google.com'),
  apple('apple.com');

  const SocialProvider(this.providerId);

  /// The provider id Firebase Auth gives the account's sign-in.
  final String providerId;

  /// The provider for a Firebase Auth provider id, or null for any other.
  static SocialProvider? fromProviderId(String providerId) {
    for (final SocialProvider provider in values) {
      if (provider.providerId == providerId) {
        return provider;
      }
    }
    return null;
  }
}

/// The person closed the Google or Apple sign-in sheet.
class SocialSignInCancelled implements Exception {
  const SocialSignInCancelled();

  @override
  String toString() => 'Social sign-in cancelled';
}

/// Gets a credential from the platform's own Google or Apple sign-in sheet.
class NativeCredentials {
  const NativeCredentials();

  /// The google_sign_in plugin is one object for the whole app and is set up
  /// once, by whichever sign-in comes first.
  static Future<void>? _googleReady;

  /// [googleClientId] is used on iOS and macOS only; null reads the app's own.
  Future<OAuthCredential> credentialFor(
    SocialProvider provider, {
    String? googleClientId,
  }) => switch (provider) {
    SocialProvider.google => _google(googleClientId),
    SocialProvider.apple => _apple(),
  };

  Future<OAuthCredential> _google(String? clientId) async {
    final Future<void> ready = _googleReady ??= GoogleSignIn.instance
        .initialize(clientId: clientId);
    try {
      await ready;
    } on Object {
      _googleReady = null;
      rethrow;
    }
    final GoogleSignInAccount account;
    try {
      account = await GoogleSignIn.instance.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const SocialSignInCancelled();
      }
      rethrow;
    }
    final String? idToken = account.authentication.idToken;
    if (idToken == null) {
      throw FirebaseAuthException(
        code: 'google-missing-id-token',
        message: 'Google sign-in did not return an ID token.',
      );
    }
    return GoogleAuthProvider.credential(idToken: idToken);
  }

  Future<OAuthCredential> _apple() async {
    final String rawNonce = _nonce();
    final AuthorizationCredentialAppleID credential;
    try {
      credential = await SignInWithApple.getAppleIDCredential(
        scopes: <AppleIDAuthorizationScopes>[
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: sha256.convert(utf8.encode(rawNonce)).toString(),
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) {
        throw const SocialSignInCancelled();
      }
      rethrow;
    }
    final String? identityToken = credential.identityToken;
    if (identityToken == null || identityToken.isEmpty) {
      throw FirebaseAuthException(
        code: 'missing-identity-token',
        message: 'Apple sign-in did not return an identity token.',
      );
    }
    return AppleAuthProvider.credentialWithIDToken(
      identityToken,
      rawNonce,
      AppleFullPersonName(
        givenName: credential.givenName,
        familyName: credential.familyName,
      ),
    );
  }

  static String _nonce() {
    const int length = 32;
    const String charset =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final math.Random random = math.Random.secure();
    return List<String>.generate(
      length,
      (_) => charset[random.nextInt(charset.length)],
    ).join();
  }
}

/// Signs in with Google or Apple, and has a signed-in person do so again, the
/// same way on each platform: a popup on the web, Firebase's own Apple flow on
/// Android, and the platform's sign-in sheet everywhere else.
///
/// Signing in again must not use Firebase's provider flow where sign-in does
/// not: on iOS it opens a web page that the iOS-only API key is refused on.
class SocialSignIn {
  SocialSignIn({
    FirebaseAuth? auth,
    NativeCredentials native = const NativeCredentials(),
    bool isWeb = kIsWeb,
    TargetPlatform? platform,
  }) : _auth = auth,
       _native = native,
       _isWeb = isWeb,
       _platform = platform;

  final FirebaseAuth? _auth;
  final NativeCredentials _native;
  final bool _isWeb;
  final TargetPlatform? _platform;

  FirebaseAuth get _firebaseAuth => _auth ?? FirebaseAuth.instance;

  TargetPlatform get _targetPlatform => _platform ?? defaultTargetPlatform;

  /// Signs in. Throws [SocialSignInCancelled] if the person closes the sheet.
  /// [googleClientId] is the configured Google client, used on iOS and macOS.
  Future<void> signIn(
    SocialProvider provider, {
    String googleClientId = '',
  }) async {
    final FirebaseAuth auth = _firebaseAuth;
    if (_isWeb) {
      await auth.signInWithPopup(_providerFor(provider));
      return;
    }
    if (_usesProviderFlow(provider)) {
      await auth.signInWithProvider(_providerFor(provider));
      return;
    }
    await auth.signInWithCredential(
      await _native.credentialFor(
        provider,
        googleClientId: _clientIdFor(googleClientId),
      ),
    );
  }

  /// Has [user] sign in again with [provider]. Throws
  /// [SocialSignInCancelled] if the person closes the sheet.
  Future<void> reauthenticate(User user, SocialProvider provider) async {
    if (_isWeb) {
      await user.reauthenticateWithPopup(_providerFor(provider));
      return;
    }
    if (_usesProviderFlow(provider)) {
      await user.reauthenticateWithProvider(_providerFor(provider));
      return;
    }
    await user.reauthenticateWithCredential(
      await _native.credentialFor(provider),
    );
  }

  bool _usesProviderFlow(SocialProvider provider) =>
      provider == SocialProvider.apple &&
      _targetPlatform == TargetPlatform.android;

  String? _clientIdFor(String configured) {
    final String trimmed = configured.trim();
    final bool appleDevice =
        _targetPlatform == TargetPlatform.iOS ||
        _targetPlatform == TargetPlatform.macOS;
    return appleDevice && trimmed.isNotEmpty ? trimmed : null;
  }

  static AuthProvider _providerFor(SocialProvider provider) =>
      switch (provider) {
        SocialProvider.google => GoogleAuthProvider(),
        SocialProvider.apple =>
          AppleAuthProvider()
            ..addScope('email')
            ..addScope('name'),
      };
}
