import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/errors/app_exception.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/document_manifest.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/export/backup_service.dart';
import 'package:papyr/features/export/pdf_document_builder.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/pdf_viewer/pdf_page_renderer.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:path/path.dart' as p;

Stroke _line(String id) => Stroke(
  id: id,
  tool: StrokeTool.pen,
  color: 0xFF223344,
  width: 3,
  points: Float32List.fromList([10, 10, 0.5, 50, 60, 0.6, 120, 80, 0.5]),
);

void main() {
  group('Backup', () {
    late Directory tmp;
    late AppPaths paths;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('papyr_backup_test');
      paths = AppPaths(Directory(p.join(tmp.path, 'a')));
      await paths.ensureCreated();
    });

    tearDown(() => tmp.delete(recursive: true));

    ({AppDatabase db, DocumentStore store, LibraryRepository repo, SearchRepository search, BackupService backup})
    world(AppPaths paths) {
      final db = AppDatabase.inMemory();
      final store = DocumentStore(paths);
      final search = SearchRepository(db);
      final repo = LibraryRepository(db, store, search);
      return (db: db, store: store, repo: repo, search: search, backup: BackupService(paths, store, repo, search));
    }

    test('round trip restores folders, documents, ink and search', () async {
      final a = world(paths);
      final parent = await a.repo.createFolder('School');
      final child = await a.repo.createFolder('Physics', parentId: parent);
      final nb = await a.repo.createNotebook(
        title: 'Optics',
        folderId: child,
        width: 595,
        height: 842,
        background: const PageBackground(style: PaperStyle.ruled),
      );
      final page = (await a.store.readManifest(nb)).pages.first.id;
      await a.store.writePageJson(nb, page, InkCodec.encode([_line('s1')]));
      final note = await a.repo.createNote(title: 'Lens notes');
      await a.store.writeNote(note, 'focal length');
      await a.search.indexDocument(note, title: 'Lens notes', body: 'focal length');

      final zip = await a.backup.createBackup();
      await a.db.close();

      final otherPaths = AppPaths(Directory(p.join(tmp.path, 'b')));
      await otherPaths.ensureCreated();
      final b = world(otherPaths);
      final summary = await b.backup.restore(zip);
      expect(summary.documents, 2);
      expect(summary.folders, 2);

      final restored = await b.repo.getDocument(nb);
      expect(restored!.folderId, child);
      final ink = InkCodec.decode(await b.store.readPageJson(nb, page));
      expect(ink.single.id, 's1');
      expect(await b.store.readNote(note), 'focal length');
      expect((await b.search.watch('focal').first).map((h) => h.entityId), [note]);
      await b.db.close();
    });

    test('rejects archives with path traversal', () async {
      final w = world(paths);
      final evil = File(p.join(tmp.path, 'evil.papyrbackup'));
      final archive = Archive()
        ..add(ArchiveFile.string('manifest.json', jsonEncode({'format': 'papyr-backup', 'version': 1})))
        ..add(ArchiveFile.string('../../escaped.txt', 'x'));
      await evil.writeAsBytes(ZipEncoder().encode(archive));
      await expectLater(w.backup.restore(evil), throwsA(isA<ImportValidationException>()));
      expect(File(p.join(tmp.path, 'escaped.txt')).existsSync(), isFalse);
      await w.db.close();
    });

    test('rejects files that are not Papyr backups', () async {
      final w = world(paths);
      final junk = File(p.join(tmp.path, 'junk.papyrbackup'))..writeAsStringSync('hello');
      await expectLater(w.backup.restore(junk), throwsA(isA<ImportValidationException>()));
      await w.db.close();
    });
  });

  group('Manifest', () {
    final base = {
      'schema': 1,
      'id': 'doc-1',
      'kind': 'notebook',
      'title': 'T',
      'createdAt': DateTime(2026).toIso8601String(),
      'updatedAt': DateTime(2026).toIso8601String(),
      'pages': [
        {
          'id': 'p1',
          'width': 595,
          'height': 842,
          'background': {'type': 'grid', 'spacing': 20},
        },
      ],
    };

    test('round trips through JSON', () {
      final m = DocumentManifest.fromJson(base);
      final again = DocumentManifest.fromJson(jsonDecode(jsonEncode(m.toJson())) as Map<String, Object?>);
      expect(again.pages.single.background, const PageBackground(style: PaperStyle.grid, spacing: 20));
      expect(again.title, 'T');
    });

    test('refuses a newer schema instead of guessing', () {
      expect(() => DocumentManifest.fromJson({...base, 'schema': 99}), throwsA(isA<StorageException>()));
    });
  });

  group('PDF export', () {
    test('builds a valid PDF with one page per spec', () async {
      final bytes = await PdfDocumentBuilder.build([
        ExportPage(
          spec: const PageSpec(
            id: 'a',
            width: 595,
            height: 842,
            background: PageBackground(style: PaperStyle.dotted),
          ),
          strokes: [_line('s1')],
        ),
        const ExportPage(
          spec: PageSpec(
            id: 'b',
            width: 842,
            height: 595,
            background: PageBackground(style: PaperStyle.blank),
          ),
          strokes: [],
        ),
      ], title: 'Export');
      final text = latin1.decode(bytes);
      expect(text, startsWith('%PDF-'));
      expect(RegExp(r'/Type\s*/Page\b').allMatches(text).length, 2);
    });
  });

  group('PDF highlight snapping', () {
    // Two lines of 10pt glyphs.
    final chars = [
      for (var i = 0; i < 20; i++) Rect.fromLTWH(100 + i * 8.0, 100, 8, 12),
      for (var i = 0; i < 20; i++) Rect.fromLTWH(100 + i * 8.0, 130, 8, 12),
    ];

    test('a stroke over one line snaps to that line only', () {
      final bands = PdfPageRenderer.computeHighlightBands(chars, [const Offset(110, 107), const Offset(170, 105)])!;
      expect(bands, hasLength(1));
      expect(bands.single.start.dy, closeTo(106, 2));
      expect(bands.single.start.dx, lessThanOrEqualTo(110));
      expect(bands.single.end.dx, greaterThanOrEqualTo(170));
    });

    test('no text nearby returns null (keep freehand)', () {
      expect(PdfPageRenderer.computeHighlightBands(chars, [const Offset(500, 500), const Offset(560, 500)]), isNull);
      expect(PdfPageRenderer.computeHighlightBands(const [], [const Offset(0, 0)]), isNull);
    });
  });
}
