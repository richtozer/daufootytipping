import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_buttons.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_form.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_rounds_section.dart';
import 'package:daufootytipping/services/comp_edit_check.dart';
import 'package:daufootytipping/view_models/admin_comp_editor.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/widgets/app_admin_page.dart';
import 'package:daufootytipping/widgets/app_nav/app_glass_button.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

/// Page for creating or editing a competition using an [AdminCompEditor].
class DAUCompsEditPage extends StatefulWidget {
  final DAUComp? daucomp;
  final DAUCompsViewModel? adminDauCompsViewModel;

  /// Creates an edit page for [daucomp] (or a new competition when null).
  const DAUCompsEditPage(
    this.daucomp, {
    super.key,
    this.adminDauCompsViewModel,
  });

  @override
  State<DAUCompsEditPage> createState() => _DAUCompsEditPageState();
}

class _DAUCompsEditPageState extends State<DAUCompsEditPage> {
  bool _isSaving = false;
  bool disableBack = false;
  late final AdminCompEditor _editor;

  late final TextEditingController _daucompNameController;
  late final TextEditingController _daucompAflJsonURLController;
  late final TextEditingController _daucompNrlJsonURLController;
  late final TextEditingController _nrlRegularCompEndDateController;
  late final TextEditingController _aflRegularCompEndDateController;

  final GlobalKey<FormState> _formKey = GlobalKey();
  bool _isRevertingCutoff = false;

  /// What the Run updates action last showed, so the page rebuilds only when
  /// that changes.
  late ({bool ready, bool busy}) _shownRunUpdates;

  @override
  void initState() {
    super.initState();
    _editor = AdminCompEditor(
      comp: widget.daucomp,
      configViewModel: di<ConfigViewModel>(),
      isSavedActive: _isSavedActive,
      adminViewModel: widget.adminDauCompsViewModel,
    );
    _shownRunUpdates = _runUpdatesState();
    _editor.addListener(_refreshRunUpdatesAction);

    final draft = _editor.draft;
    _daucompNameController = TextEditingController(text: draft.name);
    _daucompAflJsonURLController = TextEditingController(
      text: draft.aflFixtureJsonURL,
    );
    _daucompNrlJsonURLController = TextEditingController(
      text: draft.nrlFixtureJsonURL,
    );
    _nrlRegularCompEndDateController = TextEditingController(
      text: draft.nrlRegularCompEndDate,
    );
    _aflRegularCompEndDateController = TextEditingController(
      text: draft.aflRegularCompEndDate,
    );
    _initTextControllersListeners();
  }

  /// Whether the comp on this page is the active comp as saved.
  bool get _isSavedActive =>
      widget.daucomp != null &&
      widget.daucomp?.dbkey == di<DAUCompsViewModel>().activeDAUComp?.dbkey;

  @override
  void dispose() {
    _daucompNameController.removeListener(_onNameChanged);
    _daucompAflJsonURLController.removeListener(_onAflUrlChanged);
    _daucompNrlJsonURLController.removeListener(_onNrlUrlChanged);
    _nrlRegularCompEndDateController.removeListener(_onNrlCutoffChanged);
    _aflRegularCompEndDateController.removeListener(_onAflCutoffChanged);
    _daucompNameController.dispose();
    _daucompAflJsonURLController.dispose();
    _daucompNrlJsonURLController.dispose();
    _nrlRegularCompEndDateController.dispose();
    _aflRegularCompEndDateController.dispose();
    _editor.removeListener(_refreshRunUpdatesAction);
    _editor.dispose();
    super.dispose();
  }

  void _initTextControllersListeners() {
    _daucompNameController.addListener(_onNameChanged);
    _daucompAflJsonURLController.addListener(_onAflUrlChanged);
    _daucompNrlJsonURLController.addListener(_onNrlUrlChanged);
    _nrlRegularCompEndDateController.addListener(_onNrlCutoffChanged);
    _aflRegularCompEndDateController.addListener(_onAflCutoffChanged);
  }

