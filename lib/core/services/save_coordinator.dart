import 'dart:async';

import 'package:logging/logging.dart';

final _log = Logger('SaveCoordinator');

/// Tracks everything that holds unsaved data so it can be flushed before the
/// app is hidden or quits.
class SaveCoordinator {
  final _flushers = <Object, Future<void> Function()>{};
  final _inFlight = <Future<void>>{};

  void register(Object owner, Future<void> Function() flush) => _flushers[owner] = flush;
  void unregister(Object owner) => _flushers.remove(owner);

  /// Whether a save is being written right now.
  bool get isSaving => _inFlight.isNotEmpty;

  /// Keeps [future] alive until it completes, so [flushAll] can await it.
  void track(Future<void> future) {
    _inFlight.add(future);
    future.whenComplete(() => _inFlight.remove(future)).ignore();
  }

  Future<void> flushAll() async {
    final work = [
      for (final f in _flushers.values.toList())
        f().catchError((Object e, StackTrace st) => _log.severe('Flush failed', e, st)),
      ..._inFlight,
    ];
    await Future.wait(work);
  }
}
