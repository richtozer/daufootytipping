import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/services/configured_realtime_database.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_progress_dialog.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/theme_data.dart';

/// Asks which manual repair steps to run, then runs them with a progress dialog.
///
/// [onDisableBack] is told when the page must hold still, which it does until
/// the update ends, and again when it may leave.
Future<void> runAdminUpdates({
  required BuildContext context,
  required DAUCompsViewModel dauCompsViewModel,
  required DAUComp daucomp,
  required ValueChanged<bool> onDisableBack,
}) async {
  final selectedSteps = await _chooseSteps(context, dauCompsViewModel);
  if (selectedSteps == null) {
    return;
  }
  log(
    'runAdminUpdates: selected steps: '
    'downloadFixtures=${selectedSteps.downloadFixtures}, '
    'recalculateScoring=${selectedSteps.recalculateScoring}',
  );

  final progress = ValueNotifier(_preparingUpdate);
  final progressDialog = AdminProgressDialog.following(
    title: 'Running updates',
    progress: progress,
  );
  try {
    onDisableBack(true);
    await Future.delayed(const Duration(milliseconds: 100));
    if (context.mounted) {
      progressDialog.show(context);
    }

    final message = await _runSteps(
      dauCompsViewModel,
      daucomp,
      selectedSteps,
      progress,
    );

    if (!context.mounted) return;
    await progressDialog.close(context);
    if (!context.mounted || message == null) return;
    _showOutcome(context, message, Colors.green, const Duration(seconds: 4));
  } catch (e, stackTrace) {
    log(
      'runAdminUpdates: admin update failed: $e',
      error: e,
      stackTrace: stackTrace,
    );
    if (!context.mounted) return;
    await progressDialog.close(context);
    if (!context.mounted) return;
    _showOutcome(
      context,
      _adminUpdateErrorMessage(e, selectedSteps.recalculateScoring),
      Colors.orange,
      const Duration(seconds: 6),
    );
  } finally {
    progress.dispose();
    if (context.mounted) {
      onDisableBack(false);
    }
  }
}

/// The dialog shown while a comp saves. Saving a new comp, or moving a date
/// the fixtures depend on, downloads the fixtures, which can take a while, so
/// the message says when that has started.
AdminProgressDialog compSaveProgressDialog(
  DAUCompsViewModel dauCompsViewModel,
) {
  return AdminProgressDialog(
    title: 'Saving comp',
    listenable: dauCompsViewModel,
    progress: () => dauCompsViewModel.isDownloading
        ? _downloadingFixtures
        : _checkingAndSaving,
  );
}

const _checkingAndSaving = AdminUpdateProgress(
  'Checking the fixture links and saving the comp...',
  null,
);
const _downloadingFixtures = AdminUpdateProgress(
  'Downloading fixtures. This can take a minute or two...',
  null,
);

/// Tells the admin how the update ended.
void _showOutcome(
  BuildContext context,
  String message,
  Color colour,
  Duration duration,
) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      backgroundColor: colour,
      content: Text(message),
      duration: duration,
    ),
  );
}

const _preparingUpdate = AdminUpdateProgress('Preparing admin update...', null);

/// Asks which steps to run, unless a download is already running. Null when
/// there is nothing to run, having told the admin why.
Future<AdminUpdateStepSelection?> _chooseSteps(
  BuildContext context,
  DAUCompsViewModel dauCompsViewModel,
) async {
  if (dauCompsViewModel.isDownloading) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: League.afl.colour,
        content: const Text('Fixture download already in progress'),
      ),
    );
    return null;
  }

  final selectedSteps = await showDialog<AdminUpdateStepSelection>(
    context: context,
    builder: (_) => const _AdminUpdateStepsDialog(),
  );
  if (selectedSteps == null || selectedSteps.hasAnyStep) {
    return selectedSteps;
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: Colors.orange,
        content: Text('Select at least one update step.'),
      ),
    );
  }
  return null;
}

