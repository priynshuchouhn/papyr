import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../../core/errors/app_exception.dart';

/// Re-encodes an image so its longest side is at most [maxPixels], in a
/// background isolate. Pictures with transparency become PNG, others JPEG.
/// Returns the bytes and their file extension.
Future<(Uint8List, String)> shrinkImage(Uint8List bytes, int maxPixels) async {
  final result = await Isolate.run(() {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    var frame = decoded.frames.first;
    final longest = math.max(frame.width, frame.height);
    if (longest > maxPixels) {
      frame = frame.width >= frame.height
          ? img.copyResize(frame, width: maxPixels, interpolation: img.Interpolation.average)
          : img.copyResize(frame, height: maxPixels, interpolation: img.Interpolation.average);
    }
    return frame.hasAlpha ? (img.encodePng(frame), 'png') : (img.encodeJpg(frame, quality: 90), 'jpg');
  });
  if (result == null) throw const InvalidOperationException('This file is not an image Papyr can read.');
  return result;
}
