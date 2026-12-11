import 'dart:developer';

import 'package:daufootytipping/pages/user_auth/auth_fade_route.dart';
import 'package:daufootytipping/pages/user_auth/user_auth.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_background.dart';
import 'package:daufootytipping/widgets/app_icon.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:flutter/material.dart';
import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:url_launcher/url_launcher.dart';

/// Opens the support site in the browser (a new tab on the web). Returns whether it
/// could be opened.
Future<bool> openSupportSite(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);

class LoginIssueScreen extends StatelessWidget {
  final String message;
  final bool displaySignOutButton;
  final Color msgColor;
  final VoidCallback? onRetry;

  /// Opens the support site. A parameter so a test does not launch a browser.
  final Future<bool> Function(Uri url) openUrl;

  /// The label of the button that opens the support site.
  static const String getHelpLabel = 'Get help';

  const LoginIssueScreen({
    super.key,
    required this.message,
    this.displaySignOutButton = true,
    this.msgColor = Colors.red,
    this.onRetry,
    this.openUrl = openSupportSite,
  });

  Future<void> _openSupport(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    bool opened;
    try {
      opened = await openUrl(Uri.parse(p.supportUrl));
    } on Object catch (error) {
      log('Opening the support page failed: $error');
      opened = false;
    }
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open the support page. Please visit ${p.supportUrl}',
          ),
        ),
      );
    }
  }

  /// Replaces this screen with the sign-in page, which signs the user out.
  void _signOut(BuildContext context) {
    Navigator.of(context).pushReplacement(
      authFadeRoute(
        (context) => const UserAuthPage(
          isUserLoggingOut: true,
          createLinkedTipper: false,
          googleClientId: '',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final retry = onRetry;
    return Scaffold(
      body: UserAuthBackground(
        child: FormContentWidth(
          // Scrolls, so the buttons stay reachable on a short screen or in landscape.
          child: SingleChildScrollView(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.start,
                children: [
                  const SizedBox(height: 50),
                  const Padding(padding: EdgeInsets.all(20), child: AppIcon()),
                  const SizedBox(height: 20),
                  _MessageCard(message: message, color: msgColor),
                  const SizedBox(height: 20),
                  if (retry != null)
                    _FixedWidthButton(
                      icon: Icons.refresh,
                      label: 'Retry',
                      onPressed: retry,
                    ),
                  if (retry != null && displaySignOutButton)
                    const SizedBox(height: 12),
                  if (displaySignOutButton)
                    _FixedWidthButton(
                      icon: Icons.logout,
                      label: 'Sign Out',
                      onPressed: () => _signOut(context),
                    ),
                  if (retry != null || displaySignOutButton)
                    const SizedBox(height: 12),
                  _GetHelpButton(onPressed: () => _openSupport(context)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The message, in white on a card of [color].
class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.message, required this.color});

  final String message;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 300,
      child: Center(
        child: Card(
          color: color,
          child: Padding(
            padding: const EdgeInsets.all(8.0),
            child: Text(
              message,
              style: const TextStyle(color: Colors.white),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}

/// An outlined button 150 wide, with an icon before its label.
class _FixedWidthButton extends StatelessWidget {
  const _FixedWidthButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 150,
      child: OutlinedButton(
        onPressed: onPressed,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [Icon(icon), Text(label)],
        ),
      ),
    );
  }
}

/// The button that opens the support site: at least 150 wide, growing to fit
/// its label.
class _GetHelpButton extends StatelessWidget {
  const _GetHelpButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 150),
      child: OutlinedButton(
        onPressed: onPressed,
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.help_outline),
            SizedBox(width: 4),
            Text(LoginIssueScreen.getHelpLabel),
          ],
        ),
      ),
    );
  }
}
