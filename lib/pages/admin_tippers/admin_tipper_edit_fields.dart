import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:email_validator/email_validator.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

const TextStyle _labelStyle = TextStyle(fontWeight: FontWeight.bold);

/// A bold label beside a field that fills the rest of the row.
class TipperFieldRow extends StatelessWidget {
  /// [label] then [field], [gap] apart, followed by any [trailing] widgets.
  const TipperFieldRow({
    super.key,
    required this.label,
    required this.field,
    this.gap = 8,
    this.trailing = const <Widget>[],
  });

  /// The field's name, in bold.
  final String label;

  /// The field itself, which takes the space the label leaves.
  final Widget field;

  /// The space between the label and the field.
  final double gap;

  /// Anything after the field, such as a switch.
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Text(label, style: _labelStyle),
      if (gap > 0) SizedBox(width: gap),
      Expanded(child: field),
      ...trailing,
    ],
  );
}

/// The tipper's name, which must not be empty, beside whether they are an
/// administrator.
class TipperNameRow extends StatelessWidget {
  /// Edits [controller]'s name and the [admin] role.
  const TipperNameRow({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.enabled,
    required this.onSubmitted,
    required this.onChanged,
    required this.admin,
    required this.onAdminChanged,
  });

  /// The key of the text field itself, which tests read.
  final Key fieldKey;

  /// The name being edited.
  final TextEditingController controller;

  /// Whether the field can be edited; not while the page is busy.
  final bool enabled;

  /// Moves on from the name.
  final VoidCallback onSubmitted;

  /// Called on every edit.
  final VoidCallback onChanged;

  /// Whether the tipper is an administrator.
  final bool admin;

  /// Turns the administrator role on or off.
  final ValueChanged<bool> onAdminChanged;

  @override
  Widget build(BuildContext context) => TipperFieldRow(
    label: 'Name:',
    field: TextFormField(
      key: fieldKey,
      enabled: enabled,
      controller: controller,
      decoration: const InputDecoration(hintText: 'Tipper name'),
      onFieldSubmitted: (_) => onSubmitted(),
      validator: (String? value) => (value == null || value.isEmpty)
          ? 'Please enter a tipper name'
          : null,
      onChanged: (_) => onChanged(),
    ),
    trailing: [TipperAdminSwitch(value: admin, onChanged: onAdminChanged)],
  );
}

/// The tipper's email for communications, which must be a valid address.
class TipperEmailRow extends StatelessWidget {
  /// Edits [controller]'s email.
  const TipperEmailRow({
    super.key,
    required this.fieldKey,
    required this.infoButtonKey,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.sameAsLogon,
    required this.onChanged,
  });

  /// The key of the text field itself, which tests read.
  final Key fieldKey;

  /// The key of the info button shown when the email is the logon.
  final Key infoButtonKey;

  /// The email being edited.
  final TextEditingController controller;

  /// The field's focus, which the name field moves on to.
  final FocusNode focusNode;

  /// Whether the field can be edited; not while the page is busy.
  final bool enabled;

  /// Whether the email is the logon, so the logon row is hidden and an info
  /// button explains why.
  final bool sameAsLogon;

  /// Called on every edit.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => TipperFieldRow(
    label: 'Email:',
    field: TextFormField(
      key: fieldKey,
      focusNode: focusNode,
      enabled: enabled,
      controller: controller,
      decoration: InputDecoration(
        hintText: 'Email for communications',
        suffixIcon: sameAsLogon
            ? TipperEmailInfoButton(buttonKey: infoButtonKey)
            : null,
      ),
      validator: (String? value) =>
          (value == null || !EmailValidator.validate(value))
          ? 'Please enter a valid email'
          : null,
      onChanged: (_) => onChanged(),
    ),
  );
}

/// Whether the tipper is a DAU administrator.
class TipperAdminSwitch extends StatelessWidget {
  /// The switch, on when [value] is true.
  const TipperAdminSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  /// Whether the tipper is an administrator.
  final bool value;

  /// Turns the role on or off.
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const SizedBox(width: 12),
      const Text('DAU\nAdmin:', style: _labelStyle),
      Switch(
        value: value,
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? Colors.orange : null,
        ),
        onChanged: onChanged,
      ),
    ],
  );
}

/// A field shown for information: read-only, with no border.
class TipperReadOnlyField extends StatelessWidget {
  /// Shows [controller]'s text, with [hintText] when it is empty.
  const TipperReadOnlyField({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.hintText,
    required this.enabled,
  });

  /// The key of the text field itself, which tests read.
  final Key fieldKey;

  /// The text shown.
  final TextEditingController controller;

  /// What the field holds, shown when it is empty.
  final String hintText;

  /// Whether the field is enabled; it is greyed while the page is busy.
  final bool enabled;

  @override
  Widget build(BuildContext context) => TextFormField(
    key: fieldKey,
    enabled: enabled,
    readOnly: true,
    controller: controller,
    decoration: InputDecoration(
      hintText: hintText,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
    ),
  );
}

