import 'package:flutter/material.dart';

/// Asks a new account for the tipper alias other tippers will see. It stays
/// up until the server accepts an alias or the user cancels, which signs
/// them out.
class NewTipperAliasDialog extends StatefulWidget {
  const NewTipperAliasDialog({
    super.key,
    required this.submitAlias,
    required this.aliasError,
    required this.onCancel,
  });

  /// Asks the server to create the tipper with this alias: true once it has.
  final Future<bool> Function(String alias) submitAlias;

  /// Why the server last refused an alias, when it said.
  final String? Function() aliasError;

  /// Called after the dialog closes on Cancel.
  final Future<void> Function() onCancel;

  @override
  State<NewTipperAliasDialog> createState() => _NewTipperAliasDialogState();
}

class _NewTipperAliasDialogState extends State<NewTipperAliasDialog> {
  final TextEditingController _nameController = TextEditingController();
  String? _errorMessage;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _cancel() async {
    final onCancel = widget.onCancel;
    Navigator.of(context).pop();
    await onCancel();
  }

  Future<void> _save() async {
    final newName = _nameController.text.trim();
    if (newName.isEmpty) {
      setState(() => _errorMessage = 'Alias cannot be empty.');
      return;
    }
    if (newName.length < 2) {
      setState(
        () => _errorMessage = 'Alias must be at least 2 characters long.',
      );
      return;
    }
    try {
      // On success the page moves on by itself; if the alias is not
      // accepted, say why and stay here.
      final created = await widget.submitAlias(newName);
      if (!mounted) return;
      if (created) {
        Navigator.of(context).pop();
        return;
      }
      final reason = widget.aliasError() ?? 'Failed to create tipper.';
      setState(() => _errorMessage = reason);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final errorMessage = _errorMessage;
    return AlertDialog(
      title: const Text('New Tipper Alias'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Welcome! To get started, pick a unique tipper alias. '
            'This is the name other tippers will see you as in the '
            'competition.',
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _nameController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Tipper Alias',
              hintText: 'e.g. The Oracle',
            ),
          ),
          if (errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: Text(
                errorMessage,
                style: const TextStyle(color: Colors.red),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: _cancel, child: const Text('Cancel')),
        TextButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
