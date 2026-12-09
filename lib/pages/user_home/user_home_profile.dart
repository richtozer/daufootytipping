import 'dart:async';

import 'package:collection/collection.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/user_home/user_home_profile_faq.dart';
import 'package:daufootytipping/pages/user_home/user_home_profile_help.dart';
import 'package:daufootytipping/services/package_info_service.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/pages/user_auth/auth_fade_route.dart';
import 'package:daufootytipping/pages/user_auth/user_auth.dart';
import 'package:daufootytipping/pages/user_home/user_home_avatar.dart';
import 'package:daufootytipping/pages/user_home/user_home_profile_adminfunctions.dart';
import 'package:daufootytipping/pages/user_home/user_home_profile_alias_dialog.dart';
import 'package:daufootytipping/pages/user_home/user_home_profile_delete_dialog.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_bottom_aligned_scroll.dart';
import 'package:daufootytipping/widgets/app_panel_card.dart';
import 'package:daufootytipping/widgets/connection_loss_profile_card.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:watch_it/watch_it.dart';
import 'package:daufootytipping/constants/paths.dart' as p;

/// The signed-in tipper's page: who they are, signing out, the comp shown,
/// help, and the app's version.
class Profile extends StatelessWidget {
  const Profile({super.key});

  static final Future<PackageInfo> _packageInfoFuture =
      di<PackageInfoService>().packageInfo;

  @override
  Widget build(BuildContext context) {
    final tippersViewModel = di<TippersViewModel>();
    final dauCompsViewModel = di<DAUCompsViewModel>();
    // A short display with the admin panel open runs past the bottom, so the
    // page scrolls rather than overflowing.
    // Bottom aligned so the content stays within thumb reach, and still
    // scrollable where a short display cannot fit it. A plain scroll view
    // leaves the column unbounded, which ignores the alignment.
    return AppBottomAlignedScroll(
      // The same readable width as the Stats page. The cards inside fill it,
      // so no panel is narrower than the one around it.
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kFormContentWidth),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListenableBuilder(
              listenable: Listenable.merge([
                tippersViewModel,
                dauCompsViewModel,
              ]),
              builder: (context, _) {
                final tipper = _profileTipper(tippersViewModel);
                if (tipper == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                return _AliasPrompt(
                  tipper: tipper,
                  child: _ProfileCards(
                    tipper: tipper,
                    dauCompsViewModel: dauCompsViewModel,
                    packageInfo: _packageInfoFuture,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  /// The signed-in tipper, as the tippers list has them.
  ///
  /// The tippers list is always fresh from the Firebase stream, with the name,
  /// photo and paid competitions, but it carries none of the signed-in
  /// tipper's login, role or anonymous flag: those come from the link, so take
  /// them from there.
  static Tipper? _profileTipper(TippersViewModel tippersViewModel) {
    final authenticatedTipper = tippersViewModel.authenticatedTipper;
    if (authenticatedTipper == null) return null;
    final listCopy = tippersViewModel.tippers.firstWhereOrNull(
      (t) => t.dbkey == authenticatedTipper.dbkey,
    );
    return listCopy == null
        ? authenticatedTipper
        : listCopy.withIdentityOf(authenticatedTipper);
  }
}

/// Asks a tipper with no name for an alias, and asks again only when the
/// signed-in tipper record changes. Asking on every rebuild stacked a dialog
/// for each, and asking again once one closed could reopen it before the saved
/// name arrived. The dialog closes only once the alias is saved.
class _AliasPrompt extends StatefulWidget {
  const _AliasPrompt({required this.tipper, required this.child});

  final Tipper tipper;
  final Widget child;

  @override
  State<_AliasPrompt> createState() => _AliasPromptState();
}

class _AliasPromptState extends State<_AliasPrompt> {
  /// The tipper record last asked, once one has been.
  ({String? tipperKey})? _asked;

  @override
  Widget build(BuildContext context) {
    final tipper = widget.tipper;
    final asked = _asked;
    final askedThisTipper = asked != null && asked.tipperKey == tipper.dbkey;
    if (tipper.name.isEmpty && !askedThisTipper) {
      _asked = (tipperKey: tipper.dbkey);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(showEditAliasDialog(context, tipper));
      });
    }
    return widget.child;
  }
}

/// The page's header and cards for [tipper].
class _ProfileCards extends StatelessWidget {
  const _ProfileCards({
    required this.tipper,
    required this.dauCompsViewModel,
    required this.packageInfo,
  });

  final Tipper tipper;
  final DAUCompsViewModel dauCompsViewModel;
  final Future<PackageInfo> packageInfo;

  @override
  Widget build(BuildContext context) {
    return Column(
      // The header and the card fill the page's width.
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProfileHeader(tipper: tipper),
        // Two cards sitting directly on the backdrop: the admin functions, for
        // admins, and everything else.
        if (tipper.tipperRole == TipperRole.admin) const AdminFunctionsWidget(),
        AppPanelCard(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                _CompPicker(
                  dauCompsViewModel: dauCompsViewModel,
                  comps: _compsForDropdown(tipper, dauCompsViewModel),
                ),
              ],
            ),
          ),
        ),
        _HelpCard(packageInfo: packageInfo),
        // Last, nearest the thumb. It builds nothing until the connection has
        // been lost for a while, and cannot be dismissed.
        const ConnectionLossProfileCard(),
      ],
    );
  }

