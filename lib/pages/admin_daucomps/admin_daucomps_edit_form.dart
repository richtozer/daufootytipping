import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';

class AdminDaucompsEditForm extends StatelessWidget {
  final GlobalKey<FormState> formKey;
  final DAUComp? daucomp;
  final TextEditingController daucompNameController;
  final TextEditingController daucompAflJsonURLController;
  final TextEditingController daucompNrlJsonURLController;
  final TextEditingController nrlRegularCompEndDateController;
  final TextEditingController aflRegularCompEndDateController;

  /// The edit page's own view model, for the comp being edited.
  final DAUCompsViewModel dauCompsViewModel;
  final VoidCallback onFormInteracted;
  final bool isLocallyMarkedActive; // New
  final Function(bool newValue) onActiveStatusChangedLocally; // New

  const AdminDaucompsEditForm({
    super.key,
    required this.formKey,
    required this.daucomp,
    required this.daucompNameController,
    required this.daucompAflJsonURLController,
    required this.daucompNrlJsonURLController,
    required this.nrlRegularCompEndDateController,
    required this.aflRegularCompEndDateController,
    required this.dauCompsViewModel,
    required this.onFormInteracted,
    required this.isLocallyMarkedActive, // New
    required this.onActiveStatusChangedLocally, // New
  });

  @override
  Widget build(BuildContext context) {
    final existingComp = daucomp;
    return Form(
      key: formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _NameRow(
            controller: daucompNameController,
            showActiveSwitch: existingComp != null,
            isActive: isLocallyMarkedActive,
            onActiveChanged: onActiveStatusChangedLocally,
          ),
          const _BoldText('NRL json URL:'),
          _UrlField(
            controller: daucompNrlJsonURLController,
            emptyMessage: 'Please enter a NRL fixture link',
          ),
          const _BoldText('AFL json URL:'),
          _UrlField(
            controller: daucompAflJsonURLController,
            emptyMessage: 'Please enter a AFL fixture link',
          ),
          // A new comp's first download sets its cutoffs from the fixture.
          if (existingComp != null) ...[
            _CutoffRow(
              label: 'NRL Regular Comp Cutoff: ',
              controller: nrlRegularCompEndDateController,
              savedCutoff: existingComp.nrlRegularCompEndDateUTC,
              onChanged: onFormInteracted,
            ),
            _CutoffRow(
              label: 'AFL Regular Comp Cutoff: ',
              controller: aflRegularCompEndDateController,
              savedCutoff: existingComp.aflRegularCompEndDateUTC,
              onChanged: onFormInteracted,
            ),
          ],
          const SizedBox(height: 20.0),
          if (existingComp == null)
            const _BoldText(
              'Save downloads the fixture and sets each league\'s regular '
              'comp cutoff from it. Open the comp again from the list to check '
              'its rounds and cutoffs, and change a cutoff there if the '
              'regular comp fixture changes.',
            ),
        ],
      ),
    );
  }
}

/// The pattern a cutoff is shown and typed in.
const String _cutoffPattern = 'yyyy-MM-dd';

/// A label in bold.
class _BoldText extends StatelessWidget {
  const _BoldText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(fontWeight: FontWeight.bold));
}

/// The comp's name, with the active switch before it for an existing comp.
class _NameRow extends StatelessWidget {
  const _NameRow({
    required this.controller,
    required this.showActiveSwitch,
    required this.isActive,
    required this.onActiveChanged,
  });

  final TextEditingController controller;
  final bool showActiveSwitch;
  final bool isActive;
  final ValueChanged<bool> onActiveChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (showActiveSwitch) ...[
          const _BoldText('Active\nComp:'),
          Switch(value: isActive, onChanged: onActiveChanged),
          const SizedBox(width: 10),
        ],
        const _BoldText('Name: '),
        Expanded(
          child: TextFormField(
            controller: controller,
            decoration: const InputDecoration(
              hintText: 'DAU Comp name',
              isDense: true,
            ),
            validator: (String? value) {
              if (value == null || value.isEmpty) {
                return 'Please enter a DAU Comp name';
              }
              return null;
            },
          ),
        ),
      ],
    );
  }
}

/// A league's fixture URL, which must not be empty.
class _UrlField extends StatelessWidget {
  const _UrlField({required this.controller, required this.emptyMessage});

  final TextEditingController controller;

  /// What the field says when it is left empty.
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextFormField(
            style: const TextStyle(fontSize: 14),
            decoration: const InputDecoration(
              hintText: 'enter URL here',
              isDense: true,
            ),
            controller: controller,
            validator: (String? value) {
              if (value == null || value.isEmpty) {
                return emptyMessage;
              }
              return null;
            },
          ),
        ),
      ],
    );
  }
}

/// A league's regular comp cutoff: picked from a calendar, cleared with a
/// button, or typed. Empty means not set.
class _CutoffRow extends StatelessWidget {
  const _CutoffRow({
    required this.label,
    required this.controller,
    required this.savedCutoff,
    required this.onChanged,
  });

  final String label;
  final TextEditingController controller;

  /// The comp's stored cutoff, where the calendar opens; today when unset.
  final DateTime? savedCutoff;

  /// Called after the calendar or the clear button changes the cutoff.
  final VoidCallback onChanged;

  Future<void> _pickDate(BuildContext context) async {
    FocusScope.of(context).requestFocus(FocusNode());
    DateTime? date = await showDatePicker(
      context: context,
      initialDate: savedCutoff ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date != null) {
      controller.text = DateFormat(_cutoffPattern).format(date);
      onChanged();
    }
  }

  static String? _validate(String? value) {
    if (value != null && value.isNotEmpty) {
      try {
        DateFormat(_cutoffPattern).parse(value);
      } on FormatException {
        return 'Invalid date format';
      } on ArgumentError {
        // A year past DateTime's range, such as 280000.
        return 'Invalid date format';
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _BoldText(label),
        Expanded(
          child: TextFormField(
            controller: controller,
            decoration: const InputDecoration(
              hintText: 'not set',
              isDense: true,
            ),
            onTap: () => _pickDate(context),
            validator: _validate,
          ),
        ),
        IconButton(
          icon: const Icon(Icons.clear),
          onPressed: () {
            controller.clear();
            onChanged();
          },
        ),
      ],
    );
  }
}
