import 'dart:async';

import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../../core/models/document_kind.dart';

enum SearchEntityType { document, folder }

/// One search hit. [snippet] contains the matched text with `[` `]` markers
/// around matches (rendered as highlights by the UI).
class SearchHit {
  const SearchHit({
    required this.entityId,
    required this.type,
    required this.title,
    required this.snippet,
    this.kind,
    this.updatedAt,
  });

  final String entityId;
  final SearchEntityType type;
  final String title;
  final String snippet;
  final DocumentKind? kind;
  final DateTime? updatedAt;
}

/// Full-text index over titles, folder names and document text (SQLite FTS5).
///
/// `body` is the extension point for handwriting recognition and OCR: anything
/// that produces text for a document writes it through [indexDocument].
class SearchRepository {
  SearchRepository(this._db);

  final AppDatabase _db;

  /// Caps indexed body size so a huge PDF cannot bloat the index.
  static const maxBodyChars = 200000;

  Future<void> indexDocument(String id, {required String title, String body = ''}) async {
    final text = body.length > maxBodyChars ? body.substring(0, maxBodyChars) : body;
    await _db.transaction(() async {
      await _remove(id, SearchEntityType.document);
      await _db.customInsert(
        'INSERT INTO search_index (entity_id, entity_type, title, body) VALUES (?, ?, ?, ?)',
        variables: [Variable(id), Variable(SearchEntityType.document.name), Variable(title), Variable(text)],
      );
    });
    _changed();
  }

  /// Text typed into a notebook's text boxes. Kept in its own row, so it
  /// never overwrites a PDF's extracted text in the document's main row;
  /// search reports both as the same document.
  Future<void> indexPageText(String id, {required String title, required String text}) async {
    final body = text.length > maxBodyChars ? text.substring(0, maxBodyChars) : text;
    await _db.transaction(() async {
      await _db.customStatement('DELETE FROM search_index WHERE entity_id = ? AND entity_type = ?', [id, _pageText]);
      if (body.trim().isEmpty) return;
      await _db.customInsert(
        'INSERT INTO search_index (entity_id, entity_type, title, body) VALUES (?, ?, ?, ?)',
        variables: [Variable(id), const Variable(_pageText), Variable(title), Variable(body)],
      );
    });
    _changed();
  }

  static const _pageText = 'pageText';

  Future<String> pageTextOf(String id) async {
    final row = await _db
        .customSelect(
          'SELECT body FROM search_index WHERE entity_id = ? AND entity_type = ? LIMIT 1',
          variables: [Variable(id), const Variable(_pageText)],
        )
        .getSingleOrNull();
    return row?.read<String>('body') ?? '';
  }

  /// Updates only the title, keeping the indexed body.
  Future<void> updateTitle(String id, String title) async {
    await _db.customUpdate(
      'UPDATE search_index SET title = ? WHERE entity_id = ?',
      variables: [Variable(title), Variable(id)],
    );
    _changed();
  }

  Future<void> indexFolder(String id, String name) async {
    await _db.transaction(() async {
      await _remove(id, SearchEntityType.folder);
      await _db.customInsert(
        'INSERT INTO search_index (entity_id, entity_type, title, body) VALUES (?, ?, ?, ?)',
        variables: [Variable(id), Variable(SearchEntityType.folder.name), Variable(name), const Variable('')],
      );
    });
    _changed();
  }

  Future<void> remove(String id) async {
    await _db.customStatement('DELETE FROM search_index WHERE entity_id = ?', [id]);
    _changed();
  }

  /// The FTS table is not a drift table, so drift cannot see writes to it:
  /// tell it, so open searches re-run.
  static const _indexTable = 'search_index';
  void _changed() => _db.notifyUpdates({const TableUpdate(_indexTable)});

  Future<void> _remove(String id, SearchEntityType type) =>
      _db.customStatement('DELETE FROM search_index WHERE entity_id = ? AND entity_type = ?', [id, type.name]);