  /// The comps [tipper] paid for, and the active comp, newest first.
  static List<DAUComp> _compsForDropdown(
    Tipper tipper,
    DAUCompsViewModel dauCompsViewModel,
  ) {
    final comps = [...tipper.compsPaidFor];
    final activeDAUComp = dauCompsViewModel.activeDAUComp;
    if (activeDAUComp != null && !comps.contains(activeDAUComp)) {
      comps.add(activeDAUComp);
    }
    comps.sort((a, b) => b.name.compareTo(a.name));
    return comps;
  }
}

/// The tipper's avatar, name and login, with Edit and Sign Out.
class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.tipper});

  final Tipper tipper;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Padding(
          padding: const EdgeInsets.all(5.0),
          child: _ProfileAvatar(tipper: tipper),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(5.0),
            child: Column(
              children: [
                _NameRow(tipper: tipper),
                _LoginRow(logon: tipper.logon),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The style of the header's two small buttons.
final ButtonStyle _headerButtonStyle = ElevatedButton.styleFrom(
  padding: const EdgeInsets.all(5),
  minimumSize: Size(50, 30),
);

/// The tipper's alias, and Edit, which a guest cannot use.
class _NameRow extends StatelessWidget {
  const _NameRow({required this.tipper});

  final Tipper tipper;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            (tipper.name),
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              letterSpacing: 5,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        ElevatedButton(
          style: _headerButtonStyle,
          onPressed: tipper.isAnonymous
              ? null
              : () => unawaited(showEditAliasDialog(context, tipper)),
          child: const Text('Edit', textAlign: TextAlign.center),
        ),
      ],
    );
  }
}

/// The login the tipper signed in with, and Sign Out.
class _LoginRow extends StatelessWidget {
  const _LoginRow({required this.logon});

  final String? logon;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(size: 20, Icons.login, color: Colors.black54),
        Expanded(
          child: Text(
            logon ?? '',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16),
          ),
        ),
        ElevatedButton(
          style: _headerButtonStyle,
          child: const Text('Sign Out', textAlign: TextAlign.center),
          onPressed: () {
            Navigator.of(context).pushReplacement(
              authFadeRoute(
                (context) => const UserAuthPage(
                  isUserLoggingOut: true,
                  createLinkedTipper: false,
                  googleClientId: '',
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// The tipper's picture, which flies to the same picture on other pages.
class _ProfileAvatar extends StatelessWidget {
  const _ProfileAvatar({required this.tipper});

  final Tipper tipper;

  @override
  Widget build(BuildContext context) {
    return Hero(
      tag: tipper.dbkey ?? 'anonymous-avatar',
      child: circleAvatarWithFallback(
        imageUrl: tipper.photoURL,
        text: tipper.name,
        radius: 40,
      ),
    );
  }
}

/// Picks the comp the app shows, from [comps]. Says so when there is no active
/// comp.
class _CompPicker extends StatelessWidget {
  const _CompPicker({required this.dauCompsViewModel, required this.comps});

  final DAUCompsViewModel dauCompsViewModel;
  final List<DAUComp> comps;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleMedium;
    if (dauCompsViewModel.activeDAUComp == null) {
      return Padding(
        padding: const EdgeInsets.all(8.0),
        child: Text(
          'There are no active competitions. Contact support: ${p.supportUrl}.',
          textAlign: TextAlign.center,
          style: style,
        ),
      );
    }
    return Column(
      children: [
        Text(
          'Tipper in a previous year? Select it below to revisit your tips and stats: ',
          textAlign: TextAlign.center,
          style: style,
        ),
        DropdownButton<DAUComp>(
          value: dauCompsViewModel.selectedDAUComp,
          icon: const Icon(Icons.arrow_downward),
          onChanged: (DAUComp? newValue) {
            if (newValue == null) return;
            unawaited(
              dauCompsViewModel.changeDisplayedDAUComp(newValue, false),
            );
          },
          items: [
            for (final comp in comps)
              DropdownMenuItem<DAUComp>(value: comp, child: Text(comp.name)),
          ],
        ),
      ],
    );
  }
}

/// Help, the FAQ, deleting the account, and the app's version.
class _HelpCard extends StatelessWidget {
  const _HelpCard({required this.packageInfo});

  final Future<PackageInfo> packageInfo;

  @override
  Widget build(BuildContext context) {
    return AppPanelCard(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            // Inline where there is width, stacked where not.
            Wrap(
              alignment: WrapAlignment.center,
              runAlignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                helpButton(),
                faqButton(),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.delete),
                      Text(
                        'Delete\nAccount',
                        textScaler: TextScaler.linear(0.75),
                      ),
                    ],
                  ),
                  onPressed: () => showDeleteAccountDialog(context),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [_AppVersion(packageInfo: packageInfo)],
            ),
          ],
        ),
      ),
    );
  }
}

/// The app's version and build, once known.
class _AppVersion extends StatelessWidget {
  const _AppVersion({required this.packageInfo});

  final Future<PackageInfo> packageInfo;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PackageInfo>(
      future: packageInfo,
      builder: (context, snapshot) {
        final Text text;
        if (snapshot.connectionState == ConnectionState.waiting) {
          text = const Text('Loading...', style: TextStyle(color: Colors.grey));
        } else if (snapshot.hasError) {
          text = const Text(
            'App Version: Unknown',
            style: TextStyle(color: Colors.grey),
          );
        } else {
          final info = snapshot.requireData;
          text = Text(
            'App Version: ${info.version} (Build ${info.buildNumber})',
            style: const TextStyle(fontSize: 10),
          );
        }
        return Padding(padding: const EdgeInsets.only(top: 16), child: text);
      },
    );
  }
}
