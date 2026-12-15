import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

/// Configures `package:logging` to write to the debug console and a small
/// rotating log file in the application data directory.
class LoggingService {
  LoggingService._(this._sink);

  final IOSink? _sink;

  static const _maxBytes = 2 * 1024 * 1024;

  static Future<LoggingService> start(Directory logsDir) async {
    IOSink? sink;
    try {
      await logsDir.create(recursive: true);
      final file = File(p.join(logsDir.path, 'papyr.log'));
      if (await file.exists() && await file.length() > _maxBytes) {
        final old = File(p.join(logsDir.path, 'papyr.1.log'));
        if (await old.exists()) await old.delete();
        await file.rename(old.path);
      }
      sink = File(p.join(logsDir.path, 'papyr.log')).openWrite(mode: FileMode.append);
    } catch (e) {
      debugPrint('Logging to file disabled: $e');
    }
    final service = LoggingService._(sink);
    Logger.root.level = kReleaseMode ? Level.INFO : Level.FINE;
    Logger.root.onRecord.listen(service._write);
    return service;
  }

  void _write(LogRecord r) {
    final line =
        '${r.time.toIso8601String()} ${r.level.name.padRight(7)} ${r.loggerName}: ${r.message}'
        '${r.error == null ? '' : '\n  error: ${r.error}'}'
        '${r.stackTrace == null || r.level < Level.SEVERE ? '' : '\n${r.stackTrace}'}';
    if (!kReleaseMode) debugPrint(line);
    _sink?.writeln(line);
  }

  Future<void> close() async => _sink?.close();
}
