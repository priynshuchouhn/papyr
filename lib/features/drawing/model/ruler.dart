import 'dart:math' as math;
import 'dart:ui';

/// The on-page ruler: a straight edge to draw along. Lives in page points.
class Ruler {
  const Ruler({required this.pageId, required this.center, this.angle = 0});

  final String pageId;
  final Offset center;

  /// Radians, clockwise from horizontal.
  final double angle;

  static const length = 520.0;
  static const thickness = 64.0;

  /// The ends where dragging turns the ruler instead of moving it.
  static const rotateZone = 70.0;

  Offset get axis => Offset(math.cos(angle), math.sin(angle));
  Offset get normal => Offset(-math.sin(angle), math.cos(angle));

  /// [p] in the ruler's own frame: x along it, y across it, from its centre.
  Offset toLocal(Offset p) {
    final d = p - center;
    return Offset(d.dx * axis.dx + d.dy * axis.dy, d.dx * normal.dx + d.dy * normal.dy);
  }

  Offset fromLocal(Offset l) => center + axis * l.dx + normal * l.dy;

  bool contains(Offset p) {
    final l = toLocal(p);
    return l.dx.abs() <= length / 2 && l.dy.abs() <= thickness / 2;
  }

  bool onRotateZone(Offset p) => contains(p) && toLocal(p).dx.abs() >= length / 2 - rotateZone;

  /// The long edge [p] is just outside of (+1 or −1), within [reach].
  int? edgeNear(Offset p, double reach) {
    final l = toLocal(p);
    if (l.dx.abs() > length / 2) return null;
    final y = l.dy.abs();
    if (y < thickness / 2 - 2 || y > thickness / 2 + reach) return null;
    return l.dy.sign.toInt();
  }

  /// [p] moved onto the line along edge [side], [gap] outside it.
  Offset project(Offset p, int side, double gap) => fromLocal(Offset(toLocal(p).dx, side * (thickness / 2 + gap)));

  /// Angle from level in whole degrees, 0–90, as shown on the ruler.
  int get degrees {
    final d = ((angle * 180 / math.pi).round() % 180 + 180) % 180;
    return d > 90 ? 180 - d : d;
  }

  Ruler copyWith({String? pageId, Offset? center, double? angle}) =>
      Ruler(pageId: pageId ?? this.pageId, center: center ?? this.center, angle: angle ?? this.angle);

  /// Snaps [angle] to the nearest 15° when within 3° of it.
  static double snapAngle(double angle) {
    const step = math.pi / 12, near = 3 * math.pi / 180;
    final snapped = (angle / step).roundToDouble() * step;
    return (angle - snapped).abs() < near ? snapped : angle;
  }
}
