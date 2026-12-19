import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/app/theme/app_theme.dart';
import 'package:papyr/features/drawing/controller/drawing_controller.dart';
import 'package:papyr/features/drawing/geometry/stroke_outliner.dart';
import 'package:papyr/features/drawing/history/ink_edit.dart';
import 'package:papyr/features/drawing/model/page_ink.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/editor/application/viewport_controller.dart';
import 'package:papyr/features/editor/presentation/toolbar/editor_toolbar.dart';
import 'package:papyr/features/editor/presentation/toolbar/selection_bar.dart';
import 'package:papyr/features/editor/presentation/toolbar/tool_art.dart';
import 'package:papyr/features/editor/presentation/toolbar/toolbar_layout.dart';

class _Store implements InkStore {
  final ink = PageInk('p');
  @override
  PageInk? inkFor(String pageId) => pageId == 'p' ? ink : null;
  @override
  void inkChanged(String pageId) {}
}

/// A page at the top left of the editor, at 100 %.
class _FixedView implements ViewportDelegate {
  @override
  void applyZoom(double zoom, {Offset? focal}) {}
  @override
  void showPage(int index) {}
  @override
  double fitWidthZoom() => 1;
  @override
  Rect? viewRectOf(int pageIndex, Rect rect) => rect;
}

