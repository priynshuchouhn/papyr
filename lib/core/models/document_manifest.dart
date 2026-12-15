import 'package:flutter/foundation.dart';

import '../errors/app_exception.dart';
import 'document_kind.dart';
import 'page_spec.dart';

/// Contents of `document.json`: the ordered list of pages of one document.
@immutable
class DocumentManifest {
  const DocumentManifest({
    required this.id,
    required this.kind,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.pages,
    this.recordings = const [],
  });

  /// Bump when the on-disk format changes and add a step to [_migrate].
  static const currentSchema = 1;

  final String id;
  final DocumentKind kind;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<PageSpec> pages;

  /// Audio recorded with this document, oldest first.
  final List<AudioRecording> recordings;

  DocumentManifest copyWith({
    String? title,
    DateTime? updatedAt,
    List<PageSpec>? pages,
    List<AudioRecording>? recordings,
  }) => DocumentManifest(
    id: id,
    kind: kind,
    title: title ?? this.title,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    pages: pages ?? this.pages,
    recordings: recordings ?? this.recordings,
  );

  Map<String, Object?> toJson() => {
    'schema': currentSchema,
    'id': id,
    'kind': kind.name,
    'title': title,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'pages': [for (final p in pages) p.toJson()],
    if (recordings.isNotEmpty) 'recordings': [for (final r in recordings) r.toJson()],
  };

  factory DocumentManifest.fromJson(Map<String, Object?> raw) {
    final json = _migrate(raw);
    return DocumentManifest(
      id: json['id']! as String,
      kind: DocumentKind.values.byName(json['kind']! as String),
      title: json['title'] as String? ?? 'Untitled',
      createdAt: DateTime.parse(json['createdAt']! as String).toLocal(),
      updatedAt: DateTime.parse(json['updatedAt']! as String).toLocal(),
      pages: [
        for (final p in (json['pages'] as List?) ?? const <Object?>[])
          PageSpec.fromJson((p! as Map).cast<String, Object?>()),
      ],
      recordings: [for (final r in (json['recordings'] as List?) ?? const <Object?>[]) ?AudioRecording.fromJson(r)],
    );
  }

  static Map<String, Object?> _migrate(Map<String, Object?> json) {
    final schema = (json['schema'] as num?)?.toInt() ?? 1;
    if (schema > currentSchema) {
      throw StorageException('This document was created by a newer version of Papyr (format $schema).');
    }
    // Future: if (schema < 2) { json = _v1ToV2(json); }
    return json;
  }
}

/// One audio recording kept with a document, in `audio/<id>.m4a`.
@immutable
class AudioRecording {
  const AudioRecording({required this.id, required this.title, required this.createdAt, required this.duration});

  final String id;
  final String title;
  final DateTime createdAt;
  final Duration duration;

  String get fileName => '$id.m4a';

  AudioRecording copyWith({String? title, Duration? duration}) =>
      AudioRecording(id: id, title: title ?? this.title, createdAt: createdAt, duration: duration ?? this.duration);

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'ms': duration.inMilliseconds,
  };

  static AudioRecording? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], created = json['createdAt'];
    if (id is! String || id.contains('/') || id.contains(r'\') || id.startsWith('.')) return null;
    final at = created is String ? DateTime.tryParse(created)?.toLocal() : null;
    if (at == null) return null;
    return AudioRecording(
      id: id,
      title: json['title'] as String? ?? 'Recording',
      createdAt: at,
      duration: Duration(milliseconds: (json['ms'] as num?)?.toInt() ?? 0),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AudioRecording &&
      other.id == id &&
      other.title == title &&
      other.createdAt == createdAt &&
      other.duration == duration;

  @override
  int get hashCode => Object.hash(id, title, createdAt, duration);
}
