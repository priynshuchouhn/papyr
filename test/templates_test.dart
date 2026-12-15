import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/features/drawing/render/paper_geometry.dart';
import 'package:papyr/features/export/pdf_document_builder.dart';
import 'package:papyr/features/settings/settings_repository.dart';
import 'package:pdfrx/pdfrx.dart';

const _sizes = {
  'A4': Size(595.28, 841.89),
  'A5': Size(419.53, 595.28),
  'Widescreen': Size(960, 540),
  'Square': Size(680, 680),
  'Smallest': Size(minPageDimension, minPageDimension),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('paper geometry', () {
    test('every style stays on the page at every size', () {
      for (final style in PaperStyle.paperStyles) {
        for (final MapEntry(key: name, value: size) in _sizes.entries) {
          final geo = PaperGeometry.of(size, PageBackground(style: style));
          final page = (Offset.zero & size).inflate(0.01);
          for (final l in geo.lines) {
            expect(page.contains(l.a) && page.contains(l.b), isTrue, reason: '${style.name} on $name: $l');
          }
          for (final d in geo.dots) {
            expect(page.contains(d), isTrue, reason: '${style.name} on $name: dot $d');
          }
          for (final label in geo.labels) {
            expect(page.contains(label.at), isTrue, reason: '${style.name} on $name: ${label.text}');
          }
          if (style != PaperStyle.blank && name != 'Smallest') {
            expect(geo.isEmpty, isFalse, reason: '${style.name} on $name draws nothing');
          }
        }
      }
    });

    test('templates have their parts', () {
      const a4 = Size(595.28, 841.89);
      PaperGeometry of(PaperStyle s, [Size size = a4]) => PaperGeometry.of(size, PageBackground(style: s));

      expect(of(PaperStyle.cornell).labels.map((l) => l.text), ['Cues', 'Notes', 'Summary']);
      expect(of(PaperStyle.dailyPlanner).labels.map((l) => l.text), contains('7:00'));
      expect(of(PaperStyle.dailyPlanner).labels.map((l) => l.text), contains('21:00'));
      expect(of(PaperStyle.dailyPlanner).labels.map((l) => l.text), contains('Notes'));
      expect(
        of(PaperStyle.dailyPlanner, const Size(419.53, 595.28)).labels.map((l) => l.text),
        isNot(contains('Notes')),
        reason: 'no notes column on narrow pages',
      );

      final week = of(PaperStyle.weeklyPlanner).labels.map((l) => l.text).toList();
      expect(week, containsAll(['Monday', 'Sunday', 'Notes', 'Week of']));

      // Music: staves of five evenly spaced lines.
      final staffLines = of(PaperStyle.music).lines.where((l) => l.a.dy == l.b.dy).map((l) => l.a.dy).toList();
      expect(staffLines.length % 5, 0);
      expect(staffLines[1] - staffLines[0], closeTo(staffLines[4] - staffLines[3], 1e-9));

      // To-do: one box (four strong lines) per ruled line.
      final todo = of(PaperStyle.todo).lines;
      final rows = todo.where((l) => l.ink == PaperInk.line).length;
      expect(todo.where((l) => l.ink == PaperInk.strong).length, 1 + rows * 4);

      // Engineering: every fifth line is heavier.
      final eng = of(PaperStyle.engineering).lines.where((l) => l.a.dx == 0).toList();
      expect(eng.where((l) => l.ink == PaperInk.line).length, eng.length ~/ 5);
    });
  });

  group('page model', () {
    test('template backgrounds round trip; unknown styles open as blank', () {
      for (final style in PaperStyle.templates) {
        final bg = PageBackground(style: style);
        expect(PageBackground.fromJson(bg.toJson()), bg);
      }
      expect(PageBackground.fromJson({'type': 'fromTheFuture'}).style, PaperStyle.blank);
    });

    test('saved page sizes validate their input', () {
      final ok = PageSizeOption.fromJson({'name': ' Field ', 'width': 300, 'height': 400});
      expect(ok?.label, 'Field');
      expect(ok?.isSaved, isTrue);
      expect(PageSizeOption.fromJson({'name': 'Tiny', 'width': 10, 'height': 400}), isNull);
      expect(PageSizeOption.fromJson({'name': '', 'width': 300, 'height': 400}), isNull);
      expect(PageSizeOption.fromJson('junk'), isNull);
    });
  });

  group('preferences', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase.inMemory());
    tearDown(() => db.close());

    test('saved sizes and a saved default persist', () async {
      final repo = SettingsRepository(db);
      final field = PageSizeOption.saved('Field', width: 300, height: 450);
      var prefs = (await repo.load()).withSavedSize(field).copyWith(defaultPageSizeId: field.id);
      // Saving again under the same name replaces it.
      prefs = prefs.withSavedSize(PageSizeOption.saved('Field', width: 310, height: 450));
      await repo.save(prefs);

      final loaded = await repo.load();
      expect(loaded.savedPageSizes, hasLength(1));
      expect(loaded.defaultPageSize.width, 310);
      expect(loaded.pageSizes.first.id, 'a4');

      await repo.save(loaded.withoutSavedSize(field.id));
      expect((await repo.load()).defaultPageSize.id, 'a4', reason: 'a deleted default falls back to A4');
    });

    test('settings from older versions still load', () async {
      await db.into(db.appSettings).insert(AppSettingsCompanion.insert(key: 'defaultPageSize', value: 'letter'));
      await db.into(db.appSettings).insert(AppSettingsCompanion.insert(key: 'savedPageSizes', value: '{not json'));
      final prefs = await SettingsRepository(db).load();
      expect(prefs.defaultPageSize.label, 'US Letter');
      expect(prefs.savedPageSizes, isEmpty);
    });
  });

  test('PDF export draws templates as vector lines with real text labels', () async {
    await pdfrxInitialize(tmpPath: (await Directory.systemTemp.createTemp('pdfrx')).path);
    final bytes = await PdfDocumentBuilder.build([
      const ExportPage(
        spec: PageSpec(
          id: 'w',
          width: 960,
          height: 540,
          background: PageBackground(style: PaperStyle.weeklyPlanner),
        ),
        strokes: [],
      ),
    ], title: 'Week');
    final doc = await PdfDocument.openData(bytes);
    try {
      final text = (await doc.pages.single.loadText())?.fullText ?? '';
      expect(text, contains('Monday'));
      expect(text, contains('Notes'));
    } finally {
      await doc.dispose();
    }
  });
}
