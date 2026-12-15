import 'dart:developer';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

/// The sign-in page's colours, which differ in dark mode so the fields stand
/// out against the page.
class SignInColours {
  const SignInColours._({
    required this.body,
    required this.footer,
    required this.inputText,
    required this.inputLabel,
    required this.inputBorder,
    required this.inputFill,
    required this.primary,
  });

  /// The colours for [context]'s theme and the platform's brightness.
  factory SignInColours.of(BuildContext context) {
    final bool isDarkMode =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return SignInColours._(
      body: colorScheme.onSurface,
      footer: colorScheme.onSurface.withValues(alpha: 0.82),
      inputText: isDarkMode ? Colors.white : colorScheme.onSurface,
      inputLabel: isDarkMode
          ? Colors.white.withValues(alpha: 0.9)
          : colorScheme.onSurface.withValues(alpha: 0.76),
      inputBorder: isDarkMode
          ? Colors.white.withValues(alpha: 0.55)
          : colorScheme.outline.withValues(alpha: 0.72),
      inputFill: isDarkMode ? const Color(0xFF1E2A1F) : colorScheme.surface,
      primary: colorScheme.primary,
    );
  }

  /// The page's text.
  final Color body;

  /// The help text at the foot of the page.
  final Color footer;

  /// The text typed into a field.
  final Color inputText;

  /// A field's hint.
  final Color inputLabel;

  /// A field's border when it is not focused.
  final Color inputBorder;

  /// A field's background.
  final Color inputFill;

  /// A focused field's border, and the cursor.
  final Color primary;

  /// Underlined, for the page's text links.
  TextStyle get link => TextStyle(color: body, decoration: .underline);

  /// The decoration of a field hinting [hint].
  InputDecoration inputDecoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(color: inputLabel),
    filled: true,
    fillColor: inputFill,
    border: const OutlineInputBorder(),
    enabledBorder: OutlineInputBorder(
      borderSide: BorderSide(color: inputBorder),
    ),
    focusedBorder: OutlineInputBorder(
      borderSide: BorderSide(color: primary, width: 2),
    ),
  );
}

/// [child], dimmed and ignoring taps while a sign-in is in progress.
class SignInBusyDimmed extends StatelessWidget {
  /// Dims [child] when [busy].
  const SignInBusyDimmed({super.key, required this.busy, required this.child});

  /// Whether a sign-in is in progress.
  final bool busy;

  /// The button dimmed.
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      busy ? Opacity(opacity: 0.6, child: IgnorePointer(child: child)) : child;
}

/// Google's sign-in button, drawn to Google's guidelines.
class GoogleSignInButton extends StatelessWidget {
  /// The button, calling [onPressed].
  const GoogleSignInButton({super.key, required this.onPressed});

  /// Signs in with Google.
  final VoidCallback onPressed;

  static const double _height = 56;
  static const double _fontSize = _height * 0.43;
  static const double _iconSlotWidth = _height * (28 / 44);
  static const Color _grey = Color(0xFF5F6368);

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _height,
    child: ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: _grey,
        elevation: 3,
        shadowColor: Colors.black26,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFDADCE0)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: _iconSlotWidth,
            child: Center(
              child: Image.asset(
                'assets/google_logo.png',
                width: _fontSize,
                height: _fontSize,
                filterQuality: FilterQuality.high,
                // The button's text names Google; the logo is decoration.
                excludeFromSemantics: true,
                errorBuilder: (context, error, stackTrace) =>
                    const _GoogleLetter(),
              ),
            ),
          ),
          const Expanded(
            child: Text(
              'Sign in with Google',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: _fontSize,
                fontWeight: .w500,
                color: _grey,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: _iconSlotWidth),
        ],
      ),
    ),
  );
}

/// A blue G, standing in for Google's logo if it fails to load.
class _GoogleLetter extends StatelessWidget {
  const _GoogleLetter();

  @override
  Widget build(BuildContext context) => const CircleAvatar(
    radius: GoogleSignInButton._fontSize / 2,
    backgroundColor: Colors.white,
    child: Text(
      'G',
      style: TextStyle(
        fontSize: GoogleSignInButton._fontSize * 0.75,
        fontWeight: .w700,
        color: Color(0xFF4285F4),
      ),
    ),
  );
}

/// Apple's sign-in button, the height of Google's.
class AppleSignInButton extends StatelessWidget {
  /// The button, calling [onPressed].
  const AppleSignInButton({super.key, required this.onPressed});

