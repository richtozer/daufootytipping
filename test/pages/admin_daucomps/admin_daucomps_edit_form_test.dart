import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_form.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockDAUCompsViewModel extends Mock implements DAUCompsViewModel {}

void main() {
  Future<void> pumpForm(
    WidgetTester tester,
    DAUComp? comp, {
    GlobalKey<FormState>? formKey,
    String cutoffText = '',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AdminDaucompsEditForm(
              formKey: formKey ?? GlobalKey<FormState>(),
              daucomp: comp,
              daucompNameController: TextEditingController(),
              daucompAflJsonURLController: TextEditingController(),
              daucompNrlJsonURLController: TextEditingController(),
              nrlRegularCompEndDateController: TextEditingController(
                text: cutoffText,
              ),
              aflRegularCompEndDateController: TextEditingController(
                text: cutoffText,
              ),
              dauCompsViewModel: _MockDAUCompsViewModel(),
              onFormInteracted: () {},
              isLocallyMarkedActive: false,
              onActiveStatusChangedLocally: (_) {},
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('creating a comp asks for no cutoffs: the first download sets '
      'them from the fixture', (tester) async {
    await pumpForm(tester, null);

    expect(find.textContaining('Regular Comp Cutoff'), findsNothing);
  });

  DAUComp existingComp() => DAUComp(
    dbkey: 'comp-2027',
    name: 'DAU 2027',
    aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
    nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
    daurounds: [],
  );

  testWidgets('an existing comp still has both cutoffs to edit', (
    tester,
  ) async {
    await pumpForm(tester, existingComp());

    expect(find.textContaining('Regular Comp Cutoff'), findsNWidgets(2));
  });

  testWidgets('a cutoff year past the date range fails validation instead '
      'of throwing', (tester) async {
    final formKey = GlobalKey<FormState>();
    await pumpForm(
      tester,
      existingComp(),
      formKey: formKey,
      cutoffText: '280000-01-01',
    );

    expect(formKey.currentState?.validate(), isFalse);
    await tester.pump();

    expect(find.text('Invalid date format'), findsNWidgets(2));
  });
}
