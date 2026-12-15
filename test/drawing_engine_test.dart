import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/features/drawing/controller/drawing_controller.dart';
import 'package:papyr/features/drawing/geometry/hit_test.dart';
import 'package:papyr/features/drawing/geometry/shape_builder.dart';
import 'package:papyr/features/drawing/geometry/stroke_outliner.dart';
import 'package:papyr/features/drawing/history/ink_edit.dart';
import 'package:papyr/features/drawing/model/page_ink.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';

class FakeStore implements InkStore {
  final pages = {'p1': PageInk('p1')};
  final changed = <String>[];
  @override
  PageInk? inkFor(String pageId) => pages[pageId];
  @override
  void inkChanged(String pageId) => changed.add(pageId);
}

Stroke line(String id, Offset a, Offset b, {int samples = 20, double width = 2}) {
  final pts = Float32List(samples * 3);
  for (var i = 0; i < samples; i++) {
    final p = Offset.lerp(a, b, i / (samples - 1))!;
    pts[i * 3] = p.dx;
    pts[i * 3 + 1] = p.dy;
    pts[i * 3 + 2] = 0.5;
  }
  return Stroke(id: id, tool: StrokeTool.pen, color: 0xFF000000, width: width, points: pts);
}

void main() {
  group('Stroke model', () {
    test('JSON round trip rounds to 2 decimals', () {
      final s = Stroke(
        id: 'a',
        tool: StrokeTool.highlighter,
        color: 0xFFFFD43B,
        width: 14,
        points: Float32List.fromList([1.23456, 2, 0.5, 10.987, 20.001, 1]),
      );
      final back = Stroke.fromJson(s.toJson());
      expect(back.tool, StrokeTool.highlighter);
      expect(back.length, 2);
      expect(back.x(0), closeTo(1.23, 1e-5));
      expect(back.y(1), closeTo(20.0, 1e-5));
    });

    test('codec skips malformed strokes and rejects newer schema', () {
      final decoded = InkCodec.decode({
        'schema': 1,
        'strokes': [
          line('ok', Offset.zero, const Offset(10, 0)).toJson(),
          {'id': 'bad'},
        ],
      });
      expect(decoded.map((s) => s.id), ['ok']);
      expect(() => InkCodec.decode({'schema': 99, 'strokes': <Object>[]}), throwsFormatException);
    });

    test('translated keeps id and moves bounds', () {
      final s = line('a', Offset.zero, const Offset(10, 0));
      final t = s.translated(const Offset(5, 5));
      expect(t.id, 'a');
      expect(t.bounds.center, s.bounds.center + const Offset(5, 5));
    });
  });

  group('Geometry', () {
    test('outline covers the stroke with its width', () {
      final s = line('a', const Offset(10, 10), const Offset(110, 10), width: 4);
      final b = StrokeOutliner.pathFor(s).getBounds();
      expect(b.left, lessThan(10));
      expect(b.right, greaterThan(110));
      expect(b.height, greaterThan(3));
      expect(b.height, lessThan(8));
    });

    test('single point renders as a dot', () {
      final s = Stroke(id: 'd', tool: StrokeTool.pen, color: 0, width: 4, points: Float32List.fromList([5, 5, 0.5]));
      expect(StrokeOutliner.pathFor(s).getBounds().width, closeTo(4, 0.5));
    });

    test('precise erase splits a line in two, untouched returns null', () {
      final s = line('a', Offset.zero, const Offset(100, 0), samples: 3);
      final pieces = InkHitTest.eraseSplit(s, const Offset(50, 0), 5)!;
      expect(pieces, hasLength(2));
      final leftEnd = pieces[0][pieces[0].length - 3];
      final rightStart = pieces[1][0];
      expect(leftEnd, lessThan(50));
      expect(rightStart, greaterThan(50));
      expect(InkHitTest.eraseSplit(s, const Offset(50, 40), 5), isNull);
    });

    test('densify bounds segment length', () {
      final d = InkHitTest.densify(Float32List.fromList([0, 0, 0.5, 10, 0, 0.5]), 1);
      expect(d.length ~/ 3, greaterThanOrEqualTo(10));
      expect(d[d.length - 3], 10);
    });

    test('lasso selects enclosed strokes only', () {
      final inside = line('in', const Offset(10, 10), const Offset(20, 10));
      final outside = line('out', const Offset(200, 10), const Offset(220, 10));
      const poly = [Offset(0, 0), Offset(50, 0), Offset(50, 50), Offset(0, 50)];
      final b = InkHitTest.boundsOfPoints(poly);
      expect(InkHitTest.lassoSelects(inside, poly, b), isTrue);
      expect(InkHitTest.lassoSelects(outside, poly, b), isFalse);
    });

    test('shape builder constrains to square and 45°', () {
      final rect = ShapeBuilder.build(ShapeKind.rectangle, Offset.zero, const Offset(10, 30), constrain: true);
      expect(rect[6], 30); // third corner x == y
      expect(rect[7], 30);
      final l = ShapeBuilder.build(ShapeKind.line, Offset.zero, const Offset(10, 9), constrain: true);
      expect(l[3], closeTo(l[4], 1e-3));
    });
  });

  group('DrawingController', () {
    late FakeStore store;
    late DrawingController c;
    PageInk ink() => store.pages['p1']!;

    setUp(() {
      store = FakeStore();
      c = DrawingController(store: store);
    });

    Future<void> drag(List<Offset> pts, {PointerDeviceKind kind = PointerDeviceKind.mouse}) async {
      c.pointerDown('p1', pts.first, kind: kind, time: Duration.zero);
      for (var i = 1; i < pts.length; i++) {
        c.pointerMove('p1', pts[i], time: Duration(milliseconds: i * 8));
      }
      await c.pointerUp('p1', pts.last);
    }

    List<Offset> hline(double y, {double from = 0, double to = 100}) => [
      for (var x = from; x <= to; x += 5) Offset(x, y),
    ];

    test('draw, undo, redo', () async {
      await drag(hline(10));
      expect(ink().length, 1);
      expect(store.changed, ['p1']);
      c.undo();
      expect(ink().length, 0);
      c.redo();
      expect(ink().length, 1);
    });

    test('precise erase is one undo step and restores the original', () async {
      await drag(hline(10));
      final original = ink().strokes.single.id;
      c.settings
        ..tool = ToolKind.eraser
        ..eraserMode = EraserMode.precise;
      await drag([const Offset(50, 0), const Offset(50, 20)]);
      expect(ink().length, 2);
      c.undo();
      expect(ink().strokes.map((s) => s.id), [original]);
      c.redo();
      expect(ink().length, 2);
    });

    test('stroke eraser removes whole strokes; inverted stylus erases', () async {
      await drag(hline(10));
      await drag(hline(40));
      c.settings
        ..tool = ToolKind.eraser
        ..eraserMode = EraserMode.stroke;
      await drag([const Offset(50, 0), const Offset(50, 15)]);
      expect(ink().length, 1);
      c.settings
        ..tool = ToolKind.pen
        ..eraserMode = EraserMode.stroke;
      await drag([const Offset(50, 35), const Offset(50, 45)], kind: PointerDeviceKind.invertedStylus);
      expect(ink().length, 0);
    });

    test('marquee select, move, undo restores order and position', () async {
      await drag(hline(10));
      await drag(hline(60));
      final before = ink().strokes.map((s) => s.id).toList();
      c.settings.tool = ToolKind.select;
      await drag([const Offset(-5, 0), const Offset(120, 20)]);
      expect(c.selection!.ids, {before.first});
      await drag([const Offset(50, 10), const Offset(50, 110)]);
      final moved = ink().byId(before.first)!;
      expect(moved.y(0), closeTo(110, 0.01));
      c.undo();
      expect(ink().strokes.map((s) => s.id).toList(), before);
      expect(ink().byId(before.first)!.y(0), closeTo(10, 0.01));
    });

    test('delete, duplicate and recolor selection', () async {
      await drag(hline(10));
      c.selectAll('p1');
      c.duplicateSelection();
      expect(ink().length, 2);
      c.recolorSelection(0xFFE03131);
      expect(ink().strokes.where((s) => s.color == 0xFFE03131), hasLength(1));
      c.deleteSelection();
      expect(ink().length, 1);
      c.undo();
      expect(ink().length, 2);
    });

    test('highlighter snaps to text bands when a snapper is provided', () async {
      c.highlightSnapper = (pageId, pts) async => [
        (start: const Offset(0, 10), end: const Offset(80, 10), height: 12.0),
        (start: const Offset(0, 30), end: const Offset(40, 30), height: 12.0),
      ];
      c.settings.tool = ToolKind.highlighter;
      await drag(hline(12));
      expect(ink().length, 2);
      expect(ink().strokes.every((s) => s.tool == StrokeTool.highlighter && s.width == 12), isTrue);
    });

    test('shape tool commits a constant-width shape', () async {
      c.settings
        ..tool = ToolKind.shape
        ..shape = ShapeKind.ellipse;
      await drag([const Offset(10, 10), const Offset(60, 40)]);
      expect(ink().strokes.single.isShape, isTrue);
    });

    test('PageInk.revert restores z-order', () {
      final p = PageInk('x', [line('a', Offset.zero, const Offset(1, 0)), line('b', Offset.zero, const Offset(1, 0))]);
      final a = p.strokes.first;
      final edit = InkEdit(pageId: 'x', removed: [RemovedStroke(0, a)]);
      p
        ..apply(edit)
        ..revert(edit);
      expect(p.strokes.map((s) => s.id), ['a', 'b']);
    });
  });
}