/// The tipper's logon, unless it is the same as their email, and when they
/// last logged in: both for information only.
class TipperLoginRows extends StatelessWidget {
  /// The rows for [logon] and [lastLogin].
  const TipperLoginRows({
    super.key,
    required this.logonFieldKey,
    required this.lastLoginFieldKey,
    required this.logon,
    required this.lastLogin,
    required this.showLogon,
    required this.enabled,
  });

  /// The key of the logon's text field, which tests read.
  final Key logonFieldKey;

  /// The key of the last login's text field, which tests read.
  final Key lastLoginFieldKey;

  /// The logon email.
  final TextEditingController logon;

  /// When the tipper last logged in.
  final TextEditingController lastLogin;

  /// Whether the logon row is shown; not when it is the same as the email.
  final bool showLogon;

  /// Whether the fields are enabled; they are greyed while the page is busy.
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (showLogon)
        TipperFieldRow(
          label: 'Logon:',
          gap: 0,
          field: TipperReadOnlyField(
            fieldKey: logonFieldKey,
            controller: logon,
            hintText: 'Email for logon',
            enabled: enabled,
          ),
        ),
      TipperFieldRow(
        label: 'Last\nLogin:',
        field: TipperReadOnlyField(
          fieldKey: lastLoginFieldKey,
          controller: lastLogin,
          hintText: 'Last login time',
          enabled: enabled,
        ),
      ),
    ],
  );
}

/// Explains why there is no logon row: the logon is the same as the email.
class TipperEmailInfoButton extends StatelessWidget {
  /// An info button that opens the explanation.
  const TipperEmailInfoButton({super.key, required this.buttonKey});

  /// The key of the icon button itself, which tests tap.
  final Key buttonKey;

  @override
  Widget build(BuildContext context) => IconButton(
    key: buttonKey,
    icon: const Icon(Icons.info_outline, size: 18),
    tooltip: 'Email info',
    onPressed: () => unawaited(
      showDialog<void>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          content: const Text('Login and communications emails are the same'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Says when [tipper] deleted their account, if they did.
class TipperDeletedNote extends StatelessWidget {
  /// The note for [tipper], or nothing if their account is not deleted.
  const TipperDeletedNote({super.key, required this.tipper});

  /// The tipper the page edits.
  final Tipper tipper;

  @override
  Widget build(BuildContext context) {
    final DateTime? deleted = tipper.accountDeletedUTC;
    if (deleted == null) return const SizedBox.shrink();
    final DateTime? joined = tipper.acctCreatedUTC;
    final String joinedClause = joined == null
        ? ''
        : ', having joined on ${DateFormat('dd MMM yy').format(joined.toLocal())}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        'This person deleted their account on '
        '${DateFormat('dd MMM yy').format(deleted.toLocal())}'
        '$joinedClause. '
        'Their name, email address and photo were removed; their '
        'tips and scores are kept.',
        key: const ValueKey('account-deleted-note'),
        style: _labelStyle,
      ),
    );
  }
}

/// Every competition, in reverse order of name, with a tick for each the tipper has
/// paid for.
class TipperPaidCompsTable extends StatelessWidget {
  /// The table of [comps], ticked from [paidCompKeys].
  const TipperPaidCompsTable({
    super.key,
    required this.comps,
    required this.paidCompKeys,
    required this.allPaid,
    required this.onPaidChanged,
  });

  /// The competitions, fetched once by the page.
  final Future<List<DAUComp>> comps;

  /// The keys of the competitions ticked as paid.
  final Set<String> paidCompKeys;

  /// Whether every competition shows as paid, as it does for an anonymous
  /// tipper.
  final bool allPaid;

  /// Ticks or unticks a competition, or null while the page is busy.
  final void Function(DAUComp comp, bool isPaid)? onPaidChanged;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<DAUComp>>(
    future: comps,
    builder: (BuildContext context, AsyncSnapshot<List<DAUComp>> snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return Center(
          child: CircularProgressIndicator(color: League.nrl.colour),
        );
      }
      final comps = snapshot.data;
      if (comps == null || comps.isEmpty) {
        return const Text('No Records');
      }
      comps.sort(
        (a, b) => b.name.toLowerCase().compareTo(a.name.toLowerCase()),
      );
      final onPaidChanged = this.onPaidChanged;
      // Centred across the page, as the form is.
      return Center(
        child: Column(
          children: [
            const Text(
              'Select the competitions this tipper has paid for:',
              style: _labelStyle,
            ),
            DataTable(
              sortColumnIndex: 1,
              sortAscending: true,
              columns: const [
                DataColumn(label: Text('Paid')),
                DataColumn(label: Text('Competition Name')),
              ],
              rows: [
                for (final comp in comps)
                  DataRow(
                    cells: [
                      DataCell(
                        Checkbox(
                          value: allPaid || paidCompKeys.contains(comp.dbkey),
                          onChanged: onPaidChanged == null
                              ? null
                              : (bool? value) =>
                                    onPaidChanged(comp, value ?? false),
                        ),
                      ),
                      DataCell(Text(comp.name)),
                    ],
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
