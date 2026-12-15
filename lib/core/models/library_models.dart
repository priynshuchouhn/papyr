import 'package:flutter/foundation.dart';

import 'document_kind.dart';

/// Library row for a document (metadata only; content lives on disk).
@immutable
class LibraryDocument {
  const LibraryDocument({
    required this.id,
    required this.title,
    required this.kind,
    required this.createdAt,
    required this.updatedAt,
    this.folderId,
    this.isFavorite = false,
    this.pageCount = 0,
    this.excerpt = '',
    this.openedAt,
    this.trashedAt,
  });

  final String id;
  final String title;
  final DocumentKind kind;
  final String? folderId;
  final bool isFavorite;
  final int pageCount;
  final String excerpt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? openedAt;
  final DateTime? trashedAt;

  bool get isTrashed => trashedAt != null;

  @override
  bool operator ==(Object other) =>
      other is LibraryDocument &&
      other.id == id &&
      other.title == title &&
      other.kind == kind &&
      other.folderId == folderId &&
      other.isFavorite == isFavorite &&
      other.pageCount == pageCount &&
      other.excerpt == excerpt &&
      other.updatedAt == updatedAt &&
      other.openedAt == openedAt &&
      other.trashedAt == trashedAt;

  @override
  int get hashCode => Object.hash(id, title, folderId, isFavorite, pageCount, updatedAt, trashedAt);
}

@immutable
class Folder {
  const Folder({required this.id, required this.name, required this.createdAt, required this.updatedAt, this.parentId});

  final String id;
  final String name;
  final String? parentId;
  final DateTime createdAt;
  final DateTime updatedAt;

  @override
  bool operator ==(Object other) =>
      other is Folder &&
      other.id == id &&
      other.name == name &&
      other.parentId == parentId &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(id, name, parentId, updatedAt);
}

/// What the main workspace is showing.
sealed class LibraryScope {
  const LibraryScope();
}

enum LibrarySection { all, recents, favorites, notebooks, trash }

final class SectionScope extends LibraryScope {
  const SectionScope(this.section);
  final LibrarySection section;

  @override
  bool operator ==(Object other) => other is SectionScope && other.section == section;
  @override
  int get hashCode => section.hashCode;
}

final class FolderScope extends LibraryScope {
  const FolderScope(this.folderId);
  final String folderId;

  @override
  bool operator ==(Object other) => other is FolderScope && other.folderId == folderId;
  @override
  int get hashCode => folderId.hashCode;
}

enum DocumentSort {
  modified('Date modified'),
  created('Date created'),
  title('Title');

  const DocumentSort(this.label);
  final String label;
}

/// Optional kind filter applied on top of a scope.
enum KindFilter {
  any('All'),
  notebooks('Notebooks'),
  pdfs('PDFs'),
  notes('Notes');

  const KindFilter(this.label);
  final String label;

  bool matches(DocumentKind kind) => switch (this) {
    KindFilter.any => true,
    KindFilter.notebooks => kind == DocumentKind.notebook,
    KindFilter.pdfs => kind == DocumentKind.pdf,
    KindFilter.notes => kind == DocumentKind.note,
  };
}
