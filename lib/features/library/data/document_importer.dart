import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/errors/app_exception.dart';
import '../../../core/filesystem/document_store.dart';
import '../../../core/models/page_spec.dart';
import '../../../core/services/clipboard_service.dart';
import '../../../core/services/save_coordinator.dart';
import '../../drawing/tools/tool_settings.dart';
import '../../editor/application/notebook_session.dart';
import '../../notes/markdown_syntax.dart';
import '../../search/search_repository.dart';
import 'library_repository.dart';

/// What a file becomes when imported into the library.
enum ImportKind { pdf, image, text }

/// Turns pictures into notebooks and Markdown or text files into notes.
/// (PDFs go through `PdfImportService`.)
class DocumentImporter {
  DocumentImporter({
    required this.store,
    required this.library,
    required this.search,
    required this.saves,
    required this.tools,
  });

  final DocumentStore store;
  final LibraryRepository library;
  final SearchRepository search;
  final SaveCoordinator saves;
  final ToolSettings tools;

  static const textExtensions = ['md', 'markdown', 'txt', 'text'];
  static const extensions = ['pdf', ...imageFileExtensions, ...textExtensions];

  /// Larger text files are refused rather than freezing the editor.
  static const maxTextBytes = 4 * 1024 * 1024;

  static ImportKind? kindOf(String path) {
    final ext = p.extension(path).toLowerCase().replaceFirst('.', '');
    if (ext == 'pdf') return ImportKind.pdf;
    if (imageFileExtensions.contains(ext)) return ImportKind.image;
    if (textExtensions.contains(ext)) return ImportKind.text;
    return null;
  }

  /// A note from a Markdown or plain-text file. A leading `# Heading`
  /// becomes the title (as Papyr writes it on export), otherwise the file
  /// name does.
  Future<String> importText(File file, {String? folderId}) async {
    final length = await file.length();
    if (length > maxTextBytes) {
      throw ImportValidationException('“${p.basename(file.path)}” is too large to open as a note (over 4 MB).');
    }
    final (title, body) = splitTitle(
      utf8.decode(await file.readAsBytes(), allowMalformed: true),
      fallback: p.basenameWithoutExtension(file.path),
    );
    final id = await library.createNote(title: title, folderId: folderId);
    await store.writeNote(id, body);
    await library.recordSave(id, excerpt: MarkdownSyntax.excerpt(body));
    final manifest = await store.readManifest(id);
    await search.indexDocument(id, title: manifest.title, body: MarkdownSyntax.toPlainText(body));
    return id;
  }

  /// The title and body of imported text: line endings normalised, a
  /// byte-order mark dropped, a first-line `# Title` taken as the title.
  static (String, String) splitTitle(String raw, {required String fallback}) {
    var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (text.startsWith('﻿')) text = text.substring(1);
    final lines = text.split('\n');
    final first = lines.indexWhere((l) => l.trim().isNotEmpty);
    if (first >= 0) {
      final m = RegExp(r'^#\s+(.+?)\s*#*\s*$').firstMatch(lines[first]);
      if (m != null) {
        var rest = lines.sublist(first + 1);
        while (rest.isNotEmpty && rest.first.trim().isEmpty) {
          rest = rest.sublist(1);
        }
        return (m[1]!, rest.join('\n'));
      }
    }
    return (fallback.trim().isEmpty ? 'Imported Note' : fallback.trim(), text);
  }

  /// A notebook with one page per picture, in the order given.
  Future<String> importImages(List<File> files, {String? folderId, String? title}) async {
    if (files.isEmpty) throw const ImportValidationException('Choose at least one picture.');
    final name = title ?? (files.length == 1 ? p.basenameWithoutExtension(files.single.path) : 'Pictures');
    final id = await library.createNotebook(
      title: name,
      folderId: folderId,
      width: NotebookSession.imagePageSide * 595 / 842,
      height: NotebookSession.imagePageSide,
      background: const PageBackground(style: PaperStyle.blank),
    );
    final session = NotebookSession(documentId: id, store: store, library: library, saves: saves, tools: tools);
    try {
      await session.open();
      final bytes = [for (final f in files) await f.readAsBytes()];
      await session.insertImagePages(bytes, afterIndex: 0);
      session.deletePage(0); // the blank page the notebook was created with
      await session.flush();
    } catch (_) {
      await session.close();
      await library.deletePermanently([id]);
      rethrow;
    }
    await session.close();
    return id;
  }
}
