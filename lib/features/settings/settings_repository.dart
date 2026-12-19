import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/material.dart' show ThemeMode;

import '../../core/database/app_database.dart';
import '../../core/models/page_spec.dart';

/// User preferences persisted in the `app_settings` key/value table.
class AppPreferences {
  const AppPreferences({
    this.themeMode = ThemeMode.system,
    this.defaultPaper = PaperStyle.ruled,
    this.defaultPageSizeId = 'a4',
    this.savedPageSizes = const [],
    this.stylusOnlyDrawing = false,
    this.searchHandwriting = true,
    this.checkForUpdates = true,
  });

  final ThemeMode themeMode;
  final PaperStyle defaultPaper;

  /// Id of a [PageSizeOption]: a preset name or a saved size.
  final String defaultPageSizeId;

  /// Page sizes the user saved, in the order they were added.
  final List<PageSizeOption> savedPageSizes;

  /// Presets first, then saved sizes.
  List<PageSizeOption> get pageSizes => [...PageSizeOption.presets, ...savedPageSizes];

  /// The default size; A4 if the saved default was deleted.
  PageSizeOption get defaultPageSize =>
      pageSizes.firstWhere((o) => o.id == defaultPageSizeId, orElse: () => PageSizeOption.presets.first);

  /// Adds [size], replacing a saved size with the same name.
  AppPreferences withSavedSize(PageSizeOption size) =>
      copyWith(savedPageSizes: [...savedPageSizes.where((o) => o.id != size.id), size]);

  AppPreferences withoutSavedSize(String id) => copyWith(savedPageSizes: [...savedPageSizes.where((o) => o.id != id)]);

  /// When true, mouse/trackpad drags scroll instead of drawing (stylus draws).
  final bool stylusOnlyDrawing;

  /// Recognise handwriting on this Mac so search can find it.
  final bool searchHandwriting;

  /// Ask GitHub once a day whether a newer version exists.
  final bool checkForUpdates;

  AppPreferences copyWith({
    ThemeMode? themeMode,
    PaperStyle? defaultPaper,
    String? defaultPageSizeId,
    List<PageSizeOption>? savedPageSizes,
    bool? stylusOnlyDrawing,
    bool? searchHandwriting,
    bool? checkForUpdates,
  }) => AppPreferences(
    themeMode: themeMode ?? this.themeMode,
    defaultPaper: defaultPaper ?? this.defaultPaper,
    defaultPageSizeId: defaultPageSizeId ?? this.defaultPageSizeId,
    savedPageSizes: savedPageSizes ?? this.savedPageSizes,
    stylusOnlyDrawing: stylusOnlyDrawing ?? this.stylusOnlyDrawing,
    searchHandwriting: searchHandwriting ?? this.searchHandwriting,
    checkForUpdates: checkForUpdates ?? this.checkForUpdates,
  );
}

class SettingsRepository {
  SettingsRepository(this._db);

  final AppDatabase _db;

  Future<AppPreferences> load() async {
    final rows = await _db.select(_db.appSettings).get();
    final map = {for (final r in rows) r.key: r.value};
    T pick<T extends Enum>(List<T> values, String key, T fallback) =>
        values.firstWhere((v) => v.name == map[key], orElse: () => fallback);
    return AppPreferences(
      themeMode: pick(ThemeMode.values, 'themeMode', ThemeMode.system),
      defaultPaper: pick(PaperStyle.paperStyles, 'defaultPaper', PaperStyle.ruled),
      // Older versions stored a preset name here, which is still a valid id.
      defaultPageSizeId: map['defaultPageSize'] ?? 'a4',
      savedPageSizes: _decodeSizes(map['savedPageSizes']),
      // On iPad the Pencil draws and fingers scroll, unless changed.
      stylusOnlyDrawing: map['stylusOnlyDrawing'] == null ? Platform.isIOS : map['stylusOnlyDrawing'] == 'true',
      searchHandwriting: map['searchHandwriting'] != 'false',
      checkForUpdates: map['checkForUpdates'] != 'false',
    );
  }

  Future<void> save(AppPreferences prefs) async {
    final entries = {
      'themeMode': prefs.themeMode.name,
      'defaultPaper': prefs.defaultPaper.name,
      'defaultPageSize': prefs.defaultPageSizeId,
      'savedPageSizes': jsonEncode([for (final o in prefs.savedPageSizes) o.toJson()]),
      'stylusOnlyDrawing': '${prefs.stylusOnlyDrawing}',
      'searchHandwriting': '${prefs.searchHandwriting}',
      'checkForUpdates': '${prefs.checkForUpdates}',
    };
    await _db.batch((b) {
      for (final e in entries.entries) {
        b.insert(
          _db.appSettings,
          AppSettingsCompanion.insert(key: e.key, value: e.value),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  /// A stored value outside [AppPreferences] (such as tool settings).
  Future<String?> readValue(String key) async =>
      (await (_db.select(_db.appSettings)..where((r) => r.key.equals(key))).getSingleOrNull())?.value;

  Future<void> writeValue(String key, String value) => _db
      .into(_db.appSettings)
      .insert(
        AppSettingsCompanion.insert(key: key, value: value),
        mode: InsertMode.insertOrReplace,
      );

  static List<PageSizeOption> _decodeSizes(String? raw) {
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [for (final item in list) ?PageSizeOption.fromJson(item)];
    } on FormatException {
      return const [];
    }
  }
}
