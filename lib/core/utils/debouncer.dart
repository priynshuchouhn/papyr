import 'dart:async';

/// Runs [action] after [delay] of inactivity, but never later than [maxDelay]
/// after the first unflushed [schedule] call.
class Debouncer {
  Debouncer({required this.delay, required this.maxDelay, required this.action});

  final Duration delay;
  final Duration maxDelay;
  final FutureOr<void> Function() action;

  Timer? _timer;
  DateTime? _firstPending;

  bool get isPending => _timer != null;

  void schedule() {
    final now = DateTime.now();
    _firstPending ??= now;
    final elapsed = now.difference(_firstPending!);
    final remainingMax = maxDelay - elapsed;
    final wait = remainingMax < delay ? remainingMax : delay;
    _timer?.cancel();
    _timer = Timer(wait.isNegative ? Duration.zero : wait, _fire);
  }

  /// Runs the pending action now, if any.
  Future<void> flush() async {
    if (_timer == null) return;
    await _fire();
  }

  Future<void> _fire() async {
    _timer?.cancel();
    _timer = null;
    _firstPending = null;
    await action();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _firstPending = null;
  }
}
