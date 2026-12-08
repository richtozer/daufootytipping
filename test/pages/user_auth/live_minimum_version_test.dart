import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/pages/user_auth/app_version_gate.dart';
import 'package:daufootytipping/pages/user_auth/user_auth_upgate_app_widget.dart';
import 'package:daufootytipping/view_models/app_controls_viewmodel.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/widgets/app_nav/app_controls_observer.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

class _Database extends Mock implements DatabaseReference {}

class _Event extends Mock implements DatabaseEvent {}

class _Snapshot extends Mock implements DataSnapshot {}

void main() {
  late StreamController<DatabaseEvent> events;
  late ConfigViewModel config;
  late GlobalKey<NavigatorState> navigator;
  late AppControlsViewModel controls;

  setUp(() {
    final db = _Database();
    events = StreamController<DatabaseEvent>.broadcast();
    when(() => db.onValue).thenAnswer((_) => events.stream);
    config = ConfigViewModel(db: db);
    navigator = GlobalKey<NavigatorState>();
    controls = AppControlsViewModel();
  });

  tearDown(() async {
    config.dispose();
    controls.dispose();
    await events.close();
  });

  Future<void> setMinimum(WidgetTester tester, Object? value) async {
    final snapshot = _Snapshot();
    final missing = _Snapshot();
    when(() => snapshot.exists).thenReturn(true);
    when(() => snapshot.value).thenReturn({
      p.createLinkedTipperKey: false,
      p.currentDAUCompKey: 'test-comp',
      p.minAppVersionKey: ?value,
    });
    when(() => snapshot.child(any())).thenReturn(missing);
    final event = _Event();
    when(() => event.snapshot).thenReturn(snapshot);
    events.add(event);
    await tester.pump();
    await tester.pump();
  }

  Future<void> openApp(
    WidgetTester tester, {
    Future<String> Function()? readVersion,
  }) async {
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: config,
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [AppControlsObserver(controls)],
          builder: (_, child) => AppVersionGate(
            readInstalledVersion: readVersion ?? () async => '1.4.1',
            child: child ?? fail('MaterialApp built no child'),
          ),
          home: const Scaffold(body: Text('Tips')),
        ),
      ),
    );
  }

  for (final invalid in [false, true]) {
    testWidgets(
      'a ${invalid ? 'malformed' : 'raised'} minimum blocks an open page and dialog',
      (tester) async {
        await openApp(tester);
        await setMinimum(tester, '1.4.1');
        (navigator.currentState ?? fail('No navigator state')).push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Game details')),
          ),
        );
        await tester.pumpAndSettle();
        unawaited(
          showDialog<void>(
            context: tester.element(find.text('Game details')),
            builder: (_) => const AlertDialog(content: Text('Pending edit')),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Pending edit'), findsOneWidget);
        await setMinimum(tester, invalid ? 'broken' : '1.4.2+723');
        expect(find.text('Pending edit'), findsNothing);
        expect(navigator.currentState, isNull);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(
          invalid
              ? find.textContaining('configured incorrectly')
              : find.byType(UnsupportedVersionMessage),
          findsOneWidget,
        );
        expect(find.text('Game details'), findsNothing);
        await setMinimum(tester, '1.4');
        expect(find.text('Tips'), findsOneWidget);
        expect(controls.pageDepth, 1);
        expect(controls.overlayOnTop, isFalse);
      },
    );
  }

  testWidgets('invalid values keep access blocked until corrected or removed', (
    tester,
  ) async {
    await openApp(tester);
    await setMinimum(tester, '2');
    expect(find.byType(UnsupportedVersionMessage), findsOneWidget);
    for (final invalid in <Object>['1.4.1.1', 'bad', ' ', 'null', false, 141]) {
      await setMinimum(tester, invalid);
      expect(find.textContaining('configured incorrectly'), findsOneWidget);
      expect(find.text('Tips'), findsNothing);
    }
    await setMinimum(tester, null);
    expect(find.text('Tips'), findsOneWidget);
    await setMinimum(tester, '1.4.1+724');
    expect(find.text('Tips'), findsOneWidget);
  });

  testWidgets('a pending or failed package lookup blocks and can be retried', (
    tester,
  ) async {
    final pending = Completer<String>();
    var reads = 0;
    await openApp(
      tester,
      readVersion: () =>
          ++reads == 1 ? pending.future : Future.value('1.4.1-beta.2'),
    );
    await setMinimum(tester, '1.4.2');
    expect(find.text('Tips'), findsNothing);
    await setMinimum(tester, '1.4.1');
    pending.completeError(StateError('Unavailable'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Tips'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byType(UnsupportedVersionMessage), findsOneWidget);
    await setMinimum(tester, '1.4.1-beta.1');
    expect(find.text('Tips'), findsOneWidget);
  });
}
