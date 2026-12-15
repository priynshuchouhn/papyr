/// A deliberately small markdown dialect for typed notes:
/// `#`/`##`/`###` headings, `-`/`*` bullets, `1.` numbered lists,
/// fenced code blocks, `**bold**`, `*italic*`, `` `code` `` and `[text](url)`.
///
/// Pure Dart so it is shared by the live editor, export and tests.
library;

enum LineKind { paragraph, heading1, heading2, heading3, bullet, numbered, fence, code }

class LineInfo {
  const LineInfo(this.kind, {this.prefixLength = 0, this.indent = 0, this.number});
  final LineKind kind;

  /// Length of the syntax prefix (e.g. "## " or "- ").
  final int prefixLength;
  final int indent;
  final int? number;

  bool get isList => kind == LineKind.bullet || kind == LineKind.numbered;
}

enum InlineKind { bold, italic, code, link }

class InlineToken {
  const InlineToken(this.kind, this.start, this.end, this.contentStart, this.contentEnd, {this.url});
  final InlineKind kind;

  /// Whole token range, markers included.
  final int start;
  final int end;

  /// Visible text range.
  final int contentStart;
  final int contentEnd;
  final String? url;
}

abstract final class MarkdownSyntax {
  static final _heading = RegExp(r'^(#{1,3})\s+');
  static final _bullet = RegExp(r'^(\s*)([-*+])\s+');
  static final _numbered = RegExp(r'^(\s*)(\d{1,4})[.)]\s+');
  static final _inline = RegExp(
    r'(`[^`\n]+`)|(\[[^\]\n]+\]\([^)\s]+\))|(\*\*[^*\n]+\*\*)|(__[^_\n]+__)|(\*[^*\s][^*\n]*\*)|(_[^_\s][^_\n]*_)',
  );

  /// Classifies every line, tracking fenced code blocks.
  static List<LineInfo> classify(List<String> lines) {
    var inCode = false;
    return [
      for (final line in lines)
        () {
          if (line.trimLeft().startsWith('```')) {
            inCode = !inCode;
            return const LineInfo(LineKind.fence);
          }
          if (inCode) return const LineInfo(LineKind.code);
          return classifyLine(line);
        }(),
    ];
  }

  static LineInfo classifyLine(String line) {
    final h = _heading.firstMatch(line);
    if (h != null) {
      final kind = [LineKind.heading1, LineKind.heading2, LineKind.heading3][h.group(1)!.length - 1];
      return LineInfo(kind, prefixLength: h.end);
    }
    final b = _bullet.firstMatch(line);
    if (b != null) return LineInfo(LineKind.bullet, prefixLength: b.end, indent: b.group(1)!.length);
    final n = _numbered.firstMatch(line);
    if (n != null) {
      return LineInfo(
        LineKind.numbered,
        prefixLength: n.end,
        indent: n.group(1)!.length,
        number: int.parse(n.group(2)!),
      );
    }
    return const LineInfo(LineKind.paragraph);
  }

  static List<InlineToken> inline(String text) {
    final tokens = <InlineToken>[];
    for (final m in _inline.allMatches(text)) {
      final s = m.start, e = m.end;
      if (m.group(1) != null) {
        tokens.add(InlineToken(InlineKind.code, s, e, s + 1, e - 1));
      } else if (m.group(2) != null) {
        final close = text.indexOf('](', s);
        tokens.add(InlineToken(InlineKind.link, s, e, s + 1, close, url: text.substring(close + 2, e - 1)));
      } else if (m.group(3) != null || m.group(4) != null) {
        tokens.add(InlineToken(InlineKind.bold, s, e, s + 2, e - 2));
      } else {
        tokens.add(InlineToken(InlineKind.italic, s, e, s + 1, e - 1));
      }
    }
    return tokens;
  }

  /// Plain text for search indexing and excerpts.
  static String toPlainText(String markdown) {
    final lines = markdown.split('\n');
    final info = classify(lines);
    final out = StringBuffer();
    for (var i = 0; i < lines.length; i++) {
      if (info[i].kind == LineKind.fence) continue;
      var line = lines[i].substring(info[i].prefixLength);
      line = line.replaceAllMapped(_inline, (m) {
        final t = inline(m.group(0)!).firstOrNull;
        return t == null ? m.group(0)! : m.group(0)!.substring(t.contentStart, t.contentEnd);
      });
      out.writeln(line);
    }
    return out.toString().trim();
  }

  /// Short preview for library cards.
  static String excerpt(String markdown, {int maxChars = 280}) {
    final plain = toPlainText(markdown).replaceAll(RegExp(r'\n{2,}'), '\n');
    return plain.length <= maxChars ? plain : '${plain.substring(0, maxChars).trimRight()}…';
  }

  /// Text to insert when Enter is pressed at the end of [line], continuing a
  /// list; null when the line is not a list item. An empty item ends the list
  /// (returns '' so the caller removes the prefix).
  static String? continuation(String line) {
    final info = classifyLine(line);
    if (!info.isList) return null;
    if (line.substring(info.prefixLength).trim().isEmpty) return '';
    final indent = ' ' * info.indent;
    if (info.kind == LineKind.bullet) return '$indent${line.trimLeft()[0]} ';
    return '$indent${(info.number ?? 0) + 1}. ';
  }
}