  /// Signs in with Apple.
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 56,
    child: SignInWithAppleButton(
      onPressed: onPressed,
      text: 'Sign in with Apple',
      style: SignInWithAppleButtonStyle.black,
      iconAlignment: SignInWithAppleIconAlignment.left,
      borderRadius: const BorderRadius.all(Radius.circular(14)),
      height: 56,
    ),
  );
}

/// The Apple and Google buttons: Apple first on iOS, Google first elsewhere,
/// and no Apple where it is not offered.
class SocialSignInButtons extends StatelessWidget {
  /// The buttons, dimmed while [busy].
  const SocialSignInButtons({
    super.key,
    required this.busy,
    required this.onGoogle,
    required this.onApple,
  });

  /// Whether a sign-in is in progress.
  final bool busy;

  /// Signs in with Google.
  final VoidCallback onGoogle;

  /// Signs in with Apple.
  final VoidCallback onApple;

  static bool get _supportsApple =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.android;

  @override
  Widget build(BuildContext context) {
    final Widget google = SignInBusyDimmed(
      busy: busy,
      child: GoogleSignInButton(onPressed: onGoogle),
    );
    if (!_supportsApple) return google;
    final Widget apple = SignInBusyDimmed(
      busy: busy,
      child: AppleSignInButton(onPressed: onApple),
    );
    final bool appleFirst = defaultTargetPlatform == TargetPlatform.iOS;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [appleFirst ? apple : google, appleFirst ? google : apple],
    );
  }
}

/// A sign-in error, in red, or a piece of news, in blue.
class SignInMessageCard extends StatelessWidget {
  /// An error saying [message].
  const SignInMessageCard.error(this.message, {super.key}) : isError = true;

  /// News saying [message].
  const SignInMessageCard.info(this.message, {super.key}) : isError = false;

  /// What to say.
  final String message;

  /// Whether it is an error rather than news.
  final bool isError;

  @override
  Widget build(BuildContext context) => Card(
    color: isError ? Colors.red.shade100 : const Color(0xFFE8F0FE),
    child: Padding(
      padding: const EdgeInsets.all(10.0),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: isError ? Colors.red.shade900 : const Color(0xFF1A73E8),
        ),
      ),
    ),
  );
}

/// On the web, a way in to the stats without an account: an anonymous
/// sign-in.
class ViewStatsLink extends StatelessWidget {
  /// The link, signing in to [auth] unless [enabled] is false.
  const ViewStatsLink({
    super.key,
    required this.auth,
    required this.enabled,
    required this.colour,
  });

  /// Where to sign in.
  final FirebaseAuth auth;

  /// Whether the link can be tapped; not while a sign-in is in progress.
  final bool enabled;

  /// The link's colour.
  final Color colour;

  Future<void> _signInAnonymously(BuildContext context) async {
    try {
      await auth.signInAnonymously();
      log('Signed in anonymously via text link');
    } catch (e) {
      log('Error signing in anonymously via text link: $e');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Anonymous sign-in failed: ${e.toString()}')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8.0),
    child: TextButton(
      onPressed: enabled ? () => _signInAnonymously(context) : null,
      child: Text(
        'Tap here to view Stats',
        style: TextStyle(decoration: .underline, color: colour),
      ),
    ),
  );
}

/// A link that opens where to go for help signing in, and the app's
/// version.
class SignInHelp extends StatefulWidget {
  /// The link, in [linkStyle], opening help in [colour].
  const SignInHelp({super.key, required this.linkStyle, required this.colour});

  /// The link's style.
  final TextStyle linkStyle;

  /// The help text's colour.
  final Color colour;

  @override
  State<SignInHelp> createState() => _SignInHelpState();
}

class _SignInHelpState extends State<SignInHelp> {
  bool _isExpanded = false;
  // Read once, when the help is first opened, not on every rebuild.
  late final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextButton(
        onPressed: () => setState(() => _isExpanded = !_isExpanded),
        child: Text('Need help? Tap here.', style: widget.linkStyle),
      ),
      if (_isExpanded)
        FutureBuilder<PackageInfo>(
          future: _packageInfo,
          builder: (context, snapshot) => Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _helpText(snapshot),
              style: TextStyle(color: widget.colour),
              textAlign: TextAlign.center,
            ),
          ),
        ),
    ],
  );
}

/// The help, once the app's version is read, or Loading until then.
String _helpText(AsyncSnapshot<PackageInfo> snapshot) {
  if (snapshot.connectionState == ConnectionState.waiting) return 'Loading...';
  final String version = snapshot.hasError
      ? 'Unknown'
      : '${snapshot.requireData.version} '
            '(Build ${snapshot.requireData.buildNumber})';
  return 'If you\'re having trouble signing in, visit this site: '
      '${p.supportUrl}\nApp Version: $version';
}
