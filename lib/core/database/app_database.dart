import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import '../models/document_kind.dart';

part 'app_database.g.dart';

@DataClassName('FolderRow')
class Folders extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get parentId => text().nullable().references(Folders, #id, onDelete: KeyAction.cascade)();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('DocumentRow')
@TableIndex(name: 'documents_folder', columns: {#folderId})
@TableIndex(name: 'documents_updated', columns: {#updatedAt})
class Documents extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  IntColumn get kind => intEnum<DocumentKind>()();
  TextColumn get folderId => text().nullable().references(Folders, #id, onDelete: KeyAction.setNull)();
  BoolColumn get isFavorite => boolean().withDefault(const Constant(false))();
  IntColumn get pageCount => integer().withDefault(const Constant(0))();
  TextColumn get excerpt => text().withDefault(const Constant(''))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get openedAt => integer().nullable()();
  IntColumn get trashedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('SettingRow')
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// SQLite metadata store. Opened on a background isolate so queries never
/// block the UI thread.
@DriftDatabase(tables: [Folders, Documents, AppSettings])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  factory AppDatabase.open(File file) => AppDatabase(NativeDatabase.createInBackground(file));

  factory AppDatabase.inMemory() => AppDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;

  static const _createSearchIndex =
      'CREATE VIRTUAL TABLE IF NOT EXISTS search_index USING fts5('
      'entity_id UNINDEXED, entity_type UNINDEXED, title, body, '
      "tokenize = 'unicode61 remove_diacritics 2')";

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement(_createSearchIndex);
    },
    onUpgrade: (m, from, to) async {
      // Add numbered steps here, e.g.:
      // if (from < 2) await m.addColumn(documents, documents.someColumn);
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      if (executor.dialect == SqlDialect.sqlite) {
        await customSelect('PRAGMA journal_mode = WAL').get();
      }
      // Self-heal if the FTS table was lost (e.g. restored from an old copy).
      await customStatement(_createSearchIndex);
    },
  );
}
