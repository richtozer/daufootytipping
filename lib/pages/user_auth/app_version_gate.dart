import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/pages/user_auth/app_loading_screen.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_background.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_upgate_app_widget.dart';
import 'package:daufootytipping/services/package_info_service.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/widgets/app_icon.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:watch_it/watch_it.dart';

Future<String> _readInstalledVersion() async {
  final info = await di<PackageInfoService>().packageInfo;
  if (!kIsWeb) {
    unawaited(
      FirebaseAnalytics.instance
          .setDefaultEventParameters({'version': info.version})
          .catchError(
            (Object error) => log('Version analytics failed: $error'),
          ),
    );
  }
  return info.version;
}

Version? _releaseVersion(String value) {
  // Older config can specify only the major version or major and minor.
  final parts = value.split('.');
  final text =
      parts.length < 3 && parts.every((part) => RegExp(r'^\d+$').hasMatch(part))
      ? parts.followedBy(List.filled(3 - parts.length, '0')).join('.')
      : value;
  try {
    final parsed = Version.parse(text);
    // AppConfig compares release versions. A Flutter +build number is metadata.
    return Version(
      parsed.major,
      parsed.minor,
      parsed.patch,
      pre: parsed.isPreRelease ? parsed.preRelease.join('.') : null,
    );
  } on FormatException {
    return null;
  }
}

/// Owns access to the whole app, including its navigator and floating controls.
class AppVersionGate extends StatefulWidget {
  const AppVersionGate({
    super.key,
    required this.child,
    this.configViewModel,
    this.readInstalledVersion = _readInstalledVersion,
  });
  final Widget child;
  final ConfigViewModel? configViewModel;
  final Future<String> Function() readInstalledVersion;

  @override
  State<AppVersionGate> createState() => _AppVersionGateState();
}

class _AppVersionGateState extends State<AppVersionGate> {
  Future<String>? _installed;

  @override
  Widget build(BuildContext context) {
    final config = widget.configViewModel ?? di<ConfigViewModel>();
    return ListenableBuilder(
      listenable: config,
      child: widget.child,
      builder: (context, child) {
        final setting = config.minAppVersion;
        final minimum = setting == null ? null : _releaseVersion(setting);
        if (minimum != null) _installed ??= widget.readInstalledVersion();
        return FutureBuilder<String>(
          future: _installed,
          builder: (context, snapshot) {
            if (setting == null) return child ?? widget.child;
            if (minimum == null) {
              return const _VersionNotice(
                message: 'The minimum app version is configured incorrectly. Access will resume when the setting is corrected.',
              );
            }
            if (snapshot.connectionState != ConnectionState.done) {
              return const AppLoadingScreen();
            }
            final current = _releaseVersion(snapshot.data ?? '');
            if (current == null) {
              return _VersionNotice(
                message: 'Could not verify this app’s version.',
                action: TextButton(
                  onPressed: () => setState(() {
                    _installed = widget.readInstalledVersion();
                  }),
                  child: const Text('Retry'),
                ),
              );
            }
            if (current < minimum) {
              return const _VersionNotice(action: UpdateAppLink());
            }
            return child ?? widget.child;
          },
        );
      },
    );
  }
}

class _VersionNotice extends StatelessWidget {
  const _VersionNotice({this.message, this.action});
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: UserAuthBackground(
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            children: [
              const SizedBox(height: 50),
              const Padding(padding: EdgeInsets.all(20), child: AppIcon()),
              const SizedBox(height: 20),
              _VersionNoticeCard(message: message, action: action),
            ],
          ),
        ),
      ),
    ),
  );
}

class _VersionNoticeCard extends StatelessWidget {
  const _VersionNoticeCard({this.message, this.action});
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 300,
    child: Center(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            children: [
              if (message case final text?)
                Text(text, textAlign: TextAlign.center)
              else
                const UnsupportedVersionMessage(),
              if (action case final button?)
                Padding(padding: const EdgeInsets.all(10), child: button),
            ],
          ),
        ),
      ),
    ),
  );
}
