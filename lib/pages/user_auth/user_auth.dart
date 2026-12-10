import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/pages/user_auth/user_auth_alias_dialog.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_link_phase_view.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_login_issue_screen.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_sign_in_form.dart';
import 'package:daufootytipping/pages/user_auth/app_loading_screen.dart';
import 'package:daufootytipping/pages/user_auth/app_root_navigator.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_background.dart';
import 'package:daufootytipping/services/firebase_messaging_service.dart';
import 'package:daufootytipping/services/linked_tipper_resolver.dart';
import 'package:daufootytipping/services/tipper_link_service.dart';
import 'package:daufootytipping/services/app_badge_service.dart';
import 'package:daufootytipping/services/startup_profiling.dart';
import 'package:daufootytipping/view_models/sign_in_link_controller.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

class UserAuthPage extends StatefulWidget {
  final bool isUserLoggingOut;
  final bool createLinkedTipper;
  final String googleClientId;

  const UserAuthPage({
    super.key,
    this.isUserLoggingOut = false,
    required this.createLinkedTipper,
    required this.googleClientId,
  });

  @override
  UserAuthPageState createState() => UserAuthPageState();
}

class UserAuthPageState extends State<UserAuthPage> {
  bool _isExitActionStarted = false;
  String? _exitActionError;
  SignInLinkController? _linkController;
  // One stream for the page, so a rebuild does not subscribe afresh.
  late final Stream<User?> _authStateChanges = FirebaseAuth.instance
      .authStateChanges();
  String? _authFlowUid;
  bool _newTipperDialogShown = false;

  @override
  void dispose() {
    _linkController?.dispose();
    super.dispose();
  }

  Future<void> signOut() async {
    if (!kIsWeb && di.isRegistered<FirebaseMessagingService>()) {
      await di<FirebaseMessagingService>().unregisterCurrentTokenIfPossible();
      await AppBadgeService().setCount(0);
    }
    await _forgetKeptTipper();
    await FirebaseAuth.instance.signOut();
  }

  /// Forgets the tipper kept on the device. Done when the user signs out or deletes
  /// their account, **not** whenever no user is seen: on the web Firebase Auth reports
  /// no user for a moment at every start-up, before the saved session is restored,
  /// and clearing it then meant the kept tipper was never used there. The kept tipper
  /// is keyed to its account and confirmed against the server on each start, so one
  /// left behind by any other route is never used for the wrong account.
  Future<void> _forgetKeptTipper() async {
    if (di.isRegistered<TipperLinkService>()) {
      await di<TipperLinkService>().forget();
    }
  }

  void _resetAuthFlowFutures() {
    _linkController?.dispose();
    _linkController = null;
    _authFlowUid = null;
    _newTipperDialogShown = false;
  }

  /// Starts linking the signed-in account to its tipper, once per account, after the
  /// account has passed the email check. The decisions are the controller's (see
  /// [SignInLinkController]); the page only draws its phase.
  /// The provider the user signed in with, for the analytics login event.
  String _loginMethod(User user) => user.providerData.isNotEmpty
      ? user.providerData[0].providerId
      : 'unknown';

  SignInLinkController _ensureLinkControllerForUser(User user) {
    if (_authFlowUid != user.uid) {
      _linkController?.dispose();
      _linkController = null;
      _newTipperDialogShown = false;
      _authFlowUid = user.uid;
      StartupProfiling.instant(
        'startup.auth_state_authenticated',
        arguments: <String, Object?>{'isAnonymous': user.isAnonymous},
      );
    }
    if (_linkController case final controller?) {
      return controller;
    }
    final account = LinkAccount(
      uid: user.uid,
      isAnonymous: user.isAnonymous,
      photoUrl: user.photoURL,
    );
    final controller = SignInLinkController(
      service: di<TipperLinkService>(),
      adoptTipper: (tipper) =>
          di<TippersViewModel>().setAuthenticatedTipper(tipper),
      syncPhoto: (photoUrl) => di<TippersViewModel>().updateOwnPhoto(photoUrl),
      canCreateTippers: widget.createLinkedTipper,
    );
    _linkController = controller;
    unawaited(
      StartupProfiling.trackAsync(
        'startup.link_user_to_tipper',
        () => controller.start(account),
        arguments: <String, Object?>{'isAnonymous': user.isAnonymous},
      ),
    );
    return controller;
  }

