import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/features/drawing/controller/drawing_controller.dart';
import 'package:papyr/features/drawing/controller/laser_trail.dart';
import 'package:papyr/features/drawing/model/page_ink.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';

class _Store implements InkStore {
  final pages = {'p1': PageInk('p1')};
  final changed = <String>[];
  @override
  PageInk? inkFor(String pageId) => pages[pageId];
  @override
  void inkChanged(String pageId) => changed.add(pageId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LaserTrail', () {
    late Duration now;
    late LaserTrail laser;

    setUp(() {
      now = Duration.zero;
      laser = LaserTrail(clock: () => now, animate: false);
    });

    test('points fade with age, leaving a short tail while drawing', () {
      laser.start('p1', Offset.zero);
      for (var i = 1; i <= 10; i++) {
        now = Duration(milliseconds: i * 200);
        laser.add(Offset(i * 10.0, 0));
      }
      // At 2.0 s only points drawn after 1.0 s are left.
      laser.tick();
      final stroke = laser.strokes.single;
      expect(stroke.points.first, const Offset(60, 0));
      expect(stroke.points.last, const Offset(100, 0));
      expect(laser.strength(stroke.times.last), 1);
      expect(laser.strength(stroke.times.first), closeTo(0.2, 1e-9));
    });

    test('holding still keeps the pointer visible; lifting fades it out', () {
      laser.start('p1', const Offset(5, 5));
      now = const Duration(seconds: 3);
      laser.tick();
      expect(laser.strokes.single.points, [const Offset(5, 5)], reason: 'the pointer head stays while held');

      laser.end();
      now = const Duration(milliseconds: 3500);
      expect(laser.tick(), isFalse, reason: 'its last point is older than its life');
      expect(laser.strokes, isEmpty);
      expect(laser.isVisible, isFalse);
    });

    test('a new gesture keeps the previous trail fading on its own', () {
      laser.start('p1', Offset.zero);
      laser.end();
      now = const Duration(milliseconds: 400);
      laser.start('p2', const Offset(1, 1));
      expect(laser.strokes.map((s) => s.pageId), ['p1', 'p2']);
      now = const Duration(milliseconds: 1200);
      laser.tick();
      expect(laser.strokes.map((s) => s.pageId), ['p2']);
    });

    test('clear removes everything at once', () {
      laser
        ..start('p1', Offset.zero)
        ..hover('p1', const Offset(3, 3))
        ..clear();
      expect(laser.isVisible, isFalse);
    });
  });

  group('laser tool in the drawing controller', () {
    test('marks nothing: no ink, no undo step, no save', () {
      final store = _Store();
      final settings = ToolSettings()..tool = ToolKind.laser;
      final c = DrawingController(store: store, settings: settings);
      c.pointerDown('p1', const Offset(10, 10), kind: PointerDeviceKind.mouse, time: Duration.zero);
      for (var i = 1; i < 20; i++) {
        c.pointerMove('p1', Offset(10.0 + i * 4, 10), time: Duration(milliseconds: i * 8));
      }
      expect(c.laser.strokes.single.points.length, greaterThan(10));
      expect(c.laser.strokes.single.active, isTrue);
      c.pointerUp('p1', const Offset(90, 10));

      expect(store.pages['p1']!.isEmpty, isTrue);
      expect(store.changed, isEmpty);
      expect(c.history.canUndo, isFalse);
      expect(c.laser.strokes.single.active, isFalse);
      c.dispose();
    });

    test('hover shows the pointer dot only with the laser tool; switching tools clears it', () {
      final settings = ToolSettings();
      final c = DrawingController(store: _Store(), settings: settings);
      c.hover('p1', const Offset(4, 4));
      expect(c.laser.hoverAt, isNull);

      settings.tool = ToolKind.laser;
      c.hover('p1', const Offset(4, 4));
      expect(c.laser.hoverAt, const Offset(4, 4));
      c.hover('p1', null);
      expect(c.laser.hoverAt, isNull);

      c.pointerDown('p1', Offset.zero, kind: PointerDeviceKind.mouse, time: Duration.zero);
      settings.tool = ToolKind.pen;
      expect(c.laser.isVisible, isFalse);
      c.dispose();
    });
  });
}
