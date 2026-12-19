import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../settings/settings_repository.dart';
import 'update_checker.dart';

final _log = Logger('Updates');

enum UpdateStatus { idle, checking, upToDate, available, failed }

/// Holds what is known about newer versions, for Settings and the sidebar.
class UpdateController extends ChangeNotifier {
  UpdateController(this._checker, this._settings, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final UpdateChecker _checker;
  final SettingsRepository _settings;
  final DateTime Function() _now;
  bool _disposed = false;

  static const lastCheckKey = 'lastUpdateCheck';
  static const interval = Duration(hours: 24);

  UpdateStatus status = UpdateStatus.idle;
  UpdateInfo? available;
  String? error;

  String get currentVersion => _checker.current;

  /// Looks for a newer version now.
  Future<void> check() async {
    if (status == UpdateStatus.checking) return;
    _set(UpdateStatus.checking);
    try {
      available = await _checker.check();
      error = null;
      await _settings.writeValue(lastCheckKey, _now().toIso8601String());
      _set(available == null ? UpdateStatus.upToDate : UpdateStatus.available);
    } on UpdateCheckException catch (e) {
      error = e.message;
      _set(UpdateStatus.failed);
    } catch (e, st) {
      _log.warning('Update check failed', e, st);
      error = 'Could not check for updates.';
      _set(UpdateStatus.failed);
    }
  }

  /// The quiet check at launch: at most once a day, and a failure (no
  /// internet, say) is not shown.
  Future<void> checkIfDue() async {
    try {
      final last = DateTime.tryParse(await _settings.readValue(lastCheckKey) ?? '');
      if (last != null && _now().difference(last).abs() < interval) return;
    } catch (_) {
      return;
    }
    if (_disposed) return;
    await check();
    if (status == UpdateStatus.failed) {
      error = null;
      _set(UpdateStatus.idle);
    }
  }

  void _set(UpdateStatus s) {
    status = s;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