/// Runs the chosen steps, reporting each to [progress], and returns what the
/// last one to run had to say.
Future<String?> _runSteps(
  DAUCompsViewModel dauCompsViewModel,
  DAUComp daucomp,
  AdminUpdateStepSelection selectedSteps,
  ValueNotifier<AdminUpdateProgress> progress,
) async {
  String? fixtureResult;
  if (selectedSteps.downloadFixtures) {
    log('runAdminUpdates: starting fixture download step.');
    progress.value = const AdminUpdateProgress('Downloading fixtures...', null);
    fixtureResult = await dauCompsViewModel.getNetworkFixtureData(daucomp);
    log('runAdminUpdates: fixture download step completed: $fixtureResult');
  }

  if (!selectedSteps.recalculateScoring) {
    return fixtureResult;
  }
  // A backend fixture download rescores as it goes.
  if (selectedSteps.downloadFixtures) {
    log(
      'runAdminUpdates: skipping UI scoring step because backend fixture download already triggered scoring.',
    );
    return fixtureResult;
  }
  log('runAdminUpdates: starting backend scoring update step.');
  progress.value = const AdminUpdateProgress('Updating scores...', null);
  final scoringResult = await dauCompsViewModel.rescoreWithBackend(daucomp);
  log('runAdminUpdates: backend scoring update step completed.');
  return scoringResult;
}

String _adminUpdateErrorMessage(Object error, bool wasScoringSelected) {
  if (error is FirebaseFunctionsException) {
    final detail = error.message?.trim();
    final suffix = detail == null || detail.isEmpty
        ? error.code
        : '${error.code}: $detail';
    return 'Could not update scores ($suffix). Please try again.';
  }
  if (error is StateError) {
    return 'Could not update scores (${error.message}). Please try again.';
  }
  return wasScoringSelected
      ? 'Could not update scores. Please try again.'
      : 'Could not complete the update. Please try again.';
}

class FixtureDownloadStatusBanner extends StatelessWidget {
  final DAUComp comp;
  final DatabaseReference? statusReference;

  const FixtureDownloadStatusBanner({
    super.key,
    required this.comp,
    this.statusReference,
  });

  @override
  Widget build(BuildContext context) {
    final DatabaseReference reference;
    try {
      reference =
          statusReference ??
          configuredDatabaseRef(
            '${p.statsPathRoot}/${comp.dbkey}/${p.scoringStatusKey}',
          );
    } on StateError {
      return const _FixtureDownloadStatusCard(
        icon: Icons.info_outline,
        color: Colors.grey,
        title: 'Fixture status not available',
        subtitle: 'Realtime Database is not configured for this screen.',
      );
    }

    return StreamBuilder<DatabaseEvent>(
      stream: reference.onValue,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _FixtureDownloadStatusCard(
            icon: Icons.error_outline,
            color: Colors.red,
            title: 'Fixture status unavailable',
            subtitle: snapshot.error.toString(),
          );
        }

        final value = snapshot.data?.snapshot.value;
        if (value is! Map) {
          return const _FixtureDownloadStatusCard(
            icon: Icons.info_outline,
            color: Colors.grey,
            title: 'Fixture status not checked yet',
            subtitle: 'The scheduler will update this after the next run.',
          );
        }

        final status = FixtureDownloadStatus.fromJson(Map.from(value));
        final now = DateTime.now().toUtc();
        final (:icon, :color, :title, :subtitle) = status.describe(now);
        return _FixtureDownloadStatusCard(
          icon: icon,
          color: color,
          title: title,
          subtitle: subtitle,
        );
      },
    );
  }
}

