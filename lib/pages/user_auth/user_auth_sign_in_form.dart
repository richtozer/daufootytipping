import 'dart:async';
import 'dart:developer';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_email_sign_in.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_sign_in_parts.dart';
import 'package:daufootytipping/services/social_sign_in.dart';
import 'package:daufootytipping/widgets/app_icon.dart';
import 'package:flutter/foundation.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:flutter/material.dart';

/// The sign-in page: Apple and Google, then email and password, then help.
class UserAuthSignInForm extends StatefulWidget {
  /// The configured Google client, used on iOS and macOS.
  final String googleClientId;

  /// Signs in with email and password; Firebase's own unless a test gives one.
  final FirebaseAuth? auth;

  /// Signs in with Apple or Google; the app's own unless a test gives one.
  final SocialSignIn? socialSignIn;

  /// The form, signing in with [auth] and [socialSignIn] when given.
  const UserAuthSignInForm({
    super.key,
    required this.googleClientId,
    this.auth,
    this.socialSignIn,
  });

  @override
  State<UserAuthSignInForm> createState() => _UserAuthSignInFormState();
}

class _UserAuthSignInFormState extends State<UserAuthSignInForm> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  EmailSignInMode _emailMode = EmailSignInMode.signIn;
  bool _isEmailAuthExpanded = false;

  bool get _isRegisterMode => _emailMode == EmailSignInMode.register;
  bool _isAuthInProgress = false;
  String? _socialAuthError;
  String? _emailAuthError;
  String? _emailAuthInfo;
  late final FirebaseAuth _auth = widget.auth ?? FirebaseAuth.instance;
  late final SocialSignIn _socialSignIn = widget.socialSignIn ?? SocialSignIn();

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _signInWithGoogle() =>
      _signInWith(SocialProvider.google, 'Google sign-in failed.');

  Future<void> _signInWithApple() =>
      _signInWith(SocialProvider.apple, 'Apple sign-in failed.');

  Future<void> _signInWith(SocialProvider provider, String failure) async {
    if (_isAuthInProgress) {
      return;
    }
    setState(() {
      _isAuthInProgress = true;
      _socialAuthError = null;
    });

    try {
      await _socialSignIn.signIn(
        provider,
        googleClientId: widget.googleClientId,
      );
    } on SocialSignInCancelled {
      log('${provider.providerId} sign-in cancelled');
    } catch (e, stackTrace) {
      log(
        '${provider.providerId} sign-in failed',
        error: e,
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() => _socialAuthError = failure);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isAuthInProgress = false;
        });
      }
    }
  }

  String _mapEmailAuthException(
    FirebaseAuthException e, {
    required bool isRegisterMode,
  }) {
    switch (e.code) {
      case 'invalid-email':
        return 'Please enter a valid email address.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
      case 'invalid-login-credentials':
        return 'Incorrect email or password.';
      case 'too-many-requests':
        return 'Too many attempts. Please try again later.';
      case 'network-request-failed':
        return 'Network error. Check your connection and try again.';
      case 'operation-not-allowed':
        return isRegisterMode
            ? 'Email/password registration is not enabled.'
            : 'Email/password sign-in is not enabled.';
      case 'email-already-in-use':
        return 'An account already exists with this email.';
      case 'weak-password':
        return 'Password is too weak. Use at least 6 characters.';
      default:
        return isRegisterMode
            ? 'Could not create your account. Please try again.'
            : 'Could not sign in. Please try again.';
    }
  }

  String _mapPasswordResetException(FirebaseAuthException e) {
    switch (e.code) {
      case 'invalid-email':
        return 'Please enter a valid email address.';
      case 'user-not-found':
        return 'No account was found for that email address.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'operation-not-allowed':
        return 'Password reset is not enabled for this project.';
      case 'too-many-requests':
        return 'Too many attempts. Please try again later.';
      case 'network-request-failed':
        return 'Network error. Check your connection and try again.';
      default:
        return 'Failed to send password reset email.';
    }
  }

  /// Shows [message] as the email sign-in error, if the form is still shown.
  void _showEmailAuthError(String message) {
    if (!mounted) return;
    setState(() {
      _emailAuthError = message;
      _emailAuthInfo = null;
    });
  }

  Future<void> _signInOrRegisterWithEmail() async {
    if (_isAuthInProgress) {
      return;
    }
    final String email = _emailController.text.trim();
    final String password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      _showEmailAuthError('Email and password are required.');
      return;
    }

    setState(() {
      _isAuthInProgress = true;
      _emailAuthError = null;
      _emailAuthInfo = null;
    });

    try {
      if (_isRegisterMode) {
        await _auth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );
      } else {
        await _auth.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
      }
    } on FirebaseAuthException catch (e) {
      _showEmailAuthError(
        _mapEmailAuthException(e, isRegisterMode: _isRegisterMode),
      );
    } catch (e, stackTrace) {
      log(
        'Email authentication unexpected exception: $e',
        stackTrace: stackTrace,
      );
      _showEmailAuthError('Email authentication failed.');
    } finally {
      if (mounted) {
        setState(() {
          _isAuthInProgress = false;
        });
      }
    }
  }

  Future<void> _sendPasswordReset() async {
    if (_isAuthInProgress) {
      return;
    }
    final String email = _emailController.text.trim();
    if (email.isEmpty) {
      _showEmailAuthError('Enter your email below to reset password.');
      return;
    }

    setState(() {
      _isAuthInProgress = true;
      _emailAuthError = null;
      _emailAuthInfo = null;
    });

    try {
      await _auth.sendPasswordResetEmail(email: email);
      if (mounted) {
        setState(() {
          _emailAuthInfo = 'If an account exists for this email, a password reset link has been sent to your inbox.';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'If an account exists for this email, a password reset link has been sent to your inbox.',
            ),
          ),
        );
      }
    } on FirebaseAuthException catch (e) {
      log(
        'Password reset FirebaseAuthException: code=${e.code}, message=${e.message}',
      );
      _showEmailAuthError(_mapPasswordResetException(e));
    } catch (e, stackTrace) {
      log('Password reset unexpected exception: $e', stackTrace: stackTrace);
      _showEmailAuthError('Could not send password reset email.');
    } finally {
      if (mounted) {
        setState(() {
          _isAuthInProgress = false;
        });
      }
    }
  }

  /// Signs in, registers or sends the reset link, as the email mode says.
  void _submitEmail() => unawaited(
    _emailMode == EmailSignInMode.passwordReset
        ? _sendPasswordReset()
        : _signInOrRegisterWithEmail(),
  );

  /// Moves the email section to [mode], clearing what it last said.
  void _setEmailMode(EmailSignInMode mode) {
    setState(() {
      _emailMode = mode;
      _emailAuthError = null;
      _emailAuthInfo = null;
    });
  }

  /// Shows or hides the email section. Hiding it leaves a password reset.
  void _toggleEmailAuth() {
    setState(() {
      _isEmailAuthExpanded = !_isEmailAuthExpanded;
      _emailAuthError = null;
      _emailAuthInfo = null;
      if (_emailMode == EmailSignInMode.passwordReset) {
        _emailMode = EmailSignInMode.signIn;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final SignInColours colours = SignInColours.of(context);
    final String? socialAuthError = _socialAuthError;

    return FormContentWidth(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: AppIcon()),
                const SizedBox(height: 20),
                Text(
                  _isRegisterMode
                      ? 'Welcome to DAU Footy Tipping, please register with your Apple or Google account before signing in.'
                      : 'Welcome to DAU Footy Tipping. Sign in with your Apple or Google account to continue.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colours.body),
                ),
                const SizedBox(height: 16),
                SocialSignInButtons(
                  busy: _isAuthInProgress,
                  onGoogle: _signInWithGoogle,
                  onApple: _signInWithApple,
                ),
                if (socialAuthError != null)
                  SignInMessageCard.error(socialAuthError),
                const SizedBox(height: 12),
                ExpandableEmailSignIn(
                  expanded: _isEmailAuthExpanded,
                  onToggle: _isAuthInProgress ? null : _toggleEmailAuth,
                  linkStyle: colours.link,
                  section: EmailSignInSection(
                    mode: _emailMode,
                    colours: colours,
                    emailController: _emailController,
                    passwordController: _passwordController,
                    busy: _isAuthInProgress,
                    error: _emailAuthError,
                    info: _emailAuthInfo,
                    onSubmit: _submitEmail,
                    onModeChanged: _setEmailMode,
                  ),
                ),
                if (kIsWeb)
                  ViewStatsLink(
                    auth: _auth,
                    enabled: !_isAuthInProgress,
                    colour: colours.body,
                  ),
                SignInHelp(linkStyle: colours.link, colour: colours.footer),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
