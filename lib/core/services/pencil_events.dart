import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Apple Pencil double-taps (and squeezes) on iPad, reported with the action
/// the user picked in iPad Settings: `switchEraser`, `switchPrevious`,
/// `showColorPalette` or `ignore`. Nothing is reported elsewhere.
class PencilEvents {
  PencilEvents._() {
    if (!Platform.isIOS) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'tap' && call.arguments is String) _taps.add(call.arguments as String);
    });
  }

  static final instance = PencilEvents._();
  static const _channel = MethodChannel('papyr/pencil');

  final _taps = StreamController<String>.broadcast();

  Stream<String> get taps => _taps.stream;
}
