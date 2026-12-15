import 'dart:async';

/// Callers waiting for a condition to hold, each given up after its own limit.
/// The owner calls [check] whenever its state changes and [endAll] when it is
/// disposed.
class ConditionWaits {
  final Set<_ConditionWait> _waits = {};

  /// Completes with true once [holds] returns true at a [check] (or now), or
  /// with false after [limit] or at [endAll].
  Future<bool> waitFor(bool Function() holds, Duration limit) {
    final wait = _ConditionWait(holds);
    _waits.add(wait);
    wait.timer = Timer(limit, () => _end(wait, holds: false));
    if (holds()) _end(wait, holds: true);
    return wait.result.future;
  }

  /// Ends every wait whose condition now holds.
  void check() {
    for (final _ConditionWait wait in _waits.toList()) {
      if (wait.holds()) _end(wait, holds: true);
    }
  }

  /// Ends every wait, unmet.
  void endAll() {
    for (final _ConditionWait wait in _waits.toList()) {
      _end(wait, holds: false);
    }
  }

  void _end(_ConditionWait wait, {required bool holds}) {
    if (!_waits.remove(wait)) return;
    wait.timer?.cancel();
    wait.result.complete(holds);
  }
}

class _ConditionWait {
  _ConditionWait(this.holds);

  final bool Function() holds;
  final Completer<bool> result = Completer();
  Timer? timer;
}
