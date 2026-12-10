import 'dart:async';

import 'package:daufootytipping/pages/user_auth/user_auth_alias_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a test's dialog was asked to do.
class _Calls {
  final List<String> submitted = [];
  int cancels = 0;
}

void main() {
  late _Calls calls;

  setUp(() => calls = _Calls());

  /// Opens the dialog over a home page, the way the sign-in page does.
  Future<void> openDialog(
    WidgetTester tester, {
    Future<bool> Function(String alias)? submit,
    String? Function()? aliasError,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (_) => NewTipperAliasDialog(
                submitAlias: (alias) {
                  calls.submitted.add(alias);
                  return (submit ?? (_) async => true)(alias);
                },
                aliasError: aliasError ?? () => null,
                onCancel: () async => calls.cancels++,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester, String alias) async {
    await tester.enterText(find.byType(TextField), alias);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  testWidgets('asks for an alias, with the field focused', (tester) async {
    await openDialog(tester);

    expect(find.text('New Tipper Alias'), findsOneWidget);
    expect(find.textContaining('pick a unique tipper alias'), findsOneWidget);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.autofocus, isTrue);
    expect(field.textCapitalization, TextCapitalization.words);
    expect(field.decoration?.labelText, 'Tipper Alias');
    expect(field.decoration?.hintText, 'e.g. The Oracle');
  });

  testWidgets('an accepted alias closes it, sent trimmed', (tester) async {
    await openDialog(tester);

    await save(tester, '  The Oracle  ');

    expect(calls.submitted, ['The Oracle']);
    expect(find.byType(NewTipperAliasDialog), findsNothing);
  });

  testWidgets('an empty alias is not sent', (tester) async {
    await openDialog(tester);

    await save(tester, '   ');

    expect(find.text('Alias cannot be empty.'), findsOneWidget);
    final error = tester.widget<Text>(find.text('Alias cannot be empty.'));
    expect(error.style?.color, Colors.red);
    expect(calls.submitted, isEmpty);
  });

  testWidgets('a one letter alias is not sent', (tester) async {
    await openDialog(tester);

    await save(tester, 'A');

    expect(
      find.text('Alias must be at least 2 characters long.'),
      findsOneWidget,
    );
    expect(calls.submitted, isEmpty);
  });

  testWidgets('a two letter alias is sent', (tester) async {
    await openDialog(tester);

    await save(tester, 'AB');

    expect(calls.submitted, ['AB']);
  });

  testWidgets('a refused alias shows why and stays open', (tester) async {
    // The controller sets the reason while it answers, so it is read after.
    String? reason;
    await openDialog(
      tester,
      submit: (_) async {
        await Future<void>.value();
        reason = 'That alias is taken.';
        return false;
      },
      aliasError: () => reason,
    );

    await save(tester, 'The Oracle');

    expect(find.text('That alias is taken.'), findsOneWidget);
    expect(find.byType(NewTipperAliasDialog), findsOneWidget);
  });

  testWidgets('a refusal with no reason says it failed', (tester) async {
    await openDialog(tester, submit: (_) async => false);

    await save(tester, 'The Oracle');

    expect(find.text('Failed to create tipper.'), findsOneWidget);
  });

  testWidgets('an error sending the alias is shown, and it stays open', (
    tester,
  ) async {
    // As the sign-in page's callback does when sign-in has ended, it throws
    // before it returns a future.
    await openDialog(
      tester,
      submit: (_) => throw StateError('Sign-in has ended.'),
    );

    await save(tester, 'The Oracle');

    expect(find.text('Bad state: Sign-in has ended.'), findsOneWidget);
    expect(find.byType(NewTipperAliasDialog), findsOneWidget);
  });

  testWidgets('a new error replaces the last one', (tester) async {
    await openDialog(tester, submit: (_) async => false);

    await save(tester, 'A');
    await save(tester, 'The Oracle');

    expect(find.text('Failed to create tipper.'), findsOneWidget);
    expect(
      find.text('Alias must be at least 2 characters long.'),
      findsNothing,
    );
  });

  testWidgets('an alias accepted after a refusal closes it', (tester) async {
    final answers = [false, true];
    await openDialog(tester, submit: (_) async => answers.removeAt(0));

    await save(tester, 'Taken');
    expect(find.text('Failed to create tipper.'), findsOneWidget);
    await save(tester, 'The Oracle');

    expect(calls.submitted, ['Taken', 'The Oracle']);
    expect(find.byType(NewTipperAliasDialog), findsNothing);
  });

  group('an answer that comes after Cancel is ignored', () {
    /// Saves, cancels while the server is answering, then lets [answer] end.
    Future<int> cancelMidSave(
      WidgetTester tester,
      void Function(Completer<bool> answer) end,
    ) async {
      final answer = Completer<bool>();
      var reasonReads = 0;
      await openDialog(
        tester,
        submit: (_) => answer.future,
        aliasError: () {
          reasonReads++;
          return null;
        },
      );
      await tester.enterText(find.byType(TextField), 'The Oracle');
      await tester.tap(find.text('Save'));
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      end(answer);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('open'), findsOneWidget);
      expect(calls.cancels, 1);
      return reasonReads;
    }

    testWidgets('a refusal', (tester) async {
      expect(
        await cancelMidSave(tester, (answer) => answer.complete(false)),
        0,
      );
    });

    testWidgets('an error', (tester) async {
      await cancelMidSave(
        tester,
        (answer) => answer.completeError(StateError('too late')),
      );
    });
  });

  testWidgets('Cancel closes it, then signs out', (tester) async {
    bool? dialogOpenAtSignOut;
    late BuildContext homeContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            homeContext = context;
            return TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => NewTipperAliasDialog(
                  submitAlias: (_) async => true,
                  aliasError: () => null,
                  onCancel: () async =>
                      dialogOpenAtSignOut = Navigator.of(homeContext).canPop(),
                ),
              ),
              child: const Text('open'),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(NewTipperAliasDialog), findsNothing);
    expect(dialogOpenAtSignOut, isFalse);
  });

  testWidgets('Cancel signs out once', (tester) async {
    await openDialog(tester);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(calls.cancels, 1);
    expect(calls.submitted, isEmpty);
  });
}
