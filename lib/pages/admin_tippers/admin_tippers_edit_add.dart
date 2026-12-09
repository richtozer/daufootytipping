import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/pages/admin_tippers/admin_failure_message.dart';
import 'package:daufootytipping/pages/admin_tippers/admin_tipper_edit_fields.dart';
import 'package:daufootytipping/pages/admin_tippers/admin_tipper_merge.dart';
import 'package:daufootytipping/services/identity_service.dart';
import 'package:daufootytipping/services/write_acknowledgement.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/widgets/app_admin_page.dart';
import 'package:daufootytipping/widgets/app_nav/app_glass_button.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:watch_it/watch_it.dart';

/// How a save of the tipper record ended.
enum _SaveOutcome {
  /// The server accepted the change.
  saved,

  /// The change is queued on this device; the server has not answered yet.
  queued,

  /// The change was rejected, or could not be started.
  notSaved,
}

class TipperAdminEditPage extends StatefulWidget {
  static const Key nameFieldKey = ValueKey('tipper-admin-name-field');
  static const Key emailFieldKey = ValueKey('tipper-admin-email-field');
  static const Key logonFieldKey = ValueKey('tipper-admin-logon-field');
  static const Key lastLoginFieldKey = ValueKey(
    'tipper-admin-last-login-field',
  );
  static const Key emailInfoButtonKey = ValueKey(
    'tipper-admin-email-info-button',
  );

  final TippersViewModel tippersViewModel;
  final Tipper tipper;

  const TipperAdminEditPage(this.tippersViewModel, this.tipper, {super.key});

  @override
  State<TipperAdminEditPage> createState() => _FormEditTipperState();
}

