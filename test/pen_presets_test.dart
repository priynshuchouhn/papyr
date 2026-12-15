import 'dart:convert';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/app/providers.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/shared/widgets/color_picker.dart';

void main() {
  test('custom colours: newest first, no repeats, capped, removable', () {
    final s = ToolSettings();
    for (var i = 0; i < ToolSettings.maxCustomColors + 3; i++) {
      s.addCustomColor(0xFF000000 + i);
    }
    expect(s.customColors, hasLength(ToolSettings.maxCustomColors));
    expect(s.customColors.first, 0xFF000000 + ToolSettings.maxCustomColors + 2);
    s.addCustomColor(s.customColors.last);
    expect(s.customColors.toSet(), hasLength(ToolSettings.maxCustomColors), reason: 'moved to the front, not added');
    s.addCustomColor(0x00123456);
    expect(s.customColors.first, 0xFF123456, reason: 'always opaque');
    s.removeCustomColor(0xFF123456);
    expect(s.customColors, isNot(contains(0xFF123456)));
  });

  test('saved pens switch tool, colour and width in one step', () {
    final s = ToolSettings()
      ..tool = ToolKind.highlighter
      ..setColor(StrokeTool.highlighter, 0xFF8CE99A)
      ..setWidth(StrokeTool.highlighter, 20);
    expect(s.saveCurrentPen(), isTrue);
    expect(s.saveCurrentPen(), isFalse, reason: 'already saved');
    s
      ..tool = ToolKind.pen
      ..setColor(StrokeTool.pen, 0xFFE03131);
    s.saveCurrentPen();
    expect([for (final p in s.presets) p.tool], [StrokeTool.highlighter, StrokeTool.pen]);

    var notified = 0;
    s.addListener(() => notified++);
    s.applyPreset(s.presets.first);
    expect(notified, 1);
    expect(s.tool, ToolKind.highlighter);
    expect(s.config(StrokeTool.highlighter).width, 20);
    expect(s.isCurrent(s.presets.first), isTrue);
    expect(s.isCurrent(s.presets.last), isFalse);

    s.removePreset(s.presets.first);
    expect(s.presets.single.color, 0xFFE03131);
  });

  test('settings survive a round trip and broken values fall back to defaults', () {
    final s = ToolSettings()
      ..setColor(StrokeTool.pencil, 0xFF2B8A3E)
      ..setWidth(StrokeTool.pencil, 2.6)
      ..eraserMode = EraserMode.stroke
      ..textFontSize = 24
      ..addCustomColor(0xFF00AA88);
    s.saveCurrentPen();
    final again = ToolSettings()..restore(jsonDecode(jsonEncode(s.toJson())) as Map<String, Object?>);
    expect(again.config(StrokeTool.pencil).color, 0xFF2B8A3E);
    expect(again.config(StrokeTool.pencil).width, 2.6);
    expect(again.eraserMode, EraserMode.stroke);
    expect(again.textFontSize, 24);
    expect(again.customColors, [0xFF00AA88]);
    expect(again.presets, s.presets);

    final broken = ToolSettings()
      ..restore({
        'ink': {'pen': 'nonsense'},
        'eraserMode': 'laser beam',
        'presets': [
          {'tool': 'crayon', 'color': 1, 'width': 2},
          {'tool': 'pen', 'color': 0xFF000000, 'width': 999},
        ],
        'customColors': ['red', 0xFF112233],
      });
    expect(broken.config(StrokeTool.pen).color, 0xFF1F2430);
    expect(broken.eraserMode, EraserMode.precise);
    expect(broken.presets.single.width, 40, reason: 'clamped');
    expect(broken.customColors, [0xFF112233]);
  });

  test('tool settings are saved and loaded again on the next launch', () async {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    ProviderContainer launch() => ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);

    final first = launch();
    final s = first.read(toolSettingsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50)); // initial load
    s
      ..addCustomColor(0xFFAB12CD)
      ..setColor(StrokeTool.pen, 0xFFAB12CD);
    s.saveCurrentPen();
    await Future<void>.delayed(const Duration(milliseconds: 700)); // debounced write
    first.dispose();

    final second = launch();
    addTearDown(second.dispose);
    final t = second.read(toolSettingsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(t.customColors, [0xFFAB12CD]);
    expect(t.config(StrokeTool.pen).color, 0xFFAB12CD);
    expect(t.presets.single.color, 0xFFAB12CD);
  });

  test('hex colours read and write', () {
    expect(hexOf(const Color(0xFF1F2430)), '1F2430');
    expect(parseHex('#1f2430'), const Color(0xFF1F2430));
    expect(parseHex('f00'), const Color(0xFFFF0000));
    expect(parseHex('12345'), isNull);
    expect(parseHex('zzzzzz'), isNull);
  });
}
