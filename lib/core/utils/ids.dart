import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Time-ordered unique identifiers (UUID v7) for documents, pages, strokes.
String newId() => _uuid.v7();
