import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

/// Writes the numbers reported by integration_test/perf_test.dart to
/// build/perf/results.json, and any `images` (name: base64 PNG) next to it.
/// The app is sandboxed, so files are written here rather than by the app.
Future<void> main() => integrationDriver(
  responseDataCallback: (data) async {
    final dir = Directory('build/perf')..createSync(recursive: true);
    final results = Map<String, Object?>.of(data ?? const {});
    final images = (results.remove('images') as Map?) ?? const {};
    for (final MapEntry(:key, :value) in images.entries) {
      File('${dir.path}/$key.png').writeAsBytesSync(base64Decode(value as String));
    }
    File('${dir.path}/results.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(results));
  },
);