class _FixtureDownloadStatusCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;

  const _FixtureDownloadStatusCard({
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(maxWidth: 520),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kCardCornerRadius),
        border: Border.all(color: color.withValues(alpha: 0.28)),
        color: color.withValues(alpha: 0.06),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Icon(icon, size: 18, color: color),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: color,
                    fontWeight: .w700,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.textTheme.bodySmall?.color?.withValues(
                        alpha: 0.8,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class FixtureDownloadStatus {
  final String? state;
  final String? message;
  final String? error;
  final DateTime? lastCheckedAt;
  final DateTime? lastAppliedAt;

  const FixtureDownloadStatus({
    required this.state,
    required this.message,
    required this.error,
    required this.lastCheckedAt,
    required this.lastAppliedAt,
  });

  factory FixtureDownloadStatus.fromJson(Map<String, dynamic> json) {
    DateTime? parseTimestamp(String? value) =>
        value == null ? null : DateTime.tryParse(value);

    return FixtureDownloadStatus(
      state: json['state']?.toString() ?? json['status']?.toString(),
      message: json['message']?.toString(),
      error: json['error']?.toString(),
      lastCheckedAt: parseTimestamp(json['lastCheckedAt']?.toString()),
      lastAppliedAt: parseTimestamp(json['lastAppliedAt']?.toString()),
    );
  }

  ({IconData icon, Color color, String title, String? subtitle}) describe(
    DateTime now,
  ) {
    final effectiveState = state?.toLowerCase();
    final checkedAgo = _relativeTime(now, lastCheckedAt);
    final appliedAgo = _relativeTime(now, lastAppliedAt);

    return switch (effectiveState) {
      'downloading' => (
        icon: Icons.downloading_outlined,
        color: Colors.blue,
        title: 'Fixture download in progress',
        subtitle:
            message ?? 'The backend is currently applying fixture updates.',
      ),
      'nothing_to_do' => (
        icon: Icons.info_outline,
        color: Colors.grey,
        title: 'Nothing to do',
        subtitle: checkedAgo == null
            ? message ?? 'The last scheduler run found no fixture changes.'
            : 'The last scheduler run found no fixture changes. Last checked $checkedAgo.',
      ),
      'applied' => (
        icon: Icons.cloud_done_outlined,
        color: Colors.green,
        title: 'Fixture changes applied',
        subtitle: appliedAgo == null
            ? message ?? 'The latest fixture changes were applied.'
            : 'Fixture changes last applied $appliedAgo.',
      ),
      'failed' => (
        icon: Icons.error_outline,
        color: Colors.red,
        title: 'Fixture download failed',
        subtitle:
            error ?? message ?? 'The latest fixture download attempt failed.',
      ),
      _ => (
        icon: Icons.info_outline,
        color: Colors.grey,
        title: 'Fixture status',
        subtitle: message ?? 'Waiting for the next scheduler run.',
      ),
    };
  }
}

String? _relativeTime(DateTime now, DateTime? timestamp) {
  if (timestamp == null) {
    return null;
  }

  final diff = now.difference(timestamp);
  if (diff.isNegative) {
    return 'just now';
  }

  if (diff.inDays >= 1) {
    final days = diff.inDays;
    return days == 1 ? '1 day ago' : '$days days ago';
  }

  if (diff.inHours >= 1) {
    final hours = diff.inHours;
    return hours == 1 ? '1 hour ago' : '$hours hours ago';
  }

  if (diff.inMinutes >= 1) {
    final minutes = diff.inMinutes;
    return minutes == 1 ? '1 minute ago' : '$minutes minutes ago';
  }

  return 'just now';
}

class AdminUpdateStepSelection {
  final bool downloadFixtures;
  final bool recalculateScoring;

  const AdminUpdateStepSelection({
    required this.downloadFixtures,
    required this.recalculateScoring,
  });

  bool get hasAnyStep => downloadFixtures || recalculateScoring;
}

/// Asks which manual repair steps to run: Run returns the choice, Cancel
/// returns null.
class _AdminUpdateStepsDialog extends StatefulWidget {
  const _AdminUpdateStepsDialog();

  @override
  State<_AdminUpdateStepsDialog> createState() =>
      _AdminUpdateStepsDialogState();
}

class _AdminUpdateStepsDialogState extends State<_AdminUpdateStepsDialog> {
  bool _downloadFixtures = false;
  bool _recalculateScoring = true;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Run admin updates'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Fixture downloads and scoring updates are normally handled automatically. Use these manual repair steps only when you see fixture, scoring, or average point issues.',
          ),
          const SizedBox(height: 12),
          CheckboxListTile(
            value: _downloadFixtures,
            onChanged: (value) =>
                setState(() => _downloadFixtures = value ?? false),
            title: const Text('Download fixtures'),
            subtitle: const Text(
              'Fetch latest fixture scores through the backend and save game updates.',
            ),
            controlAffinity: ListTileControlAffinity.leading,
          ),
          CheckboxListTile(
            value: _recalculateScoring,
            onChanged: (value) =>
                setState(() => _recalculateScoring = value ?? false),
            title: const Text('Recalculate scoring'),
            subtitle: const Text(
              'Rebuild round points, leaderboards, and game averages.',
            ),
            controlAffinity: ListTileControlAffinity.leading,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            AdminUpdateStepSelection(
              downloadFixtures: _downloadFixtures,
              recalculateScoring: _recalculateScoring,
            ),
          ),
          child: const Text('Run'),
        ),
      ],
    );
  }
}
