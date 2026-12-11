import 'package:dau_shared/dau_shared.dart' show AdminMergeTippersResult;
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/pages/admin_tippers/admin_failure_message.dart';
import 'package:daufootytipping/services/identity_service.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/widgets/app_admin_page.dart';
import 'package:daufootytipping/widgets/app_nav/app_controls_scopes.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

/// Merges one tipper (the source, which is deleted) into another (the target):
/// the tips and the login move across. The server does the merge, one step at a
/// time, and a merge that is cut short is finished by running it again.
class AdminTipperMergeEditPage extends StatefulWidget {
  final TippersViewModel tippersViewModel;
  final Tipper? sourceTipper;

  const AdminTipperMergeEditPage(
    this.tippersViewModel,
    this.sourceTipper, {
    super.key,
  });

  static const Key previewKey = ValueKey('merge-preview');
  static const Key mergeButtonKey = ValueKey('merge-button');

  @override
  State<AdminTipperMergeEditPage> createState() =>
      _AdminTipperMergeEditPageState();
}

class _AdminTipperMergeEditPageState extends State<AdminTipperMergeEditPage> {
  Tipper? targetTipper;
  Future<AdminMergeTippersResult>? _preview;
  bool _canMerge = false;
  bool _merging = false;

  Future<AdminMergeTippersResult> _callMerge(
    Tipper source,
    Tipper target, {
    required bool dryRun,
  }) {
    final String? sourceKey = source.dbkey;
    final String? targetKey = target.dbkey;
    if (sourceKey == null || targetKey == null) {
      return Future<AdminMergeTippersResult>.error(
        StateError('both tippers need a record key to be merged'),
      );
    }
    return di<IdentityService>().adminMergeTippers(
      originalId: sourceKey,
      targetId: targetKey,
      mergeTips: true,
      mergeLogon: true,
      dryRun: dryRun,
    );
  }

  /// Asks the server what merging would do, without doing it.
  void _chooseTarget(Tipper? target) {
    final Tipper? source = widget.sourceTipper;
    final Future<AdminMergeTippersResult>? preview =
        source == null || target == null
        ? null
        : _callMerge(source, target, dryRun: true).then((
            AdminMergeTippersResult result,
          ) {
            if (mounted && identical(targetTipper, target)) {
              setState(() => _canMerge = true);
            }
            return result;
          });
    // A refusal is shown by the preview below, once the page has built; until
    // then it must not count as an unhandled error.
    preview?.ignore();
    setState(() {
      targetTipper = target;
      _canMerge = false;
      _preview = preview;
    });
  }

