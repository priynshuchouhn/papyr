import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart' show TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/features/drawing/controller/drawing_controller.dart';
import 'package:papyr/features/drawing/model/page_ink.dart';
import 'package:papyr/features/drawing/model/page_item.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/export/pdf_document_builder.dart';
import 'package:pdfrx/pdfrx.dart';

class _Store implements InkStore {
  final pages = {'p': PageInk('p')};
  @override
  PageInk? inkFor(String pageId) => pages[pageId];
  @override
  void inkChanged(String pageId) {}
}

const bold = TextMarks(bold: true);

void main() {
  group('style runs', () {
    test('move with edits; typed text takes the style before it', () {
      // "Hello world" with "world" bold.
      var runs = [const TextRun(6, 11, bold)];
      runs = RichRuns.adjust(runs, 'Hello world', 'Hello big world');
      expect(runs, [const TextRun(10, 15, bold)], reason: 'text typed before the run pushes it along');
      runs = RichRuns.adjust(runs, 'Hello big world', 'Hello big worlds');
      expect(runs, [const TextRun(10, 16, bold)], reason: 'typing at its end continues it');
      runs = RichRuns.adjust(runs, 'Hello big worlds', 'Hello worlds');
      expect(runs, [const TextRun(6, 12, bold)]);
      runs = RichRuns.adjust(runs, 'Hello worlds', 'Hello ');
      expect(runs, isEmpty);
    });

    test('apply merges neighbours and drops plain text; JSON round trip', () {
      var runs = RichRuns.apply(const [], 10, 2, 5, (m) => m.withMark(TextMark.bold, true));
      runs = RichRuns.apply(runs, 10, 5, 8, (m) => m.withMark(TextMark.bold, true));
      expect(runs, [const TextRun(2, 8, bold)]);
      runs = RichRuns.apply(runs, 10, 4, 6, (m) => m.copyWith(color: () => 0xFFE03131));
      expect(runs, hasLength(3));
      final item = TextItem(id: 't', origin: Offset.zero, width: 200, text: '0123456789', runs: runs);
      final back = PageItem.fromJson(item.toJson())! as TextItem;
      expect(back.runs, runs);
      // Runs past the end of the text (a hand-edited file) are cut off.
      final broken = {...item.toJson(), 'text': '0123'};
      expect((PageItem.fromJson(broken)! as TextItem).runs, [const TextRun(2, 4, bold)]);
    });

    test('lists: toggle on and off, numbering, Return continues and ends them', () {
      var (text, runs, _, _) = TextLists.toggle('Milk\nEggs', const [], 0, 9, numbered: false);
      expect(text, '• Milk\n• Eggs');
      (text, runs, _, _) = TextLists.toggle(text, runs, 0, text.length, numbered: false);
      expect(text, 'Milk\nEggs');
      (text, runs, _, _) = TextLists.toggle(text, runs, 0, text.length, numbered: true);
      expect(text, '1. Milk\n2. Eggs');
      expect(TextLists.continueAfterReturn('1. Milk\n2. Eggs\n', 16), ('1. Milk\n2. Eggs\n3. ', 19));
      expect(TextLists.continueAfterReturn('• Milk\n• \n', 10), ('• Milk\n', 7), reason: 'an empty item ends the list');
      expect(TextLists.continueAfterReturn('Milk\n', 5), isNull);
    });
  });

  group('editing', () {
    late DrawingController d;
    late _Store store;
    setUp(() {
      store = _Store();
      d = DrawingController(store: store, settings: ToolSettings()..tool = ToolKind.text);
      d.pointerDown('p', const Offset(50, 50), kind: PointerDeviceKind.mouse, time: Duration.zero);
      d.pointerUp('p', const Offset(50, 50));
    });

    TextItem saved() => store.pages['p']!.items.single as TextItem;

    test('⌘B on a selection; with nothing selected it styles what is typed next', () {
      d.updateEditingText('Buy milk', const TextSelection.collapsed(offset: 8));
      d.updateEditingText('Buy milk', const TextSelection(baseOffset: 4, extentOffset: 8));
      d.toggleMark(TextMark.bold);
      expect(d.markActive(TextMark.bold), isTrue);
      d.updateEditingText('Buy milk', const TextSelection.collapsed(offset: 8));
      d.toggleMark(TextMark.bold); // off for what comes next
      d.toggleMark(TextMark.italic);
      d.updateEditingText('Buy milk now', const TextSelection.collapsed(offset: 12));
      d.finishTextEdit();
      expect(saved().runs, [const TextRun(4, 8, bold), const TextRun(8, 12, TextMarks(italic: true))]);
    });

    test('a colour with text selected colours only that text', () {
      d.updateEditingText('Due Friday', const TextSelection(baseOffset: 4, extentOffset: 10));
      d.setTextStyle(color: 0xFFE03131);
      d.finishTextEdit();
      expect(saved().runs, [const TextRun(4, 10, TextMarks(color: 0xFFE03131))]);
      expect(saved().color, TextItem.defaultColor);
    });

    test('Return in a list adds the next item; styling a selected box is undoable', () {
      d.updateEditingText('Plan', const TextSelection.collapsed(offset: 4));
      d.toggleList(numbered: true);
      expect(d.editing!.text, '1. Plan');
      d.updateEditingText('1. Plan\n', const TextSelection.collapsed(offset: 8));
      expect(d.editing!.text, '1. Plan\n2. ');
      expect(d.editing!.selection.baseOffset, 11);
      d.updateEditingText('1. Plan\n2. Ship', const TextSelection.collapsed(offset: 15));
      d.finishTextEdit();
      expect(saved().text, '1. Plan\n2. Ship');

      d.settings.tool = ToolKind.select;
      d.selectAll('p');
      d.toggleMark(TextMark.underline);
      expect(saved().runs.single.marks.underline, isTrue);
      expect(saved().runs.single.end, saved().text.length);
      d.undo();
      expect(saved().runs, isEmpty);
    });
  });

  test('PDF export keeps bold, italic and colour per word', () async {
    await pdfrxInitialize(tmpPath: (await Directory.systemTemp.createTemp('pdfrx')).path);
    final t = TextItem(
      id: 't',
      origin: const Offset(40, 60),
      width: 400,
      text: 'Plain bold italic red',
      runs: const [
        TextRun(6, 10, bold),
        TextRun(11, 17, TextMarks(italic: true)),
        TextRun(18, 21, TextMarks(color: 0xFFE03131, underline: true)),
      ],
    );
    final lines = t.layoutLines();
    expect(lines.single.segments.map((s) => s.text), ['Plain ', 'bold', ' ', 'italic', ' ', 'red']);
    expect(lines.single.segments[1].left, greaterThan(lines.single.segments[0].left));
    final bytes = await PdfDocumentBuilder.build([
      ExportPage(
        spec: const PageSpec(
          id: 'p',
          width: 600,
          height: 800,
          background: PageBackground(style: PaperStyle.blank),
        ),
        strokes: const [],
        images: const [],
        texts: [ExportText(origin: t.origin, lines: lines, fontSize: t.fontSize, color: t.color)],
      ),
    ], title: 'Rich');
    final raw = String.fromCharCodes(bytes);
    expect(raw, contains('Helvetica-Bold'));
    expect(raw, contains('Helvetica-Oblique'));
    final doc = await PdfDocument.openData(bytes);
    try {
      final text = (await doc.pages.single.loadText())?.fullText ?? '';
      expect(text.replaceAll(RegExp(r'\s+'), ' ').trim(), 'Plain bold italic red');
    } finally {
      await doc.dispose();
    }
  });
}
