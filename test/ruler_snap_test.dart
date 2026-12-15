import 'dart:math' as math;
import 'dart:ui';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/features/drawing/controller/drawing_controller.dart';
import 'package:papyr/features/drawing/model/page_ink.dart';
import 'package:papyr/features/drawing/model/ruler.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';

class _Store implements InkStore {
  final pages = {'p': PageInk('p')};
  @override
  PageInk? inkFor(String pageId) => pages[pageId];
  @override
  void inkChanged(String pageId) {}
}

void main() {
  late _Store store;
  late DrawingController c;

  setUp(() {
    store = _Store();
    c = DrawingController(store: store, settings: ToolSettings());
  });

  List<Stroke> strokes() => store.pages['p']!.strokes;

  /// Draws through [pts] with a mouse, 8 ms apart.
  void drawThrough(List<Offset> pts, {bool lift = true}) {
    c.pointerDown('p', pts.first, kind: PointerDeviceKind.mouse, time: Duration.zero);
    for (var i = 1; i < pts.length; i++) {
      c.pointerMove('p', pts[i], time: Duration(milliseconds: i * 8));
    }
    if (lift) c.pointerUp('p', pts.last);
  }

  List<Offset> wobblyRect() {
    final out = <Offset>[];
    const corners = [Offset(100, 100), Offset(300, 104), Offset(298, 220), Offset(102, 216), Offset(100, 100)];
    for (var i = 1; i < corners.length; i++) {
      for (var k = 0; k < 40; k++) {
        out.add(Offset.lerp(corners[i - 1], corners[i], k / 40)! + Offset(math.sin(out.length / 5) * 2, 0));
      }
    }
    return out..add(corners.last);
  }

  group('hold to snap', () {
    test('resting the pen turns the stroke into a clean shape, as one undo step', () {
      drawThrough(wobblyRect(), lift: false);
      c.holdNow();
      expect(c.live.shapePoints, isNotNull, reason: 'the preview shows the shape at once');
      c.pointerUp('p', const Offset(100, 100));
      final s = strokes().single;
      expect(s.isShape, isTrue);
      expect(s.length, 5, reason: 'a rectangle: four corners and back');
      expect(s.offset(0).dy, closeTo(s.offset(1).dy, 0.01));
      c.undo();
      expect(strokes(), isEmpty);
    });

    test('the hold timer fires only when the pen is still', () {
      fakeAsync((time) {
        final pts = wobblyRect();
        c.pointerDown('p', pts.first, kind: PointerDeviceKind.mouse, time: Duration.zero);
        for (var i = 1; i < pts.length; i++) {
          c.pointerMove('p', pts[i], time: Duration(milliseconds: i * 8));
          time.elapse(const Duration(milliseconds: 30)); // moving: never rests long enough
        }
        expect(c.live.shapePoints, isNull);
        time.elapse(DrawingController.holdDelay);
        expect(c.live.shapePoints, isNotNull);
        c.pointerUp('p', pts.last);
        expect(strokes().single.isShape, isTrue);
      });
    });

    test('after snapping a line its end follows the pen; handwriting is never snapped', () {
      drawThrough([for (var i = 0; i <= 40; i++) Offset(50 + i * 5.0, 80 + math.sin(i / 3) * 1.5)], lift: false);
      c.holdNow();
      c.pointerMove('p', const Offset(400, 300), time: const Duration(seconds: 1));
      c.pointerUp('p', const Offset(400, 300));
      final line = strokes().single;
      expect(line.length, 2);
      expect(line.offset(1), const Offset(400, 300));

      final cursive = [
        for (var i = 0; i < 300; i++) Offset(i * 1.0 + 12 * math.cos(i / 8), 400 + 12 * math.sin(i / 8)),
      ];
      drawThrough(cursive, lift: false);
      c.holdNow();
      c.pointerUp('p', cursive.last);
      expect(strokes().last.isShape, isFalse);
    });

    test('works with the highlighter too', () {
      c.settings.tool = ToolKind.highlighter;
      drawThrough([for (var i = 0; i <= 40; i++) Offset(50 + i * 5.0, 80 + (i.isEven ? 1 : -1))], lift: false);
      c.holdNow();
      c.pointerUp('p', const Offset(250, 80));
      expect(strokes().single.tool, StrokeTool.highlighter);
      expect(strokes().single.length, 2);
    });
  });

  group('ruler', () {
    test('ink started just outside an edge runs exactly along it', () {
      c.ruler = const Ruler(pageId: 'p', center: Offset(300, 300), angle: math.pi / 6);
      final r = c.ruler!;
      // Start 10 pt outside the lower edge, wander about.
      final start = r.fromLocal(const Offset(-150, Ruler.thickness / 2 + 10));
      drawThrough([for (var i = 0; i <= 30; i++) start + r.axis * (i * 8.0) + r.normal * (math.sin(i / 2) * 6)]);
      final s = strokes().single;
      final gap = Ruler.thickness / 2 + c.settings.config(StrokeTool.pen).width / 2;
      for (var i = 0; i < s.length; i++) {
        expect(r.toLocal(s.offset(i)).dy, closeTo(gap, 0.01));
      }
    });

    test('dragging the middle moves it, dragging an end turns it, snapping to 15°', () {
      c.ruler = const Ruler(pageId: 'p', center: Offset(300, 300));
      c.pointerDown('p', const Offset(300, 300), kind: PointerDeviceKind.mouse, time: Duration.zero);
      c.pointerMove('p', const Offset(340, 260), time: const Duration(milliseconds: 10));
      c.pointerUp('p', const Offset(340, 260));
      expect(c.ruler!.center, const Offset(340, 260));
      expect(strokes(), isEmpty, reason: 'nothing is drawn on the ruler');

      final end = c.ruler!.fromLocal(const Offset(Ruler.length / 2 - 20, 0));
      final turned = c.ruler!.center + Offset.fromDirection(math.pi / 4 + 0.03, Ruler.length / 2 - 20);
      c.pointerDown('p', end, kind: PointerDeviceKind.mouse, time: Duration.zero);
      c.pointerMove('p', turned, time: const Duration(milliseconds: 10));
      c.pointerUp('p', turned);
      expect(c.ruler!.degrees, 45);
    });

    test('shown on one page only, and toggled off again', () {
      c.toggleRuler('p', const Size(600, 800));
      expect(c.ruler!.center, const Offset(300, 400));
      drawThrough([const Offset(10, 10), const Offset(60, 20)]);
      expect(strokes(), hasLength(1), reason: 'away from the ruler, drawing is unchanged');
      c.toggleRuler('p', const Size(600, 800));
      expect(c.ruler, isNull);
    });
  });
}