  Future<bool?> _showConfirmationDialog(BuildContext context) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Confirm Merge'),
          content: const Text(
            'Are you sure you want to merge these tippers? This action cannot be undone.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(false);
              },
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(true);
              },
              child: const Text('Merge'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _merge(BuildContext context) async {
    final Tipper? source = widget.sourceTipper;
    final Tipper? target = targetTipper;
    if (source == null || target == null) {
      return;
    }
    final bool? confirmed = await _showConfirmationDialog(context);
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _merging = true);
    try {
      final AdminMergeTippersResult result = await _callMerge(
        source,
        target,
        dryRun: false,
      );
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Merged ${source.name} into ${target.name}: '
            '${result.tipsMoved} tips moved.',
          ),
        ),
      );
      // back to the tippers list: the source tipper is gone
      Navigator.pop(context);
      Navigator.pop(context);
    } on IdentityFailure catch (failure) {
      if (!mounted) {
        return;
      }
      setState(() => _merging = false);
      if (!context.mounted) {
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (BuildContext dialogContext) => AlertDialog(
          title: const Text('Merge not completed'),
          content: Text(
            '${adminFailureMessage(failure)}\n\nIf the merge was cut short, '
            'running it again finishes it.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
  }

  /// The tippers [source] can be merged into, by name.
  ///
  /// A tipper who deleted their account cannot be merged into: the person's
  /// new sign-in would end up on a record named "Deleted tipper". Their history
  /// is merged into the record they signed up with again instead.
  List<Tipper> _targetsFor(Tipper? source) =>
      widget.tippersViewModel.tippers
          .where(
            (tipper) =>
                tipper.dbkey != source?.dbkey &&
                tipper.accountDeletedUTC == null,
          )
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));

  @override
  Widget build(BuildContext context) {
    final Tipper? source = widget.sourceTipper;
    final Tipper? target = targetTipper;

    return AppBackHold(
      held: _merging,
      child: AppAdminPage(
        title: 'Merge Tippers',
        body: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              children: [
                const _MergeWarning(),
                const SizedBox(height: 16),
                const Text('Select the target tipper to merge to:'),
                const SizedBox(height: 16),
                _TipperChoice(
                  source: source,
                  target: target,
                  targets: _targetsFor(source),
                  onChanged: _merging ? null : _chooseTarget,
                ),
                const SizedBox(height: 16),
                if (target != null && source != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _LoginSection(source: source, target: target),
                      const SizedBox(height: 16),
                      _MergePreview(
                        preview: _preview,
                        source: source,
                        target: target,
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                const SizedBox(height: 16),
                _MergeButton(
                  merging: _merging,
                  onPressed: _canMerge && !_merging
                      ? () => _merge(context)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether both tippers sign in with the same login, so merging leaves it as
/// it is.
bool _sameLogin(Tipper source, Tipper target) {
  final sourceLogin = source.logon?.trim().toLowerCase() ?? '';
  final targetLogin = target.logon?.trim().toLowerCase() ?? '';
  return sourceLogin.isNotEmpty && sourceLogin == targetLogin;
}

/// Runs the merge. Shows a spinner while it runs.
class _MergeButton extends StatelessWidget {
  const _MergeButton({required this.merging, required this.onPressed});

  final bool merging;

  /// Null until the preview allows a merge, and while one runs.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ElevatedButton(
        key: AdminTipperMergeEditPage.mergeButtonKey,
        onPressed: onPressed,
        child: merging
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Merge'),
      ),
    );
  }
}

/// What a merge moves and deletes, and what it leaves behind.
class _MergeWarning extends StatelessWidget {
  const _MergeWarning();

  @override
  Widget build(BuildContext context) {
    return const Text(
      'WARNING: This action will merge 2 accounts by migrating the 1) logon email and 2) tips from the source account to the target account. If this is successful the source account will be deleted. This cannot be undone.\n\nThe server does the merge in steps. If it is cut short, run the same merge again and it will finish.\n\nThe 1) Alias name, 2) Comms email, and 3) paid competitions will not be merged. If the source was paid up, tick the target as paid afterwards.',
      style: TextStyle(color: Colors.red),
    );
  }
}

/// The source tipper, and the list to choose the target from.
class _TipperChoice extends StatelessWidget {
  const _TipperChoice({
    required this.source,
    required this.target,
    required this.targets,
    required this.onChanged,
  });

  final Tipper? source;
  final Tipper? target;

  /// The tippers that can be merged into.
  final List<Tipper> targets;

  /// Given the chosen target. Null while a merge runs.
  final ValueChanged<Tipper?>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            const Text('Source: '),
            Text(
              source?.name ?? 'No source tipper selected',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w300),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            const Text('Target: '),
            DropdownButton<Tipper>(
              hint: const Text('Tipper to merge to'),
              value: target,
              onChanged: onChanged,
              items: [
                for (final tipper in targets)
                  DropdownMenuItem<Tipper>(
                    value: tipper,
                    child: Text(tipper.name),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

/// Whether the login stays the same, or the change: the source's login
/// replacing the target's, which is crossed out.
class _LoginSection extends StatelessWidget {
  const _LoginSection({required this.source, required this.target});

  final Tipper source;
  final Tipper target;

  @override
  Widget build(BuildContext context) {
    if (_sameLogin(source, target)) {
      return Text(
        'The logon email stays the same: ${target.logon}',
        softWrap: true,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('The logon email change:'),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            Flexible(
              child: Text(source.logon ?? '', softWrap: true, maxLines: 2),
            ),
            const Icon(Icons.arrow_forward),
            Flexible(
              child: Stack(
                children: [
                  Text(target.logon ?? '', softWrap: true, maxLines: 2),
                  Positioned.fill(
                    child: Icon(
                      Icons.clear,
                      color: Colors.red.withAlpha((0.5 * 255).toInt()),
                      size: 50,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// What the server says merging would do, once it has answered.
class _MergePreview extends StatelessWidget {
  const _MergePreview({
    required this.preview,
    required this.source,
    required this.target,
  });

  /// The server's dry run of the merge.
  final Future<AdminMergeTippersResult>? preview;
  final Tipper source;
  final Tipper target;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AdminMergeTippersResult>(
      key: AdminTipperMergeEditPage.previewKey,
      future: preview,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: CircularProgressIndicator(color: Colors.orange),
          );
        }
        final Object? error = snapshot.error;
        if (error != null) {
          return Text(
            error is IdentityFailure
                ? adminFailureMessage(error)
                : 'Could not check the merge: $error',
            style: const TextStyle(color: Colors.red),
          );
        }
        final AdminMergeTippersResult? result = snapshot.data;
        if (result == null) {
          return const SizedBox.shrink();
        }
        return _PreviewLines(result: result, source: source, target: target);
      },
    );
  }
}

/// The list of what a merge would do, from the server's dry run.
class _PreviewLines extends StatelessWidget {
  const _PreviewLines({
    required this.result,
    required this.source,
    required this.target,
  });

  final AdminMergeTippersResult result;
  final Tipper source;
  final Tipper target;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text('Merging would:'),
        const SizedBox(height: 8),
        Text('• move ${result.tipsMoved} tips to ${target.name}'),
        if (result.tipsReplaced > 0)
          Text(
            '• replace ${result.tipsReplaced} tips ${target.name} already '
            'has for the same games',
          ),
        Text(
          result.loginMoved && !_sameLogin(source, target)
              ? '• move the login to ${target.name}'
              : '• leave the login as it is',
        ),
        Text(
          result.accountMoved
              ? '• move the sign-in account to ${target.name}'
              : '• leave the sign-in account as it is',
        ),
        Text('• delete ${source.name}'),
      ],
    );
  }
}
