import 'package:daufootytipping/pages/user_auth/app_loading_screen.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_login_issue_screen.dart';
import 'package:daufootytipping/pages/user_home/user_home.dart';
import 'package:daufootytipping/view_models/sign_in_link_controller.dart';
import 'package:flutter/material.dart';

/// Draws where linking the signed-in account to its tipper has got to, and
/// redraws as the controller moves on.
class UserAuthLinkPhaseView extends StatelessWidget {
  const UserAuthLinkPhaseView({
    super.key,
    required this.controller,
    required this.onNeedsAlias,
  });

  final SignInLinkController controller;

  /// Called on each build while a new account needs an alias, with this
  /// view's context; the caller asks for the alias once.
  final void Function(BuildContext context) onNeedsAlias;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        switch (controller.phase) {
          case LinkPhase.resolving:
            return const AppLoadingScreen();
          case LinkPhase.ready:
            return const HomePage();
          case LinkPhase.needsAlias:
            onNeedsAlias(context);
            return Container();
          case LinkPhase.unavailable:
            return LoginIssueScreen(
              message:
                  controller.message ??
                  'Could not sign you in right now. Please try again.',
              onRetry: controller.retry,
            );
          case LinkPhase.refused:
            return LoginIssueScreen(
              message: controller.message ?? 'Something went wrong signing you in. Please try again. If it keeps happening, tap Get help.',
            );
        }
      },
    );
  }
}
