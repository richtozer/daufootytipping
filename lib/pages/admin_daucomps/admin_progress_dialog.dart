import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

/// What an admin task's progress dialog shows: a [message], and how far along
/// it is as [value] from 0 to 1, or null when that is not known.
class AdminUpdateProgress {
  final String message;
  final double? value;

  const AdminUpdateProgress(this.message, this.value);
}

/// A progress dialog the admin cannot dismiss, shown while a long task runs,
/// such as saving a comp or running admin updates.
///
/// The dialog redraws whenever [listenable] changes, showing what [progress]
/// returns then.
class AdminProgressDialog {
  AdminProgressDialog({
    required this.title,
    required this.listenable,
    required this.progress,
  });

  /// A dialog that shows whatever [progress] holds.
  AdminProgressDialog.following({
    required String title,
    required ValueListenable<AdminUpdateProgress> progress,
  }) : this(title: title, listenable: progress, progress: () => progress.value);

  final String title;
  final Listenable listenable;
  final AdminUpdateProgress Function() progress;

  Future<void>? _closed;
  bool _open = false;

  void show(BuildContext context) {
    _open = true;
    final closed = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AdminProgressDialogView(
        title: title,
        listenable: listenable,
        progress: progress,
      ),
    );
    _closed = closed;
    unawaited(closed);
  }

  /// Closes the dialog if it is open, and waits for it to go.
  Future<void> close(BuildContext context) async {
    if (!_open) return;
    _open = false;
    Navigator.of(context, rootNavigator: true).pop();
    await _closed?.catchError((_) {});
  }
}

/// The dialog [AdminProgressDialog] shows.
class AdminProgressDialogView extends StatelessWidget {
  const AdminProgressDialogView({
    super.key,
    required this.title,
    required this.listenable,
    required this.progress,
  });

  final String title;
  final Listenable listenable;
  final AdminUpdateProgress Function() progress;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(title),
      content: ListenableBuilder(
        listenable: listenable,
        builder: (context, _) {
          final current = progress();
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: current.value),
              const SizedBox(height: 16),
              Text(current.message),
              const SizedBox(height: 8),
              const Text('Keep this screen open until it finishes.'),
            ],
          );
        },
      ),
    );
  }
}
