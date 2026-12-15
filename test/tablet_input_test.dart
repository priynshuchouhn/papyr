import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/features/drawing/controller/drawing_controller.dart';
import 'package:papyr/features/drawing/model/page_ink.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/shared/widgets/context_menu.dart';

class _Store implements InkStore {
  final pages = {'p1': PageInk('p1')};
  @override
  PageInk? inkFor(String pageId) => pages[pageId];
  @override
  void inkChanged(String pageId) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Apple Pencil double-tap', () {
    test('switchEraser toggles between the eraser and the tool before it', () {
      final s = ToolSettings()..tool = ToolKind.highlighter;
      s.pencilTap('switchEraser');
      expect(s.tool, ToolKind.eraser);
      s.pencilTap('switchEraser');
      expect(s.tool, ToolKind.highlighter);
    });

    test('switchPrevious goes back to the last tool; other choices change nothing', () {
      final s = ToolSettings()
        ..tool = ToolKind.pen
        ..tool = ToolKind.lasso;
      s.pencilTap('switchPrevious');
      expect(s.tool, ToolKind.pen);
      s.pencilTap('switchPrevious');
      expect(s.tool, ToolKind.lasso);
      s.pencilTap('ignore');
      s.pencilTap('showColorPalette');
      expect(s.tool, ToolKind.lasso);
    });
  });

  group('fingers', () {
    late _Store store;
    late DrawingController drawing;

    setUp(() {
      store = _Store();
      drawing = DrawingController(store: store, settings: ToolSettings());
    });

    void writeWith(PointerDeviceKind kind, {Duration at = Duration.zero}) {
      drawing.pointerDown('p1', const Offset(10, 10), kind: kind, time: at);
      drawing.pointerMove('p1', const Offset(40, 40), time: at + const Duration(milliseconds: 16));
    }

    test('a second finger just after the first takes the stroke back (a pinch, not writing)', () async {
      writeWith(PointerDeviceKind.touch);
      expect(drawing.cancelFreshTouch(const Duration(milliseconds: 120)), isTrue);
      await drawing.pointerUp('p1', const Offset(40, 40));
      expect(store.pages['p1']!.strokes, isEmpty);
    });

    test('a stroke under way, or one from the Pencil, is kept', () async {
      writeWith(PointerDeviceKind.touch);
      expect(drawing.cancelFreshTouch(const Duration(seconds: 1)), isFalse);
      await drawing.pointerUp('p1', const Offset(40, 40));
      expect(store.pages['p1']!.strokes, hasLength(1));

      writeWith(PointerDeviceKind.stylus, at: const Duration(seconds: 5));
      expect(drawing.cancelFreshTouch(const Duration(seconds: 5, milliseconds: 50)), isFalse);
      await drawing.pointerUp('p1', const Offset(40, 40));
      expect(store.pages['p1']!.strokes, hasLength(2));
    });
  });

  testWidgets('press and hold opens a context menu, even over something that opens on tap', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: ContextMenuRegion(
            entries: () => [MenuEntry('Rename', onSelected: () {})],
            child: Draggable<int>(
              data: 1,
              feedback: const SizedBox(),
              child: GestureDetector(
                onTap: () => opened++,
                child: const SizedBox(width: 120, height: 160, child: ColoredBox(color: Colors.white)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.longPress(find.byType(ColoredBox).first);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    expect(opened, 0);
  });
}