void main() {
  late _Store store;
  late DrawingController drawing;
  late ViewportController viewport;
  ToolSettings settings() => drawing.settings;

  setUp(() {
    store = _Store();
    drawing = DrawingController(store: store);
    viewport = ViewportController()..delegate = _FixedView();
  });
  tearDown(() {
    drawing.dispose();
    viewport.dispose();
  });

  Future<void> pump(WidgetTester tester, {Size size = const Size(1000, 760), bool reduceMotion = false}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: ToolbarLayoutBuilder(
            settings: settings(),
            builder: (context, layout) => Stack(
              children: [
                const Positioned.fill(
                  child: ColoredBox(color: Colors.white, key: ValueKey('page')),
                ),
                Positioned.fill(
                  child: SelectionBar(
                    drawing: drawing,
                    viewport: viewport,
                    pageIndexOf: (_) => 0,
                    clearArea: layout.clearArea,
                  ),
                ),
                Positioned.fill(
                  child: EditorToolbar(
                    drawing: drawing,
                    layout: layout,
                    onToggleRuler: () => drawing.toggleRuler('p', const Size(600, 800)),
                    reduceMotion: () async => reduceMotion,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Rect tray(WidgetTester tester) =>
      tester.getRect(find.descendant(of: find.byType(EditorToolbar), matching: find.byType(ClipRRect)).first);
  double lift(WidgetTester tester, ToolArt art) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((p) => p.painter)
      .whereType<ToolArtPainter>()
      .firstWhere((p) => p.art == art)
      .lift;
  double shown(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.ancestor(of: find.byType(RawGestureDetector), matching: find.byType(AnimatedOpacity)).first,
      )
      .opacity;

  void draw(String id, {double at = 300}) => drawing.commit(
    InkEdit(
      pageId: 'p',
      added: [
        Stroke(
          id: id,
          tool: StrokeTool.pen,
          color: 0xFF1F2430,
          width: 2,
          points: Float32List.fromList([at, at, 0.5, at + 80, at + 40, 0.5]),
        ),
      ],
    ),
  );

  testWidgets('keeps its size for every tool, docked at the bottom', (tester) async {
    await pump(tester);
    final rect = tray(tester);
    expect(rect.size, const Size(ToolbarLayout.length, ToolbarLayout.thickness));
    expect(rect.center.dx, 500);
    expect(rect.bottom, 760 - ToolbarLayout.margin);
    for (final tool in ToolKind.values) {
      settings().tool = tool;
      await tester.pumpAndSettle();
      expect(tray(tester), rect, reason: '$tool');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a tool picked by shortcut rises while the old one sinks', (tester) async {
    await pump(tester);
    expect(lift(tester, ToolArt.pen), 8);
    expect(lift(tester, ToolArt.eraser), 24);
    settings().tool = ToolKind.eraser; // what a shortcut does
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(lift(tester, ToolArt.pen), inExclusiveRange(8, 24));
    expect(lift(tester, ToolArt.eraser), inExclusiveRange(0, 24));
    await tester.pumpAndSettle();
    expect(lift(tester, ToolArt.pen), 24);
    expect(lift(tester, ToolArt.eraser), 8);
  });

  testWidgets('with Reduce Motion the change is immediate', (tester) async {
    await pump(tester, reduceMotion: true);
    settings().tool = ToolKind.eraser;
    await tester.pump();
    await tester.pump();
    expect(lift(tester, ToolArt.eraser), 8);
    settings().openToolbar(ToolbarDock.left);
    await tester.pump();
    await tester.pump();
    expect(tray(tester).size, const Size(ToolbarLayout.thickness, ToolbarLayout.length));
  });

  testWidgets('drags to an edge, shrinks in a corner, and opens again', (tester) async {
    await pump(tester);
    Future<void> dragTo(Offset to) async {
      final g = await tester.startGesture(tray(tester).center, kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 50));
      await g.moveTo(to);
      await tester.pump(const Duration(milliseconds: 500));
      expect(tray(tester).center, offsetMoreOrLessEquals(to, epsilon: 1));
      await g.up();
      await tester.pumpAndSettle();
    }

    await dragTo(const Offset(40, 400));
    expect(settings().toolbarDock, ToolbarDock.left);
    expect(tray(tester), const Rect.fromLTWH(14, 80, 72, 600));
    await dragTo(const Offset(500, 30));
    expect(settings().toolbarDock, ToolbarDock.top);
    expect(tray(tester).top, 14);

    await dragTo(const Offset(980, 740));
    expect(settings().toolbarCorner, ToolbarCorner.bottomRight);
    expect(tray(tester).size, const Size.square(64));
    settings().tool = ToolKind.highlighter;
    await tester.pumpAndSettle();
    expect(tray(tester).size, const Size.square(64), reason: 'a shortcut does not open it');

    await tester.tap(find.byTooltip('Open toolbar'));
    await tester.pumpAndSettle();
    expect(settings().toolbarCorner, isNull);
    expect(tray(tester).top, 14, reason: 'back on the edge it was on');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a slightly shaky click still picks the tool', (tester) async {
    await pump(tester);
    final g = await tester.startGesture(tester.getCenter(find.byTooltip('Eraser  (E)')), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(3, 2));
    await g.up();
    await tester.pumpAndSettle();
    expect(settings().tool, ToolKind.eraser);
    expect(settings().toolbarDock, ToolbarDock.bottom);
  });

  testWidgets('steps aside while the pen is down and lets it write there', (tester) async {
    await pump(tester);
    Duration at(int ms) => Duration(milliseconds: ms);
    void down() => drawing.pointerDown('p', const Offset(100, 100), kind: PointerDeviceKind.mouse, time: at(0));

    down();
    await tester.pump(at(60));
    expect(shown(tester), 1, reason: 'not for a dot');
    await tester.pump(at(100));
    expect(shown(tester), 0);
    await tester.pump(at(300));
    final page = tester.renderObject(find.byKey(const ValueKey('page')));
    expect(
      tester.hitTestOnBinding(tray(tester).center).path.any((e) => e.target == page),
      isTrue,
      reason: 'the page under the hidden bar takes the pen',
    );
    await drawing.pointerUp('p', const Offset(140, 120));
    await tester.pump(at(500));
    expect(shown(tester), 0, reason: 'still hidden between words');
    await tester.pump(at(500));
    expect(shown(tester), 1);

    settings().hideToolbarWhileWriting = false;
    down();
    await tester.pump(at(400));
    expect(shown(tester), 1);
    await drawing.pointerUp('p', const Offset(140, 120));
    await tester.pumpAndSettle();
  });

  testWidgets('options open on a second click and close on a click elsewhere', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Pen  (P)'));
    await tester.pumpAndSettle();
    expect(find.text('Opacity'), findsOneWidget);
    await tester.tap(find.byTooltip('6.0 pt'));
    await tester.pump();
    expect(settings().config(StrokeTool.pen).width, 6);
    await tester.drag(find.byType(Slider), const Offset(-60, 0));
    await tester.pump();
    expect(settings().opacityOf(StrokeTool.pen), lessThan(0.9));
    await tester.tapAt(const Offset(40, 40));
    await tester.pumpAndSettle();
    expect(find.text('Opacity'), findsNothing);

    await tester.tap(find.byTooltip('More tools'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Shape  (R)'));
    await tester.pumpAndSettle();
    expect(settings().tool, ToolKind.shape);
    expect(find.byTooltip('Ellipse (hold ⇧ to constrain)'), findsOneWidget);
    await tester.tap(find.byTooltip('Right'));
    await tester.pumpAndSettle();
    expect(tray(tester).right, 1000 - 14);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits a small window', (tester) async {
    await pump(tester, size: const Size(480, 420));
    expect(tray(tester).left, greaterThanOrEqualTo(0));
    expect(tray(tester).right, lessThanOrEqualTo(480));
    await tester.tap(find.byTooltip('Eraser  (E)'));
    expect(settings().tool, ToolKind.eraser);
    await tester.tap(find.byTooltip('Eraser  (E)'));
    await tester.pumpAndSettle();
    expect(find.text('Whole stroke'), findsOneWidget);
    settings().openToolbar(ToolbarDock.right);
    await tester.pumpAndSettle();
    expect(tray(tester).height, lessThanOrEqualTo(420));
    expect(tester.takeException(), isNull);
  });

  testWidgets('selection actions appear beside the selection', (tester) async {
    await pump(tester);
    draw('a');
    drawing.selectAll('p');
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    final bar = tester.getRect(find.byTooltip('Delete'));
    expect(bar.bottom, lessThan(300), reason: 'above the ink, not over it');
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(store.ink.strokes, isEmpty);
    expect(find.text('1 selected'), findsNothing);
  });

  test('toolbar place, opacity and pens survive a restart', () {
    final a = ToolSettings()
      ..openToolbar(ToolbarDock.right)
      ..shrinkToolbar(ToolbarCorner.topLeft)
      ..hideToolbarWhileWriting = false
      ..setOpacity(StrokeTool.pen, 0.4)
      ..saveCurrentPen();
    final b = ToolSettings()..restore(a.toJson());
    expect(b.toolbarDock, ToolbarDock.right);
    expect(b.toolbarCorner, ToolbarCorner.topLeft);
    expect(b.hideToolbarWhileWriting, isFalse);
    expect(b.opacityOf(StrokeTool.pen), 0.4);
    expect(b.opacityOf(StrokeTool.highlighter), 0.32);
    expect(b.presets.single.opacity, 0.4);
    expect(b.isCurrent(b.presets.single), isTrue);
  });

  test('opacity travels with the ink; older ink looks as before', () async {
    Stroke stroke(StrokeTool tool, int color) =>
        Stroke(id: 'x', tool: tool, color: color, width: 2, points: Float32List.fromList([0, 0, 0.5]));
    expect(ToolStyle.of(stroke(StrokeTool.pen, 0xFF112233)).opacity, 1);
    expect(ToolStyle.of(stroke(StrokeTool.pencil, 0xFF112233)).opacity, 0.78);
    expect(ToolStyle.of(stroke(StrokeTool.highlighter, 0xFF112233)).opacity, 0.32);

    drawing.settings
      ..tool = ToolKind.highlighter
      ..setOpacity(StrokeTool.highlighter, 0.6);
    drawing.pointerDown('p', const Offset(10, 10), kind: PointerDeviceKind.mouse, time: Duration.zero);
    drawing.pointerMove('p', const Offset(90, 10), time: const Duration(milliseconds: 20));
    await drawing.pointerUp('p', const Offset(90, 10));
    final saved = Stroke.fromJson(store.ink.strokes.single.toJson());
    expect(ToolStyle.of(saved).opacity, closeTo(0.6, 0.01));
    drawing
      ..selectAll('p')
      ..recolorSelection(0xFFE03131);
    final recoloured = store.ink.strokes.single;
    expect(recoloured.color & 0xFFFFFF, 0xE03131);
    expect(ToolStyle.of(recoloured).opacity, closeTo(0.6, 0.01), reason: 'a new colour keeps the opacity');
  });
}
