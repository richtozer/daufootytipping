import 'package:daufootytipping/pages/user_auth/user_auth_sign_in_parts.dart';
import 'package:flutter/material.dart';

/// What the email section of the sign-in page is for.
enum EmailSignInMode {
  /// Signing in to an existing account.
  signIn,

  /// Creating an account.
  register,

  /// Asking for a password reset link.
  passwordReset,
}

/// A link that shows or hides the email section, which fades in below it.
class ExpandableEmailSignIn extends StatelessWidget {
  /// The link, with [section] shown below it when [expanded].
  const ExpandableEmailSignIn({
    super.key,
    required this.expanded,
    required this.onToggle,
    required this.linkStyle,
    required this.section,
  });

  /// Whether the section is shown.
  final bool expanded;

  /// Shows or hides the section, or null while a sign-in is in progress.
  final VoidCallback? onToggle;

  /// The link's style.
  final TextStyle linkStyle;

  /// The email section.
  final Widget section;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextButton(
        onPressed: onToggle,
        child: Text(
          expanded ? 'Hide email sign-in options' : "Don't have an Apple or Google account? Tap here to sign in with email.",
          textAlign: TextAlign.center,
          style: linkStyle,
        ),
      ),
      AnimatedCrossFade(
        duration: const Duration(milliseconds: 200),
        crossFadeState: expanded
            ? CrossFadeState.showSecond
            : CrossFadeState.showFirst,
        firstChild: const SizedBox.shrink(),
        secondChild: section,
      ),
    ],
  );
}

/// Email and password sign-in, registration and password reset, offered to
/// those without an Apple or Google account.
class EmailSignInSection extends StatelessWidget {
  /// The section in [mode], with its fields and the links between modes.
  const EmailSignInSection({
    super.key,
    required this.mode,
    required this.colours,
    required this.emailController,
    required this.passwordController,
    required this.busy,
    required this.error,
    required this.info,
    required this.onSubmit,
    required this.onModeChanged,
  });

  /// What the section is for.
  final EmailSignInMode mode;

  /// The page's colours.
  final SignInColours colours;

  /// The email typed.
  final TextEditingController emailController;

  /// The password typed.
  final TextEditingController passwordController;

  /// Whether a sign-in is in progress, which holds the buttons and links.
  final bool busy;

  /// What went wrong, if anything.
  final String? error;

  /// News, such as a reset link sent.
  final String? info;

  /// Signs in, registers or sends the reset link, as [mode] says. It does
  /// nothing while a sign-in is in progress, which it checks itself: [busy]
  /// is as of the last frame.
  final VoidCallback onSubmit;

  /// Switches to another mode.
  final ValueChanged<EmailSignInMode> onModeChanged;

  bool get _isReset => mode == EmailSignInMode.passwordReset;

  String get _description => switch (mode) {
    EmailSignInMode.register =>
      'Optionally, you can register with your email and password.',
    EmailSignInMode.passwordReset =>
      'Enter your email below and tap Reset to request a password reset link.',
    EmailSignInMode.signIn =>
      'Optionally, you can sign in with your email and password.',
  };

  String get _submitLabel => switch (mode) {
    EmailSignInMode.register => 'Register',
    EmailSignInMode.passwordReset => 'Reset',
    EmailSignInMode.signIn => 'Sign In',
  };

  @override
  Widget build(BuildContext context) {
    final String? error = this.error;
    final String? info = this.info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _description,
          textAlign: TextAlign.center,
          style: TextStyle(color: colours.body),
        ),
        const SizedBox(height: 12),
        _EmailSignInFields(
          emailController: emailController,
          passwordController: passwordController,
          colours: colours,
          isReset: _isReset,
          onSubmit: onSubmit,
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: _SubmitButton(
            label: _submitLabel,
            onPressed: busy ? null : onSubmit,
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: SignInMessageCard.error(error),
          ),
        if (info != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: SignInMessageCard.info(info),
          ),
        _ModeLinks(
          mode: mode,
          colours: colours,
          onModeChanged: busy ? null : onModeChanged,
        ),
      ],
    );
  }
}

/// The section's Sign In, Register or Reset button.
class _SubmitButton extends StatelessWidget {
  const _SubmitButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return ElevatedButton(
      style: ElevatedButton.styleFrom(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        minimumSize: const Size(0, 38),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

/// Leaves the password reset for signing in.
class _BackToSignInLink extends StatelessWidget {
  const _BackToSignInLink({required this.colour, required this.onTap});

  final Color colour;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        onTap: onTap,
        child: Text(
          'Back to sign in',
          style: TextStyle(
            fontSize: 13,
            color: colour,
            decoration: TextDecoration.underline,
          ),
        ),
      ),
    ),
  );
}

/// The email field, and the password field unless this is a reset.
class _EmailSignInFields extends StatelessWidget {
  const _EmailSignInFields({
    required this.emailController,
    required this.passwordController,
    required this.colours,
    required this.isReset,
    required this.onSubmit,
  });

  final TextEditingController emailController;
  final TextEditingController passwordController;
  final SignInColours colours;
  final bool isReset;

  /// Submits the section.
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final TextStyle inputStyle = TextStyle(color: colours.inputText);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: emailController,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.none,
          autofillHints: const <String>[
            AutofillHints.email,
            AutofillHints.username,
          ],
          textInputAction: isReset
              ? TextInputAction.done
              : TextInputAction.next,
          // Next moves on to the password by itself.
          onSubmitted: (_) {
            if (isReset) onSubmit();
          },
          style: inputStyle,
          cursorColor: colours.primary,
          decoration: colours.inputDecoration('Email'),
        ),
        if (!isReset) ...[
          const SizedBox(height: 10),
          TextField(
            controller: passwordController,
            obscureText: true,
            autofillHints: const <String>[AutofillHints.password],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => onSubmit(),
            style: inputStyle,
            cursorColor: colours.primary,
            decoration: colours.inputDecoration('Password'),
          ),
        ],
      ],
    );
  }
}

/// The links between modes: Forgot password, Back to sign in, and between
/// registering and signing in.
class _ModeLinks extends StatelessWidget {
  const _ModeLinks({
    required this.mode,
    required this.colours,
    required this.onModeChanged,
  });

  final EmailSignInMode mode;
  final SignInColours colours;

  /// Switches mode, or null while a sign-in is in progress.
  final ValueChanged<EmailSignInMode>? onModeChanged;

  /// Switches to [target], or null while a sign-in is in progress.
  VoidCallback? _to(EmailSignInMode target) {
    final onModeChanged = this.onModeChanged;
    return onModeChanged == null ? null : () => onModeChanged(target);
  }

  @override
  Widget build(BuildContext context) {
    final bool isRegister = mode == EmailSignInMode.register;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (mode == EmailSignInMode.signIn)
          TextButton(
            onPressed: _to(EmailSignInMode.passwordReset),
            child: Text('Forgot password?', style: colours.link),
          ),
        if (mode == EmailSignInMode.passwordReset)
          _BackToSignInLink(
            colour: colours.body,
            onTap: _to(EmailSignInMode.signIn),
          ),
        TextButton(
          onPressed: _to(
            isRegister ? EmailSignInMode.signIn : EmailSignInMode.register,
          ),
          child: Text(
            isRegister
                ? 'Already have an account? Sign in'
                : 'Need an email account? Register',
            style: colours.link,
          ),
        ),
      ],
    );
  }
}
