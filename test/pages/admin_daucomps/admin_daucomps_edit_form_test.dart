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

  group('each part of the form', () {
    late TextEditingController name;
    late TextEditingController nrlUrl;
    late TextEditingController aflUrl;
    late TextEditingController nrlCutoff;
    late TextEditingController aflCutoff;
    late GlobalKey<FormState> formKey;
    late int interactions;
    late List<bool> activeChanges;

    final nrlDate = DateTime.utc(2027, 8, 30);
    final aflDate = DateTime.utc(2027, 9, 6);

    DAUComp compWithCutoffs({bool withDates = true}) => DAUComp(
      dbkey: 'comp-2027',
      name: 'DAU 2027',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      nrlRegularCompEndDateUTC: withDates ? nrlDate : null,
      aflRegularCompEndDateUTC: withDates ? aflDate : null,
      daurounds: [],
    );

    Future<void> pump(
      WidgetTester tester,
      DAUComp? comp, {
      bool active = false,
    }) async {
      name = TextEditingController();
      nrlUrl = TextEditingController();
      aflUrl = TextEditingController();
      nrlCutoff = TextEditingController(text: '2027-01-01');
      aflCutoff = TextEditingController(text: '2027-01-02');
      formKey = GlobalKey<FormState>();
      interactions = 0;
      activeChanges = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AdminDaucompsEditForm(
                formKey: formKey,
                daucomp: comp,
                daucompNameController: name,
                daucompAflJsonURLController: aflUrl,
                daucompNrlJsonURLController: nrlUrl,
                nrlRegularCompEndDateController: nrlCutoff,
                aflRegularCompEndDateController: aflCutoff,
                dauCompsViewModel: _MockDAUCompsViewModel(),
                onFormInteracted: () => interactions++,
                isLocallyMarkedActive: active,
                onActiveStatusChangedLocally: activeChanges.add,
              ),
            ),
          ),
        ),
      );
    }

    Finder fieldFor(TextEditingController controller) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.controller == controller,
    );

    Finder formFieldFor(TextEditingController controller) => find.ancestor(
      of: fieldFor(controller),
      matching: find.byType(TextFormField),
    );

    /// Whether [label] sits directly above the field for [controller].
    void expectLabelAbove(
      WidgetTester tester,
      String label,
      TextEditingController controller,
    ) {
      final labelBottom = tester.getBottomLeft(find.text(label)).dy;
      final fieldTop = tester.getTopLeft(fieldFor(controller)).dy;
      expect(fieldTop, greaterThanOrEqualTo(labelBottom), reason: label);
      expect(fieldTop - labelBottom, lessThan(10), reason: label);
    }

    Future<void> validate(WidgetTester tester) async {
      formKey.currentState?.validate();
      await tester.pump();
    }

    testWidgets('an existing comp shows its active switch, which reports '
        'each change', (tester) async {
      await pump(tester, compWithCutoffs(), active: true);

      expect(find.text('Active\nComp:'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      await tester.tap(find.byType(Switch));
      expect(activeChanges, [false]);
    });

    testWidgets('a new comp has no active switch, and says how its cutoffs '
        'are set', (tester) async {
      await pump(tester, null);

      expect(find.byType(Switch), findsNothing);
      expect(find.text('Active\nComp:'), findsNothing);
      expect(find.textContaining('Save downloads the fixture'), findsOneWidget);
    });

    testWidgets('an existing comp does not repeat how a new comp\'s cutoffs '
        'are set', (tester) async {
      await pump(tester, compWithCutoffs());

      expect(find.textContaining('Save downloads the fixture'), findsNothing);
    });

    testWidgets('the labels are bold', (tester) async {
      await pump(tester, compWithCutoffs());

      for (final label in [
        'Active\nComp:',
        'Name: ',
        'NRL json URL:',
        'AFL json URL:',
        'NRL Regular Comp Cutoff: ',
        'AFL Regular Comp Cutoff: ',
      ]) {
        expect(
          tester.widget<Text>(find.text(label)).style?.fontWeight,
          FontWeight.bold,
          reason: label,
        );
      }
    });

    testWidgets('each required field names what is missing', (tester) async {
      await pump(tester, null);
      await validate(tester);

      for (final (controller, message) in [
        (name, 'Please enter a DAU Comp name'),
        (nrlUrl, 'Please enter a NRL fixture link'),
        (aflUrl, 'Please enter a AFL fixture link'),
      ]) {
        expect(
          find.descendant(
            of: formFieldFor(controller),
            matching: find.text(message),
          ),
          findsOneWidget,
          reason: message,
        );
      }
      expect(
        tester
            .widget<Text>(find.textContaining('Save downloads the fixture'))
            .style
            ?.fontWeight,
        FontWeight.bold,
      );
    });

    testWidgets('each field writes to its own controller, and a filled form '
        'is valid', (tester) async {
      await pump(tester, compWithCutoffs());

      await tester.enterText(fieldFor(name), 'DAU 2027');
      await tester.enterText(fieldFor(nrlUrl), 'https://example.com/nrl');
      await tester.enterText(fieldFor(aflUrl), 'https://example.com/afl');
      expect(
        (name.text, nrlUrl.text, aflUrl.text),
        ('DAU 2027', 'https://example.com/nrl', 'https://example.com/afl'),
      );
      expect(formKey.currentState?.validate(), isTrue);
      expectLabelAbove(tester, 'NRL json URL:', nrlUrl);
      expectLabelAbove(tester, 'AFL json URL:', aflUrl);
    });

    for (final league in ['NRL', 'AFL']) {
      TextEditingController cutoff() => league == 'NRL' ? nrlCutoff : aflCutoff;
      TextEditingController other() => league == 'NRL' ? aflCutoff : nrlCutoff;
      final index = league == 'NRL' ? 0 : 1;

      testWidgets('the $league cutoff rejects only its own bad date', (
        tester,
      ) async {
        await pump(tester, compWithCutoffs());
        await tester.enterText(fieldFor(name), 'DAU 2027');
        await tester.enterText(fieldFor(nrlUrl), 'u');
        await tester.enterText(fieldFor(aflUrl), 'u');
        await tester.enterText(fieldFor(cutoff()), 'not a date');
        await validate(tester);

        expect(find.text('Invalid date format'), findsOneWidget);
        expect(
          find.descendant(
            of: find.ancestor(
              of: fieldFor(cutoff()),
              matching: find.byType(TextFormField),
            ),
            matching: find.text('Invalid date format'),
          ),
          findsOneWidget,
        );
        expect(
          find.ancestor(
            of: fieldFor(cutoff()),
            matching: find.ancestor(
              of: find.text('$league Regular Comp Cutoff: '),
              matching: find.byType(Row),
            ),
          ),
          findsOneWidget,
          reason: 'the label is in the same row as its field',
        );

        await tester.enterText(fieldFor(cutoff()), '');
        expect(formKey.currentState?.validate(), isTrue);
      });

      testWidgets('picking a $league cutoff starts at the comp\'s own date '
          'and fills in the date picked', (tester) async {
        await pump(tester, compWithCutoffs());
        await tester.tap(fieldFor(cutoff()));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();

        final expected = league == 'NRL' ? '2027-08-30' : '2027-09-06';
        expect(cutoff().text, expected);
        expect(other().text, league == 'NRL' ? '2027-01-02' : '2027-01-01');
        expect(interactions, 1);
      });

      testWidgets('picking a $league cutoff for a comp without one starts at '
          'today', (tester) async {
        String day(DateTime date) =>
            '${date.year.toString().padLeft(4, '0')}-'
            '${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}';
        await pump(tester, compWithCutoffs(withDates: false));
        final before = day(DateTime.now());
        await tester.tap(fieldFor(cutoff()));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();

        // Either side of midnight, should the test run across it.
        expect(cutoff().text, anyOf(before, day(DateTime.now())));
        expect(interactions, 1);
      });

      testWidgets('after the $league calendar closes no text field has the '
          'focus, so no keyboard opens', (tester) async {
        await pump(tester, compWithCutoffs());
        await tester.tap(fieldFor(name));
        await tester.pump();
        await tester.tap(fieldFor(cutoff()));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        for (final controller in [name, nrlUrl, aflUrl, nrlCutoff, aflCutoff]) {
          expect(
            tester
                .widget<EditableText>(
                  find.descendant(
                    of: fieldFor(controller),
                    matching: find.byType(EditableText),
                  ),
                )
                .focusNode
                .hasFocus,
            isFalse,
          );
        }
      });

      testWidgets('cancelling the $league date picker changes nothing', (
        tester,
      ) async {
        await pump(tester, compWithCutoffs());
        final before = cutoff().text;
        await tester.tap(fieldFor(cutoff()));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        expect(cutoff().text, before);
        expect(interactions, 0);
      });

      testWidgets('clearing the $league cutoff empties only it', (
        tester,
      ) async {
        await pump(tester, compWithCutoffs());
        final otherBefore = other().text;
        await tester.tap(find.byIcon(Icons.clear).at(index));

        expect(cutoff().text, isEmpty);
        expect(other().text, otherBefore);
        expect(interactions, 1);
      });
    }
  });
}
