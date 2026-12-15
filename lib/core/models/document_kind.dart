/// The origin of a document. Stored as an integer in SQLite; never reorder.
enum DocumentKind {
  /// Handwritten notebook with paper pages.
  notebook,

  /// Imported PDF; pages carry PDF backgrounds and can be annotated.
  pdf,

  /// Typed (markdown) note.
  note;

  String get label => switch (this) {
    DocumentKind.notebook => 'Notebook',
    DocumentKind.pdf => 'PDF',
    DocumentKind.note => 'Note',
  };

  /// Whether the document is edited on the ink canvas.
  bool get usesCanvas => this != DocumentKind.note;
}