class _FormEditTipperState extends State<TipperAdminEditPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late TextEditingController _tipperNameController;
  late TextEditingController _tipperEmailController;
  late TextEditingController _tipperLogonController;
  late TextEditingController _tipperLastLoginController;

  final FocusNode _emailFocusNode = FocusNode();
  late Tipper tipper;
  late bool admin;
  late TippersViewModel tippersViewModel;

  late String _originalName;
  late String _originalEmail;
  late String _originalLogon;
  late bool _originalAdmin;
  late Set<String> _originalPaidCompKeys;

  /// The comps ticked as paid. A draft, like the fields, until Save writes it.
  late Set<String> _paidCompKeys;

  /// Fetched once, so ticking a comp does not reload the table.
  late final Future<List<DAUComp>> _compsFuture;

  bool _hasDraftChanges = false;
  bool _manualSaveInProgress = false;
  bool _godModeChangeInProgress = false;
  bool _allowPop = false;

  bool get _isBusy => _manualSaveInProgress || _godModeChangeInProgress;
  bool get _canSave => _hasDraftChanges && !_isBusy;
  bool get _shouldCollapseLogon =>
      _sameEmail(_tipperEmailController.text, _tipperLogonController.text);

  String _formatLastLogin(DateTime? dateTime) {
    if (dateTime == null) {
      return 'Never';
    }
    return DateFormat('dd MMM yy HH:mm').format(dateTime.toLocal());
  }

  bool _sameEmail(String firstEmail, String secondEmail) {
    final String normalizedFirstEmail = firstEmail.trim().toLowerCase();
    final String normalizedSecondEmail = secondEmail.trim().toLowerCase();
    return normalizedFirstEmail.isNotEmpty &&
        normalizedFirstEmail == normalizedSecondEmail;
  }

  @override
  void initState() {
    super.initState();
    tipper = widget.tipper;

    tippersViewModel = widget.tippersViewModel;
    admin = tipper.tipperRole == TipperRole.admin;
    _tipperNameController = TextEditingController(text: tipper.name);
    _tipperEmailController = TextEditingController(text: tipper.email ?? '');
    _tipperLogonController = TextEditingController(text: tipper.logon ?? '');
    _tipperLastLoginController = TextEditingController(
      text: _formatLastLogin(tipper.acctLoggedOnUTC),
    );

    _originalName = tipper.name;
    _originalEmail = tipper.email ?? '';
    _originalLogon = tipper.logon ?? '';
    _originalAdmin = admin;
    _originalPaidCompKeys = {
      for (final DAUComp comp in tipper.compsPaidFor) ?comp.dbkey,
    };
    _paidCompKeys = {..._originalPaidCompKeys};
    _compsFuture = di<DAUCompsViewModel>().getDAUcomps();
  }

  @override
  void dispose() {
    _tipperNameController.dispose();
    _tipperEmailController.dispose();
    _tipperLogonController.dispose();
    _tipperLastLoginController.dispose();
    _emailFocusNode.dispose();
    super.dispose();
  }

  void _refreshDraftState({bool forceRebuild = false}) {
    final bool hasChanges =
        _tipperNameController.text != _originalName ||
        _tipperEmailController.text != _originalEmail ||
        _tipperLogonController.text != _originalLogon ||
        admin != _originalAdmin ||
        !setEquals(_paidCompKeys, _originalPaidCompKeys);

    if (_hasDraftChanges == hasChanges && !forceRebuild) return;
    setState(() {
      _hasDraftChanges = hasChanges;
    });
  }

  Future<bool> _confirmDiscardDraftChanges(BuildContext context) async {
    if (!_hasDraftChanges) return true;
    final bool? discard = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        content: const Text(
          'You have unsaved changes. Do you really want to discard them?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return discard ?? false;
  }

  void _setAdmin(bool isAdmin) {
    admin = isAdmin;
    _refreshDraftState(forceRebuild: true);
  }

  void _setCompPaid(DAUComp comp, bool isPaid) {
    final String? compKey = comp.dbkey;
    if (compKey == null) return;
    if (isPaid) {
      _paidCompKeys.add(compKey);
    } else {
      _paidCompKeys.remove(compKey);
    }
    _refreshDraftState(forceRebuild: true);
  }

  String _queuedMessage(String change) =>
      '$change is queued on this device. The server has not confirmed it yet; '
      'it will apply when the connection recovers.';

  /// Writes the edits and says how that ended, telling the admin when it did
  /// not end in a confirmed save.
  Future<_SaveOutcome> _saveTipper(BuildContext context) async {
    final tipperId = tipper.dbkey;
    if (tipperId == null) return _SaveOutcome.notSaved;
    try {
      await _writeTipperChanges(tipperId);
      return _SaveOutcome.saved;
    } on WriteNotConfirmedException catch (e) {
      log('Tipper $tipperId update is queued: $e');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 6),
            content: Text(_queuedMessage('Your change')),
          ),
        );
      }
      return _SaveOutcome.queued;
    } on IdentityFailure catch (e) {
      log('The server refused the change to tipper $tipperId: $e');
      if (context.mounted) {
        await _showMessage(context, adminFailureMessage(e));
      }
      return _SaveOutcome.notSaved;
    } on Exception catch (e) {
      log('Failed to update tipper $tipperId: $e');
      if (context.mounted) {
        await _showMessage(context, 'Failed to update Tipper record');
      }
      return _SaveOutcome.notSaved;
    }
  }

  /// Sends what was edited: name, email and role to the server, which checks
  /// them (a name another tipper has, an invalid email, the last
  /// administrator) and changes them together; then the paid competitions,
  /// which administrators still write directly.
  Future<void> _writeTipperChanges(String tipperId) async {
    final String newName = _tipperNameController.text;
    final String newEmail = _tipperEmailController.text;
    final bool nameChanged = newName != _originalName;
    final bool emailChanged = newEmail != _originalEmail;
    final bool roleChanged = admin != _originalAdmin;
    if (nameChanged || emailChanged || roleChanged) {
      final TipperRole role = admin ? TipperRole.admin : TipperRole.tipper;
      await di<IdentityService>().adminUpdateTipper(
        tipperId: tipperId,
        name: nameChanged ? newName : null,
        email: emailChanged ? newEmail : null,
        role: roleChanged ? role : null,
      );
    }

    if (!setEquals(_paidCompKeys, _originalPaidCompKeys)) {
      await tippersViewModel.updatePaidComps(tipperId, _paidCompKeys.toList());
      await tippersViewModel.saveBatchOfTipperChangesToDb(
        acknowledgementLimit: defaultWriteAcknowledgementLimit,
      );
    }
  }

  /// Shows [message] until the admin closes it.
  Future<void> _showMessage(BuildContext context, String message) async {
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        content: Text(message),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _onSavePressed(BuildContext context) async {
    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) return;

    setState(() {
      _manualSaveInProgress = true;
    });

    final _SaveOutcome outcome = await _saveTipper(context);
    if (!mounted) return;

    setState(() {
      _manualSaveInProgress = false;
    });

    if (outcome != _SaveOutcome.notSaved && context.mounted) {
      Navigator.of(context).pop(true);
    }
  }

  bool _isGodModeTipper(TippersViewModel viewModel) =>
      viewModel.inGodMode && viewModel.selectedTipper.dbkey == tipper.dbkey;

  /// God mode is not part of the tipper record, so it sits with Save in the
  /// floating controls as an action that takes effect at once, rather than
  /// among the fields waiting for Save. There is no god mode without a comp.
  AppGlassAction? _godModeAction(BuildContext context) {
    if (di<DAUCompsViewModel>().selectedDAUComp == null) return null;
    final TippersViewModel viewModel = di<TippersViewModel>();
    final bool isGodModeTipper = _isGodModeTipper(viewModel);
    return AppGlassAction.text(
      label: isGodModeTipper ? 'Exit God Mode' : 'God Mode',
      // Red, as the god mode banner and the god mode tipper's row are.
      colour: isGodModeTipper ? Colors.red : null,
      onPressed: _isBusy ? null : () => _onGodModePressed(context, viewModel),
    );
  }

  /// Turns god mode on for this tipper, or off if it is already on for them,
  /// then goes back to the tipper list.
  Future<void> _onGodModePressed(
    BuildContext context,
    TippersViewModel viewModel,
  ) async {
    final Tipper? authenticatedTipper = viewModel.authenticatedTipper;
    if (authenticatedTipper == null) return;
    final bool isGodModeTipper = _isGodModeTipper(viewModel);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState navigator = Navigator.of(context);

    if (!isGodModeTipper && authenticatedTipper.dbkey == tipper.dbkey) {
      messenger.showSnackBar(
        const SnackBar(
          backgroundColor: Colors.red,
          content: Text(
            'For technical reasons, admins cannot god mode themselves.\n\nAsk another admin to do it for you.',
          ),
        ),
      );
      return;
    }

    if (!await _confirmDiscardDraftChanges(context) || !mounted) return;

    final String? previousGodModeTipperName =
        viewModel.inGodMode && !isGodModeTipper
        ? viewModel.selectedTipper.name
        : null;
    setState(() {
      _godModeChangeInProgress = true;
    });

    if (!await _changeGodModeTipper(
      viewModel,
      isGodModeTipper ? authenticatedTipper : tipper,
      messenger,
    )) {
      return;
    }

    if (!mounted) return;
    if (previousGodModeTipperName != null) {
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text(
            'God mode changed from $previousGodModeTipperName to ${tipper.name}',
          ),
        ),
      );
    }
    navigator.pop();
  }

  /// Makes [godModeTipper] the selected tipper once their tips are loaded.
  /// Says so and stays on the page if that fails.
  Future<bool> _changeGodModeTipper(
    TippersViewModel viewModel,
    Tipper godModeTipper,
    ScaffoldMessengerState messenger,
  ) async {
    try {
      await viewModel.changeSelectedTipperAfterRefresh(
        godModeTipper,
        refreshSelectedTipperViewModels: () =>
            di<DAUCompsViewModel>().selectedTipperChanged(),
      );
      return true;
    } catch (error, stackTrace) {
      log(
        'TipperAdminEditPage: failed to change god mode tipper: $error',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() {
          _godModeChangeInProgress = false;
        });
      }
      messenger.showSnackBar(
        const SnackBar(
          backgroundColor: Colors.red,
          content: Text(
            'Could not refresh tips for god mode. Please try again.',
          ),
        ),
      );
      return false;
    }
  }

  /// Asks before discarding a draft when Back is pressed, then goes back.
  Future<void> _onPopInvoked(bool didPop, Object? result) async {
    if (didPop || !mounted || _isBusy) return;
    final navigator = Navigator.of(context);
    final bool shouldPop = await _confirmDiscardDraftChanges(context);
    if (!shouldPop || !mounted) return;
    setState(() {
      _allowPop = true;
    });
    navigator.pop(result);
  }

  /// Merge, god mode and Save, in the floating controls.
  List<AppGlassAction> _actions(BuildContext context) => [
    AppGlassAction.text(
      label: 'Merge',
      onPressed: _isBusy
          ? null
          : () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) =>
                    AdminTipperMergeEditPage(widget.tippersViewModel, tipper),
              ),
            ),
    ),
    ?_godModeAction(context),
    AppGlassAction(
      icon: _manualSaveInProgress ? Icons.hourglass_bottom : Icons.save,
      label: 'Save',
      onPressed: _canSave ? () => _onSavePressed(context) : null,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isBusy && (_allowPop || !_hasDraftChanges),
      onPopInvokedWithResult: _onPopInvoked,
      // Back is the floating control's maybePop, which the PopScope above holds
      // while a save runs and answers with the discard prompt.
      child: AppAdminPage(
        title: 'Edit Tipper',
        actions: _actions(context),
        // Scrolls to fit a short landscape screen; Save and Back float apart.
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              TipperDeletedNote(tipper: tipper),
              Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    TipperNameRow(
                      fieldKey: TipperAdminEditPage.nameFieldKey,
                      controller: _tipperNameController,
                      enabled: !_isBusy,
                      onSubmitted: _emailFocusNode.requestFocus,
                      onChanged: _refreshDraftState,
                      admin: admin,
                      onAdminChanged: _setAdmin,
                    ),
                    TipperEmailRow(
                      fieldKey: TipperAdminEditPage.emailFieldKey,
                      infoButtonKey: TipperAdminEditPage.emailInfoButtonKey,
                      controller: _tipperEmailController,
                      focusNode: _emailFocusNode,
                      enabled: !_isBusy,
                      sameAsLogon: _shouldCollapseLogon,
                      onChanged: () => _refreshDraftState(forceRebuild: true),
                    ),
                    TipperLoginRows(
                      logonFieldKey: TipperAdminEditPage.logonFieldKey,
                      lastLoginFieldKey: TipperAdminEditPage.lastLoginFieldKey,
                      logon: _tipperLogonController,
                      lastLogin: _tipperLastLoginController,
                      showLogon: !_shouldCollapseLogon,
                      enabled: !_isBusy,
                    ),
                    TipperPaidCompsTable(
                      comps: _compsFuture,
                      paidCompKeys: _paidCompKeys,
                      allPaid: tipper.isAnonymous,
                      onPaidChanged: _isBusy ? null : _setCompPaid,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
