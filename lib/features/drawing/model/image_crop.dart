import 'dart:math' as math;
import 'dart:ui';

import 'page_item.dart';

/// Edges of the crop box a handle moves: −1 the left/top edge, 1 the
/// right/bottom one, 0 neither (in the picture's own, unturned frame).
typedef CropHandle = (int x, int y);

/// An image being cropped. The whole picture stays where it is on the page
/// (same scale, same turn) while the shown part is chosen.
class ImageCrop {
  ImageCrop(this.pageId, this.original) : crop = original.crop;

  final String pageId;
  final ImageItem original;

  /// The part being kept, as fractions of the picture.
  Rect crop;

  static const handles = <CropHandle>[(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)];

  /// Smallest crop, in page points.
  static const minSide = 12.0;

  Size get _full {
    final s = original.unturnedSize;
    return Size(s.width / original.crop.width, s.height / original.crop.height);
  }

  /// The picture's top-left in its own frame, centred on the item.
  Offset get _origin {
    final s = original.unturnedSize;
    return Offset(-s.width / 2 - original.crop.left * _full.width, -s.height / 2 - original.crop.top * _full.height);
  }

  Offset _turn(Offset p, int turns) => switch (turns % 4) {
    0 => p,
    1 => Offset(-p.dy, p.dx),
    2 => Offset(-p.dx, -p.dy),
    _ => Offset(p.dy, -p.dx),
  };

  Offset _toPage(Offset local) => original.rect.center + _turn(local, original.quarterTurns);
  Offset _toLocal(Offset page) => _turn(page - original.rect.center, -original.quarterTurns);

  Offset _localOf(Offset fraction) => _origin + Offset(fraction.dx * _full.width, fraction.dy * _full.height);

  /// Where a point of the picture (in fractions) is on the page.
  Offset pageOf(Offset fraction) => _toPage(_localOf(fraction));

  /// The point of the picture (in fractions) under [page].
  Offset fractionAt(Offset page) {
    final l = _toLocal(page) - _origin;
    return Offset(l.dx / _full.width, l.dy / _full.height);
  }

  Rect _pageRect(Rect fraction) => Rect.fromPoints(pageOf(fraction.topLeft), pageOf(fraction.bottomRight));

  /// The whole picture on the page.
  Rect get fullRect => _pageRect(ImageItem.fullCrop);

  /// The part kept, on the page.
  Rect get cropRect => _pageRect(crop);

  /// Where [handle] is drawn on the page.
  Offset handlePosition(CropHandle handle) => pageOf(
    Offset(
      handle.$1 < 0 ? crop.left : (handle.$1 > 0 ? crop.right : crop.center.dx),
      handle.$2 < 0 ? crop.top : (handle.$2 > 0 ? crop.bottom : crop.center.dy),
    ),
  );

  /// Moves the edges of [handle] to the picture point under [page].
  void dragHandle(CropHandle handle, Offset page) {
    final f = fractionAt(page);
    final minX = minSide / _full.width, minY = minSide / _full.height;
    var l = crop.left, t = crop.top, r = crop.right, b = crop.bottom;
    if (handle.$1 < 0) l = f.dx.clamp(0.0, r - minX);
    if (handle.$1 > 0) r = f.dx.clamp(l + minX, 1.0);
    if (handle.$2 < 0) t = f.dy.clamp(0.0, b - minY);
    if (handle.$2 > 0) b = f.dy.clamp(t + minY, 1.0);
    crop = Rect.fromLTRB(l, t, r, b);
  }

  /// Slides the kept part by the picture distance between two page points.
  void pan(Rect from, Offset startPage, Offset page) {
    final d = fractionAt(page) - fractionAt(startPage);
    final dx = d.dx.clamp(-from.left, 1 - from.right), dy = d.dy.clamp(-from.top, 1 - from.bottom);
    crop = from.shift(Offset(dx, dy));
  }

  /// The handle within [reach] of [page], if any.
  CropHandle? handleAt(Offset page, double reach) {
    CropHandle? best;
    var bestD = reach;
    for (final h in handles) {
      final d = (handlePosition(h) - page).distance;
      if (d <= bestD) {
        best = h;
        bestD = d;
      }
    }
    return best;
  }

  ImageItem get result => original.copyWith(rect: cropRect, crop: crop);

  /// Snaps fractions within half a page point of the picture's edges onto
  /// them, so an uncropped side stays exactly uncropped.
  void tidy() {
    double snap(double v, double size) => (v * size).abs() < 0.5
        ? 0
        : ((1 - v) * size).abs() < 0.5
        ? 1
        : v;
    crop = Rect.fromLTRB(
      snap(crop.left, _full.width),
      snap(crop.top, _full.height),
      snap(crop.right, _full.width),
      snap(crop.bottom, _full.height),
    );
    if ((crop.left - 0).abs() + crop.top + (1 - crop.right) + (1 - crop.bottom) < 1e-9) crop = ImageItem.fullCrop;
    assert(math.min(crop.width, crop.height) > 0);
  }
}
