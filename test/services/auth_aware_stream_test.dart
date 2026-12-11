import 'dart:async';

import 'package:daufootytipping/services/auth_aware_stream.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake upstream listener source: counts how often it is opened and closed, and
/// lets the test push events and errors into whichever listener is open.
class _Source {
  int opened = 0;
  int cancelled = 0;
  StreamController<int>? current;

  /// The stream that is open now: the test needs one to have been opened.
  StreamController<int> get live =>
      current ?? fail('No source stream has been opened');
  bool failToOpen = false;

  /// Every stream opened so far, oldest first.
  final List<StreamController<int>> all = [];

  /// Whether the streams opened from now on keep delivering after being
  /// cancelled, as a misbehaving listener might.
  bool ignoreCancel = false;

  Stream<int> open() {
    if (failToOpen) {
      throw StateError('cannot open');
    }
    opened += 1;
    final controller = StreamController<int>(
      onCancel: () {
        cancelled += 1;
      },
    );
    current = controller;
    all.add(controller);
    return ignoreCancel ? _IgnoresCancel(controller.stream) : controller.stream;
  }
}

/// A stream whose subscriptions ignore a cancel and keep delivering.
class _IgnoresCancel extends Stream<int> {
  _IgnoresCancel(this._inner);

  final Stream<int> _inner;

  @override
  StreamSubscription<int> listen(
    void Function(int event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _KeepsDelivering(
    _inner.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    ),
  );
}

class _KeepsDelivering implements StreamSubscription<int> {
  _KeepsDelivering(this._inner);

  final StreamSubscription<int> _inner;

  /// Does nothing: the subscription stays open.
  @override
  Future<void> cancel() async {}

  @override
  void onData(void Function(int data)? handleData) => _inner.onData(handleData);

  @override
  void onError(Function? handleError) => _inner.onError(handleError);

  @override
  void onDone(void Function()? handleDone) => _inner.onDone(handleDone);

  @override
  void pause([Future<void>? resumeSignal]) => _inner.pause(resumeSignal);

  @override
  void resume() => _inner.resume();

  @override
  bool get isPaused => _inner.isPaused;

  @override
  Future<E> asFuture<E>([E? futureValue]) => _inner.asFuture(futureValue);
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  late StreamController<bool> auth;
  late _Source source;
  late List<Object> reported;
  late List<int> received;
  late List<Object> receivedErrors;
  StreamSubscription<int>? subscription;

  Stream<int> make() => authAwareStream<int>(
    signedIn: () => auth.stream,
    open: source.open,
    onSourceError: (Object error, StackTrace _) => reported.add(error),
  );

  void listen(Stream<int> stream) {
    subscription = stream.listen(received.add, onError: receivedErrors.add);
  }

  setUp(() {
    auth = StreamController<bool>();
    source = _Source();
    reported = <Object>[];
    received = <int>[];
    receivedErrors = <Object>[];
  });

  tearDown(() async {
    await subscription?.cancel();
    await auth.close();
  });

  test(
    'nothing is opened before a user is signed in, however long it waits',
    () async {
      listen(make());
      await settle();
      expect(source.opened, 0);
      auth.add(false);
      await settle();
      expect(source.opened, 0);
    },
  );

  test(
    'it opens when a user signs in, and forwards what the listener delivers',
    () async {
      listen(make());
      auth.add(false);
      auth.add(true);
      await settle();
      expect(source.opened, 1);
      source.live.add(1);
      source.live.add(2);
      await settle();
      expect(received, [1, 2]);
    },
  );

  test('a user already signed in when it starts opens it at once', () async {
    listen(make());
    auth.add(true);
    await settle();
    expect(source.opened, 1);
  });

  test('a token refresh while it is healthy does not open it again', () async {
    listen(make());
    auth.add(true);
    await settle();
    auth.add(true);
    auth.add(true);
    await settle();
    expect(source.opened, 1);
    expect(source.cancelled, 0);
  });

  test('signing out closes it, and signing in again opens it again', () async {
    listen(make());
    auth.add(true);
    await settle();
    auth.add(false);
    await settle();
    expect(source.cancelled, 1);
    source.live.add(
      99,
    ); // a late event from the closed listener is not delivered
    await settle();
    expect(received, isEmpty);
    auth.add(true);
    await settle();
    expect(source.opened, 2);
    source.live.add(7);
    await settle();
    expect(received, [7]);
  });

  test('a failure of the listener is reported, not delivered, and it reopens on the next sign-in event', () async {
    listen(make());
    auth.add(true);
    await settle();
    source.live.addError(StateError('permission-denied'));
    await settle();
    expect(reported, hasLength(1));
    expect(
      receivedErrors,
      isEmpty,
      reason: 'the subscriber never sees the error',
    );
    expect(source.cancelled, 1, reason: 'the failed listener is closed');
    expect(source.opened, 1, reason: 'and not reopened on a timer');

    auth.add(true); // the next token refresh
    await settle();
    expect(source.opened, 2);
    source.live.add(5);
    await settle();
    expect(received, [5]);
  });

