import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// One continuous laser gesture on a page. Points are page coordinates with
/// the time they were added.
class LaserStroke {
  LaserStroke(this.pageId);
  final String pageId;
  final List<Offset> points = [];
  final List<Duration> times = [];
  bool active = true;
}

/// The laser pointer: a glowing trail that fades on its own and is never
/// saved, never part of a page's ink and never recorded for undo.
///
/// Every point disappears [life] after it was drawn, so a moving pointer
/// leaves a short comet tail, and the rest of a gesture fades out within
/// [life] of lifting the pen or mouse button. While the laser tool is the
/// active tool, hovering shows the pointer dot without leaving a trail.
class LaserTrail extends ChangeNotifier {
  LaserTrail({Duration Function()? clock, this.life = const Duration(milliseconds: 1000), this.animate = true})
    : _clock = clock ?? _stopwatchClock();

  static Duration Function() _stopwatchClock() {
    final sw = Stopwatch()..start();
    return () => sw.elapsed;
  }

  final Duration Function() _clock;

  /// How long a point stays visible.
  final Duration life;

  /// Drives fading with frame callbacks. Tests turn it off and call [tick].
  final bool animate;

  final List<LaserStroke> _strokes = [];
  List<LaserStroke> get strokes => List.unmodifiable(_strokes);

  /// Hover position (no gesture), shown as the pointer dot.
  String? hoverPage;
  Offset? hoverAt;

  Duration get now => _clock();

  bool get isVisible => _strokes.isNotEmpty || hoverAt != null;

  /// Fraction of life left for a point drawn at [time]: 1 new, 0 gone.
  double strength(Duration time) {
    final age = (now - time).inMicroseconds / life.inMicroseconds;
    return (1 - age).clamp(0.0, 1.0);
  }

  void start(String pageId, Offset at) {
    for (final s in _strokes) {
      s.active = false;
    }
    final stroke = LaserStroke(pageId)
      ..points.add(at)
      ..times.add(now);
    _strokes.add(stroke);
    hoverAt = null;
    _changed();
  }

  void add(Offset at) {
    if (_strokes.isEmpty || !_strokes.last.active) return;
    final s = _strokes.last;
    // Skip sub-pixel jitter; the trail is drawn as segments.
    if ((s.points.last - at).distanceSquared < 0.04) {
      s.times.last = now;
    } else {
      s.points.add(at);
      s.times.add(now);
    }
    _changed();
  }

  void end() {
    if (_strokes.isEmpty) return;
    _strokes.last.active = false;
    _changed();
  }

  void hover(String pageId, Offset? at) {
    if (hoverAt == at && hoverPage == pageId) return;
    hoverPage = pageId;
    hoverAt = at;
    notifyListeners();
  }

  /// Removes everything at once (tool changed, document closed).
  void clear() {
    if (!isVisible) return;
    _strokes.clear();
    hoverAt = null;
    notifyListeners();
  }

  /// Drops faded points and strokes; returns whether anything is left to
  /// animate.
  bool tick() {
    final cutoff = now - life;
    for (final s in _strokes) {
      var dead = 0;
      // Keep the newest point of an active stroke: it is the pointer itself.
      final keep = s.active ? 1 : 0;
      while (dead < s.times.length - keep && s.times[dead] <= cutoff) {
        dead++;
      }
      if (dead > 0) {
        s.points.removeRange(0, dead);
        s.times.removeRange(0, dead);
      }
    }
    _strokes.removeWhere((s) => !s.active && s.points.isEmpty);
    notifyListeners();
    return _strokes.isNotEmpty;
  }

  bool _scheduled = false;
  bool _disposed = false;

  void _changed() {
    notifyListeners();
    if (!animate || _scheduled || _disposed) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback(_onFrame);
  }

  void _onFrame(Duration _) {
    _scheduled = false;
    if (_disposed) return;
    if (tick()) {
      _scheduled = true;
      SchedulerBinding.instance.scheduleFrameCallback(_onFrame);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _strokes.clear();
    super.dispose();
  }
}