  Future<String> bodyOf(String id) async {
    final row = await _db
        .customSelect(
          'SELECT body FROM search_index WHERE entity_id = ? AND entity_type = ? LIMIT 1',
          variables: [Variable(id), Variable(SearchEntityType.document.name)],
        )
        .getSingleOrNull();
    return row?.read<String>('body') ?? '';
  }

  /// Converts free user input into a safe FTS5 query: each token becomes a
  /// quoted prefix term, all terms must match. Returns null for empty input.
  static String? buildMatchQuery(String input) {
    final tokens = input
        .split(RegExp(r'[\s\p{P}\p{S}]+', unicode: true))
        .where((t) => t.isNotEmpty)
        .take(12)
        .map((t) => '"${t.replaceAll('"', '""')}"*');
    final query = tokens.join(' ');
    return query.isEmpty ? null : query;
  }

  /// Searches live (non-trashed) documents and folders, best matches first.
  /// Results for [input], re-run whenever the index, documents or folders
  /// change. (A drift query stream would be cached and miss index writes.)
  Stream<List<SearchHit>> watch(String input, {int limit = 60}) {
    final match = buildMatchQuery(input);
    if (match == null) return Stream.value(const []);
    StreamSubscription<void>? updates;
    var generation = 0;
    late final StreamController<List<SearchHit>> out;
    Future<void> run() async {
      final mine = ++generation;
      try {
        final hits = await _query(match, limit);
        if (mine == generation && !out.isClosed) out.add(hits);
      } catch (e, st) {
        if (!out.isClosed) out.addError(e, st);
      }
    }

    out = StreamController<List<SearchHit>>(
      onListen: () {
        unawaited(run());
        updates = _db
            .tableUpdates(const TableUpdateQuery.any())
            .where((u) => u.any((t) => const {_indexTable, 'documents', 'folders'}.contains(t.table)))
            .listen((_) => unawaited(run()));
      },
      onCancel: () => updates?.cancel(),
    );
    return out.stream;
  }

  Future<List<SearchHit>> _query(String match, int limit) {
    return _db
        .customSelect(
          '''
SELECT s.entity_id AS id,
       CASE WHEN s.entity_type = 'pageText' THEN 'document' ELSE s.entity_type END AS type,
       snippet(search_index, 3, '[', ']', '…', 14) AS snip,
       s.title AS title, d.kind AS kind, d.updated_at AS updated
FROM search_index s
LEFT JOIN documents d ON d.id = s.entity_id AND s.entity_type IN ('document', 'pageText')
LEFT JOIN folders f ON f.id = s.entity_id AND s.entity_type = 'folder'
WHERE search_index MATCH ?
  AND ((s.entity_type IN ('document', 'pageText') AND d.id IS NOT NULL AND d.trashed_at IS NULL)
    OR (s.entity_type = 'folder' AND f.id IS NOT NULL))
ORDER BY bm25(search_index, 0, 0, 8.0, 1.0)
LIMIT ?''',
          variables: [Variable(match), Variable(limit)],
        )
        .get()
        .then(
          (rows) => _firstPerEntity([
            for (final r in rows)
              SearchHit(
                entityId: r.read<String>('id'),
                type: SearchEntityType.values.byName(r.read<String>('type')),
                title: r.read<String>('title'),
                snippet: r.read<String?>('snip') ?? '',
                kind: r.read<int?>('kind') == null ? null : DocumentKind.values[r.read<int>('kind')],
                updatedAt: r.read<int?>('updated') == null
                    ? null
                    : DateTime.fromMillisecondsSinceEpoch(r.read<int>('updated')),
              ),
          ]),
        );
  }

  /// A document can match in its main row and in its text-box row; keep the
  /// better-ranked hit (rows arrive best first).
  static List<SearchHit> _firstPerEntity(List<SearchHit> hits) {
    final seen = <String>{};
    return [
      for (final h in hits)
        if (seen.add('${h.type.name}:${h.entityId}')) h,
    ];
  }
}