  test('a listener that cannot even be opened is reported and tried again on the next sign-in event', () async {
    listen(make());
    source.failToOpen = true;
    auth.add(true);
    await settle();
    expect(reported, hasLength(1));
    expect(source.opened, 0);
    source.failToOpen = false;
    auth.add(true);
    await settle();
    expect(source.opened, 1);
  });

  test('a listener that finishes can be opened again', () async {
    listen(make());
    auth.add(true);
    await settle();
    await source.live.close();
    await settle();
    auth.add(true);
    await settle();
    expect(source.opened, 2);
  });

  test(
    'cancelling the stream closes the listener and stops watching the session',
    () async {
      listen(make());
      auth.add(true);
      await settle();
      await (subscription ?? fail('The test did not subscribe')).cancel();
      subscription = null;
      expect(source.cancelled, 1);
      expect(auth.hasListener, false);
      auth.add(true);
      await settle();
      expect(
        source.opened,
        1,
        reason: 'a sign-in after cancelling opens nothing',
      );
    },
  );

  test('cancelling before anyone signed in leaves nothing behind', () async {
    listen(make());
    await settle();
    await (subscription ?? fail('The test did not subscribe')).cancel();
    subscription = null;
    expect(auth.hasListener, false);
    expect(source.opened, 0);
  });

  test('without a callback a failure is logged and survived', () async {
    final stream = authAwareStream<int>(
      signedIn: () => auth.stream,
      open: source.open,
    );
    subscription = stream.listen(received.add);
    auth.add(true);
    await settle();
    source.live.addError(StateError('boom'));
    await settle();
    auth.add(true);
    await settle();
    expect(source.opened, 2);
  });

  for (final (name, finish, reports)
      in <(String, void Function(StreamController<int>), int)>[
        ('an error', (old) => old.addError(StateError('late')), 1),
        ('a done event', (old) => unawaited(old.close()), 0),
      ]) {
    test('$name from a closed listener that kept delivering leaves the new '
        'listener alone', () async {
      source.ignoreCancel = true;
      listen(make());
      auth.add(true);
      await settle();
      auth.add(false);
      await settle();
      auth.add(true);
      await settle();
      expect(source.opened, 2);

      finish(source.all.first);
      await settle();
      auth.add(true); // a token refresh
      await settle();
      expect(source.opened, 2, reason: 'the new listener is still open');
      source.live.add(4);
      await settle();
      expect(received, [4]);
      expect(reported, hasLength(reports));
      expect(receivedErrors, isEmpty);
    });
  }

  test(
    'an event a source delivers while being listened to is forwarded',
    () async {
      final stream = authAwareStream<int>(
        signedIn: () => auth.stream,
        open: () {
          // Breaks the Stream contract on purpose: emits inside listen().
          late final StreamController<int> eager;
          eager = StreamController<int>.broadcast(
            sync: true,
            onListen: () => eager.add(3),
          );
          return eager.stream;
        },
        onSourceError: (Object error, StackTrace _) => reported.add(error),
      );
      subscription = stream.listen(received.add);
      auth.add(true);
      await settle();
      expect(received, [3]);
      expect(reported, isEmpty);
    },
  );

  for (final (name, end) in <(String, void Function(StreamController<int>))>[
    ('fails', (eager) => eager.addError(StateError('sync-fail'))),
    ('finishes', (eager) => unawaited(eager.close())),
  ]) {
    test('a source that $name while being listened to is opened again on the '
        'next sign-in event', () async {
      var opened = 0;
      final eagerSources = <StreamController<int>>[];
      final stream = authAwareStream<int>(
        signedIn: () => auth.stream,
        open: () {
          opened += 1;
          if (opened > 1) {
            return Stream<int>.value(4);
          }
          // Breaks the Stream contract on purpose: ends inside listen().
          late final StreamController<int> eager;
          eager = StreamController<int>.broadcast(
            sync: true,
            onListen: () => end(eager),
          );
          eagerSources.add(eager);
          return eager.stream;
        },
        onSourceError: (Object error, StackTrace _) => reported.add(error),
      );
      subscription = stream.listen(received.add);
      auth.add(true);
      await settle();
      expect(opened, 1);
      expect(reported, hasLength(name == 'fails' ? 1 : 0));
      expect(eagerSources.single.hasListener, isFalse);

      auth.add(true);
      await settle();
      expect(opened, 2);
      expect(received, [4]);
    });
  }
}
