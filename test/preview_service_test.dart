import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/document_kind.dart';
import 'package:papyr/core/models/document_manifest.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/features/library/data/preview_service.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late DocumentStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_preview_test');
    final paths = AppPaths(Directory(p.join(tmp.path, 'data')));
    await paths.ensureCreated();
    store = DocumentStore(paths);
  });

  tearDown(() => tmp.delete(recursive: true));

  Future<void> notebook(String id) async {
    final now = DateTime(2026);
    await store.writeManifest(
      DocumentManifest(
        id: id,
        kind: DocumentKind.notebook,
        title: 'Lesson',
        createdAt: now,
        updatedAt: now,
        pages: const [
          PageSpec(
            id: 'p1',
            width: 600,
            height: 800,
            background: PageBackground(style: PaperStyle.ruled),
          ),
        ],
      ),
    );
  }

  testWidgets('a document without a preview gets one, once', (tester) async {
    await tester.runAsync(() async {
      await notebook('a');
      final service = PreviewService(store);
      expect(await store.thumbnailFile('a').exists(), isFalse);

      final both = await Future.wait([service.ensure('a'), service.ensure('a')]);
      expect(both, [true, true]);
      final file = store.thumbnailFile('a');
      expect(await file.length(), greaterThan(100));

      // An existing preview is kept as it is.
      final stamp = await file.lastModified();
      expect(await service.ensure('a'), isTrue);
      expect(await file.lastModified(), stamp);
    });
  });

  testWidgets('a document that cannot be drawn is not retried', (tester) async {
    await tester.runAsync(() async {
      final service = PreviewService(store);
      expect(await service.ensure('missing'), isFalse);
      await notebook('missing');
      expect(await service.ensure('missing'), isFalse);
    });
  });
}