  void _navigateToAppRoot() {
    if (!mounted) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      di<AppRootNavigator>().returnToRoot();
    });
  }

  Future<void> _startExitActionIfNeeded() async {
    if (_isExitActionStarted) {
      return;
    }
    _isExitActionStarted = true;

    if (widget.isUserLoggingOut) {
      try {
        await signOut();
        log('UserAuthPage - user signed out');
        _navigateToAppRoot();
      } catch (e) {
        log('UserAuthPage - sign out failed: $e');
        if (mounted) {
          setState(() {
            _exitActionError = 'Sign out failed. Please try again.';
          });
        }
      }
      return;
    }
  }

  void _initializeFirebaseMessagingService() {
    if (!kIsWeb) {
      if (!di.isRegistered<FirebaseMessagingService>()) {
        di.registerLazySingleton<FirebaseMessagingService>(
          () => FirebaseMessagingService(),
        );
      }
      unawaited(di<FirebaseMessagingService>().initializeFirebaseMessaging());
    }
  }

  /// Asks a new account for its alias, once per account, after this frame.
  void _askForAliasOnce(BuildContext context) {
    if (_newTipperDialogShown) return;
    _newTipperDialogShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _showEditNameDialog(context);
      }
    });
  }

  void _showEditNameDialog(BuildContext context) {
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible:
            false, // Prevent dismissing the dialog without saving
        builder: (_) => NewTipperAliasDialog(
          // Read when Save is tapped: sign-in may have ended since.
          submitAlias: (alias) =>
              (_linkController ?? (throw StateError('Sign-in has ended.')))
                  .submitAlias(alias),
          aliasError: () => _linkController?.aliasError,
          onCancel: signOut,
        ),
      ),
    );
  }

  /// Sends a verification email to an account that signed in with an
  /// unverified email address, and says whether it did.
  bool _sentEmailVerification(User user) {
    if (user.emailVerified || user.isAnonymous) return false;
    unawaited(user.sendEmailVerification());
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isUserLoggingOut) {
      // While signing out, a spinner, or why it failed.
      unawaited(_startExitActionIfNeeded());
      final error = _exitActionError;
      if (error == null) return const AppLoadingScreen();
      return LoginIssueScreen(message: error, displaySignOutButton: false);
    }

    return Scaffold(
      body: UserAuthBackground(
        child: StreamBuilder<User?>(
          stream: _authStateChanges,
          initialData: FirebaseAuth.instance.currentUser,
          builder: (context, authSnapshot) {
            final User? authenticatedFirebaseUser =
                authSnapshot.data ?? FirebaseAuth.instance.currentUser;
            if (authenticatedFirebaseUser == null) {
              _resetAuthFlowFutures();
            } else {
              _initializeFirebaseMessagingService();
            }

            if (authenticatedFirebaseUser == null &&
                authSnapshot.connectionState == ConnectionState.waiting) {
              return const AppLoadingScreen();
            }
            if (!authSnapshot.hasData) {
              return UserAuthSignInForm(googleClientId: widget.googleClientId);
            }

            if (authenticatedFirebaseUser == null) {
              return const LoginIssueScreen(
                message: 'No user context found. Please try signing in again.',
              );
            }

            if (_sentEmailVerification(authenticatedFirebaseUser)) {
              return const LoginIssueScreen(
                message: 'Your email is not verified. Please check your inbox or junk/spam and verify your email first. Then try log in again',
                msgColor: Colors.green,
              );
            }

            unawaited(
              FirebaseAnalytics.instance.logLogin(
                loginMethod: _loginMethod(authenticatedFirebaseUser),
              ),
            );

            return UserAuthLinkPhaseView(
              controller: _ensureLinkControllerForUser(
                authenticatedFirebaseUser,
              ),
              onNeedsAlias: _askForAliasOnce,
            );
          },
        ),
      ),
    );
  }
}