  void _onNameChanged() =>
      _editor.updateField(CompField.name, _daucompNameController.text);

  void _onAflUrlChanged() => _editor.updateField(
    CompField.aflFixtureJsonURL,
    _daucompAflJsonURLController.text,
  );

  void _onNrlUrlChanged() => _editor.updateField(
    CompField.nrlFixtureJsonURL,
    _daucompNrlJsonURLController.text,
  );

  void _onNrlCutoffChanged() => _handleCutoffControllerChanged(
    CompField.nrlRegularCompEndDate,
    _nrlRegularCompEndDateController,
  );

  void _onAflCutoffChanged() => _handleCutoffControllerChanged(
    CompField.aflRegularCompEndDate,
    _aflRegularCompEndDateController,
  );

  void _handleCutoffControllerChanged(
    CompField field,
    TextEditingController controller,
  ) {
    if (_isRevertingCutoff) {
      return;
    }
    final error = _editor.updateField(field, controller.text);
    if (error != null) {
      _isRevertingCutoff = true;
      controller.text = field == CompField.nrlRegularCompEndDate
          ? _editor.draft.nrlRegularCompEndDate
          : _editor.draft.aflRegularCompEndDate;
      _isRevertingCutoff = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error), backgroundColor: Colors.red),
        );
      }
    }
  }

  /// Validates the form and saves it, holding Back until the save ends.
  Future<void> _onSave() async {
    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) return;
    setState(() {
      _isSaving = true;
      disableBack = true;
    });

    await _saveDAUComp(_editor.adminViewModel, context);

    if (!mounted) return;
    setState(() {
      _isSaving = false;
      disableBack = false;
    });
  }

  Future<void> _saveDAUComp(
    DAUCompsViewModel dauCompsViewModel,
    BuildContext context,
  ) async {
    final progress = compSaveProgressDialog(dauCompsViewModel)..show(context);
    try {
      final draft = _editor.draft;
      final nrlEndDate = draft.nrlRegularCompEndDate;
      final aflEndDate = draft.aflRegularCompEndDate;
      final result = await dauCompsViewModel.processAndSaveDauComp(
        DAUCompEdits(
          name: draft.name,
          aflFixtureJsonURL: draft.aflFixtureJsonURL,
          nrlFixtureJsonURL: draft.nrlFixtureJsonURL,
          nrlRegularCompEndDate: nrlEndDate.isNotEmpty ? nrlEndDate : null,
          aflRegularCompEndDate: aflEndDate.isNotEmpty ? aflEndDate : null,
        ),
        existingComp: widget.daucomp,
        currentRounds: _editor.draftRounds,
        initialRoundStartOverrides: _editor.baseline.roundStartOverrides,
      );
      if (!context.mounted) return;
      await progress.close(context);
      if (!mounted) return;

      if (!result.success) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(result.message),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }
      await _makeActiveIfMarked(widget.daucomp?.dbkey ?? result.newComp?.dbkey);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green,
            content: Text(result.message),
            duration: const Duration(seconds: 4),
          ),
        );
        Navigator.of(context).pop();
      }
    } on Exception catch (e) {
      log("Exception in _saveDAUComp UI layer: $e");
      if (context.mounted) await progress.close(context);
      if (context.mounted) {
        await _showSaveFailed(context);
      }
    }
  }

  /// Makes the saved comp the active one when the admin marked it active
  /// and it is not already. A comp cannot be made inactive this way.
  Future<void> _makeActiveIfMarked(String? targetCompDbKey) async {
    if (targetCompDbKey == null ||
        !_editor.draft.isMarkedActive ||
        _isSavedActive) {
      return;
    }
    await di<ConfigViewModel>().setConfigCurrentDAUComp(targetCompDbKey);
  }

  Future<void> _showSaveFailed(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        content: const Text('Failed to update the DAU Comp record'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _onFormInteracted() {}

  /// The active switch. The active comp cannot be switched off here: another
  /// comp is made active instead, so the switch stays on.
  void _onActiveStatusChanged(BuildContext context, bool newValue) {
    final error = _editor.setActive(newValue);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: Colors.orange),
      );
    }
  }

  /// A new start date for [round], refused with the reason when it would
  /// move a scored game or put the rounds out of order.
  void _onRoundDateChanged(
    BuildContext context,
    DAURound round,
    DateTime newDate,
  ) {
    final error = _editor.setRoundStart(round.dAUroundNumber, newDate);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: Colors.red),
      );
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _editor,
      builder: (context, _) {
        final saveEnabled = !_isSaving && _editor.canSave;
        return PopScope(
          canPop: !_isSaving && !disableBack && _editor.canPop,
          onPopInvokedWithResult: (didPop, result) =>
              _confirmDiscardChanges(didPop),
          child: AppAdminPage(
            title: 'Edit DAU Comp',
            actions: [
              ?_runUpdatesAction(),
              AppGlassAction(
                icon: Icons.save,
                label: 'Save',
                onPressed: saveEnabled ? _onSave : null,
              ),
            ],
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    AdminDaucompsEditForm(
                      formKey: _formKey,
                      daucomp: widget.daucomp,
                      daucompNameController: _daucompNameController,
                      daucompAflJsonURLController: _daucompAflJsonURLController,
                      daucompNrlJsonURLController: _daucompNrlJsonURLController,
                      nrlRegularCompEndDateController:
                          _nrlRegularCompEndDateController,
                      aflRegularCompEndDateController:
                          _aflRegularCompEndDateController,
                      dauCompsViewModel: _editor.adminViewModel,
                      onFormInteracted: _onFormInteracted,
                      isLocallyMarkedActive: _editor.draft.isMarkedActive,
                      onActiveStatusChangedLocally: (bool newValue) =>
                          _onActiveStatusChanged(context, newValue),
                    ),
                    if (!(_editor.isNewComp && _editor.draftRounds.isEmpty))
                      AdminDaucompsEditRoundsSection(
                        rounds: _editor.draftRounds,
                        unassignedGames: _editor.unassignedGames,
                        splitRoundGames: _editor.splitRoundGames,
                        onRoundDateChanged: (round, newDate) =>
                            _onRoundDateChanged(context, round, newDate),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Manual repair steps, kept in the corner with Save and Back. Only an
  /// existing comp has fixtures and scores to repair. The page rebuilds as the
  /// update starts and ends, which is when the busy state changes.
  AppGlassAction? _runUpdatesAction() {
    final daucomp = widget.daucomp;
    if (daucomp == null) {
      return null;
    }
    final state = _runUpdatesState();
    return AppGlassAction(
      icon: Icons.sync,
      label: state.busy ? 'Updating' : 'Run updates',
      onPressed: !state.ready || state.busy
          ? null
          : () => runAdminUpdates(
              context: context,
              dauCompsViewModel: _editor.adminViewModel,
              daucomp: daucomp,
              onDisableBack: (bool disabled) =>
                  setState(() => disableBack = disabled),
            ),
    );
  }

  /// Whether Run updates has anything to run against yet, and whether an
  /// update is already under way.
  ({bool ready, bool busy}) _runUpdatesState() {
    if (!_editor.ready) {
      return (ready: false, busy: false);
    }
    return (ready: true, busy: _editor.isDownloading);
  }

  void _refreshRunUpdatesAction() {
    if (!mounted) {
      return;
    }
    final state = _runUpdatesState();
    if (state == _shownRunUpdates) {
      return;
    }
    setState(() => _shownRunUpdates = state);
  }

  /// Asks before Back throws away unsaved edits. While a save or an update
  /// runs, Back waits for it instead.
  Future<void> _confirmDiscardChanges(bool didPop) async {
    if (didPop || disableBack || !mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        content: const Text(
          'You have unsaved changes. Do you really want to discard them?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
            },
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop(); // Close the dialog
              Navigator.of(context).pop(); // Go back
            },
            child: const Text('Discard'),
          ),
        ],
      ),
    );
  }
}
