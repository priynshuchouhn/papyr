import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/library_models.dart';
import 'app_paths.dart';
import 'atomic_file.dart';

/// Where a document sits in the library: kept in `meta.json` beside its
/// manifest so another device reading the same folder sees it too.
@immutable
class DocumentMeta {
  const DocumentMeta({this.folderId, this.favorite = false, this.trashedAt});

  final String? folderId;
  final bool favorite;
  final DateTime? trashedAt;

  Map<String, Object?> toJson() => {
    'folder': folderId,
    'favorite': favorite,
    'trashedAt': trashedAt?.millisecondsSinceEpoch,
  };

  static DocumentMeta? fromJson(Object? json) {
    if (json is! Map) return null;
    final folder = json['folder'], trashed = json['trashedAt'];
    return DocumentMeta(
      folderId: folder is String && folder.isNotEmpty ? folder : null,
      favorite: json['favorite'] == true,
      trashedAt: trashed is num ? DateTime.fromMillisecondsSinceEpoch(trashed.toInt()) : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DocumentMeta &&
      other.folderId == folderId &&
      other.favorite == favorite &&
      other.trashedAt?.millisecondsSinceEpoch == trashedAt?.millisecondsSinceEpoch;

  @override
  int get hashCode => Object.hash(folderId, favorite, trashedAt?.millisecondsSinceEpoch);
}

/// Library structure as files: `documents/<id>/meta.json` and
/// `folders/<id>.json`. The database mirrors these, and can be rebuilt
/// from them.
class LibraryFiles {
  LibraryFiles(this.paths);

  final AppPaths paths;

  File metaFile(String docId) => File(p.join(paths.documentDir(docId).path, 'meta.json'));
  File folderFile(String folderId) => File(p.join(paths.foldersDir.path, '$folderId.json'));

  Future<void> writeMeta(String docId, DocumentMeta meta) async {
    if (!await paths.documentDir(docId).exists()) return;
    await AtomicFile.writeString(metaFile(docId), jsonEncode(meta.toJson()));
  }

  Future<DocumentMeta?> readMeta(String docId) async {
    try {
      return DocumentMeta.fromJson(jsonDecode(await metaFile(docId).readAsString()));
    } on Object {
      return null; // missing, half-synced or damaged: the database keeps what it knew
    }
  }

  Future<void> writeFolder(Folder f) async {
    await paths.foldersDir.create(recursive: true);
    await AtomicFile.writeString(
      folderFile(f.id),
      jsonEncode({
        'id': f.id,
        'name': f.name,
        'parent': f.parentId,
        'createdAt': f.createdAt.millisecondsSinceEpoch,
        'updatedAt': f.updatedAt.millisecondsSinceEpoch,
      }),
    );
  }

  Future<void> deleteFolder(String id) async {
    final f = folderFile(id);
    if (await f.exists()) await f.delete();
  }

  /// Every readable folder file, by id. Unreadable ones are left out.
  Future<Map<String, Folder>> readFolders() async {
    final out = <String, Folder>{};
    if (!await paths.foldersDir.exists()) return out;
    await for (final entity in paths.foldersDir.list()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      final id = p.basenameWithoutExtension(entity.path);
      if (!_plainId(id)) continue; // e.g. "x (conflicted copy).json"
      try {
        final json = jsonDecode(await entity.readAsString());
        if (json is! Map) continue;
        final name = json['name'], parent = json['parent'], created = json['createdAt'], updated = json['updatedAt'];
        if (name is! String) continue;
        out[id] = Folder(
          id: id,
          name: name,
          parentId: parent is String && parent.isNotEmpty ? parent : null,
          createdAt: DateTime.fromMillisecondsSinceEpoch(created is num ? created.toInt() : 0),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(updated is num ? updated.toInt() : 0),
        );
      } on Object {
        continue;
      }
    }
    return out;
  }

  /// Ids Papyr makes: letters, digits and dashes.
  static bool _plainId(String id) => RegExp(r'^[A-Za-z0-9-]+$').hasMatch(id);
  static bool isPlainId(String id) => _plainId(id);
}
