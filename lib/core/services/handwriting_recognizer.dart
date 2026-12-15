import 'dart:io';

import 'package:flutter/services.dart';

/// One line of text found in an image. [box] is in fractions of the image
/// (origin top-left).
class RecognizedLine {
  const RecognizedLine(this.text, this.box, this.confidence);
  final String text;
  final Rect box;
  final double confidence;
}

/// Turns a picture of handwriting into text, on the device. Behind an
/// interface so tests and platforms without a recognizer need no native code.
abstract interface class HandwritingRecognizer {
  bool get isAvailable;
  Future<List<RecognizedLine>> recognize(Uint8List png);
}

/// macOS: Apple's Vision framework, via the `papyr/ocr` channel in the
/// runner. Nothing leaves the machine.
class NativeHandwritingRecognizer implements HandwritingRecognizer {
  const NativeHandwritingRecognizer();

  static const _channel = MethodChannel('papyr/ocr');

  @override
  bool get isAvailable => Platform.isMacOS || Platform.isIOS;

  @override
  Future<List<RecognizedLine>> recognize(Uint8List png) async {
    final raw = await _channel.invokeListMethod<Map<Object?, Object?>>('recognize', {'png': png}) ?? const [];
    return [
      for (final m in raw)
        if (m['text'] case final String text when text.trim().isNotEmpty)
          RecognizedLine(text, _box(m['box']), (m['confidence'] as num?)?.toDouble() ?? 0),
    ];
  }

  static Rect _box(Object? raw) {
    final l = (raw as List?)?.cast<num>() ?? const [0, 0, 0, 0];
    return Rect.fromLTWH(l[0].toDouble(), l[1].toDouble(), l[2].toDouble(), l[3].toDouble());
  }
}

/// For platforms and tests without recognition: handwriting is not indexed.
class NoHandwritingRecognizer implements HandwritingRecognizer {
  const NoHandwritingRecognizer();

  @override
  bool get isAvailable => false;

  @override
  Future<List<RecognizedLine>> recognize(Uint8List png) async => const [];
}
