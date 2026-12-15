import 'dart:math' as math;
import 'dart:ui';

/// Streamline filter for raw pointer samples, plus pressure estimation for
/// devices that do not report pressure (mouse, trackpad).
class InputSmoother {
  InputSmoother({this.streamline = 0.35, this.minDistance = 0.4});

  /// 0 = raw input, closer to 1 = smoother but laggier.
  final double streamline;

  /// Samples closer than this (page points) to the previous one are dropped.
  final double minDistance;

  Offset? _last;
  Duration? _lastTime;
  double _simulated = 0.5;

  void reset(Offset start, Duration time) {
    _last = start;
    _lastTime = time;
    _simulated = 0.55;
  }

  /// Returns the smoothed point, or null when the sample should be skipped.
  Offset? add(Offset raw) {
    final last = _last;
    if (last == null) return _last = raw;
    final next = Offset.lerp(last, raw, 1 - streamline)!;
    if ((next - last).distance < minDistance) return null;
    return _last = next;
  }

  /// Pressure for non-pressure devices: faster movement draws slightly
  /// thinner, which mimics a real pen and gives strokes life.
  double simulatedPressure(Offset raw, Duration time) {
    final last = _last, lastTime = _lastTime;
    _lastTime = time;
    if (last == null || lastTime == null) return _simulated;
    final dt = math.max(1, (time - lastTime).inMicroseconds) / 1000.0; // ms
    final speed = (raw - last).distance / dt; // points per ms
    final target = (0.62 - speed * 0.12).clamp(0.32, 0.62);
    _simulated += (target - _simulated) * 0.25;
    return _simulated;
  }
}
