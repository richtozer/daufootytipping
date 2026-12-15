import 'dart:async';

typedef KickoffTimerFactory = Timer Function(
  Duration delay,
  void Function() callback,
);

class KickoffRefreshScheduler {
  KickoffRefreshScheduler({
    DateTime Function()? now,
    KickoffTimerFactory? createTimer,
  }) : _now = now ?? (() => DateTime.now().toUtc()),
       _createTimer =
           createTimer ?? ((delay, callback) => Timer(delay, callback));

  final DateTime Function() _now;
  final KickoffTimerFactory _createTimer;
  Timer? _timer;

  void schedule({
    required Iterable<DateTime> Function() refreshTimes,
    required void Function() onRefresh,
  }) {
    _timer?.cancel();
    _timer = null;

    final now = _now();
    DateTime? next;
    for (final time in refreshTimes()) {
      if (time.isAfter(now) && (next == null || time.isBefore(next))) {
        next = time;
      }
    }
    if (next == null) {
      return;
    }

    _timer = _createTimer(next.difference(now), () {
      _timer = null;
      onRefresh();
      schedule(refreshTimes: refreshTimes, onRefresh: onRefresh);
    });
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
