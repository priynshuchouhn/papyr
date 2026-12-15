import 'package:flutter/material.dart';

import 'markdown_syntax.dart';

/// Colours and fonts used to style markdown while editing.
class MarkdownTheme {
  const MarkdownTheme({required this.text, required this.muted, required this.accent, required this.codeBackground});
  final Color text;
  final Color muted;
  final Color accent;
  final Color codeBackground;

  static const mono = 'Menlo';
  static const monoFallback = ['Consolas', 'Courier New', 'monospace'];
}

/// A [TextEditingController] that renders the markdown source with live
/// styling (syntax markers stay visible but quiet) and offers formatting
/// commands. The stored text is always plain markdown.
class MarkdownEditingController extends TextEditingController {
  MarkdownEditingController({super.text, required this.theme});

  MarkdownTheme theme;

  // ------------------------------------------------------------- styling

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final base = style ?? const TextStyle();
    if (withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    final lines = text.split('\n');
    final info = MarkdownSyntax.classify(lines);
    final children = <InlineSpan>[];
    final mono = base.copyWith(
      fontFamily: MarkdownTheme.mono,
      fontFamilyFallback: MarkdownTheme.monoFallback,
      fontSize: (base.fontSize ?? 15) * 0.9,
      backgroundColor: theme.codeBackground,
    );
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final li = info[i];
      switch (li.kind) {
        case LineKind.fence:
          children.add(
            TextSpan(
              text: line,
              style: mono.copyWith(color: theme.muted),
            ),
          );
        case LineKind.code:
          children.add(TextSpan(text: line, style: mono));
        case LineKind.heading1 || LineKind.heading2 || LineKind.heading3:
          final scale = {LineKind.heading1: 1.6, LineKind.heading2: 1.32, LineKind.heading3: 1.14}[li.kind]!;
          final heading = base.copyWith(
            fontSize: (base.fontSize ?? 15) * scale,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            height: 1.35,
          );
          children
            ..add(
              TextSpan(
                text: line.substring(0, li.prefixLength),
                style: heading.copyWith(color: theme.muted),
              ),
            )
            ..addAll(_inline(line.substring(li.prefixLength), heading));
        case LineKind.bullet || LineKind.numbered:
          children
            ..add(
              TextSpan(
                text: line.substring(0, li.prefixLength),
                style: base.copyWith(color: theme.accent, fontWeight: FontWeight.w600),
              ),
            )
            ..addAll(_inline(line.substring(li.prefixLength), base));
        case LineKind.paragraph:
          children.addAll(_inline(line, base));
      }
      if (i < lines.length - 1) children.add(TextSpan(text: '\n', style: base));
    }
    return TextSpan(style: base, children: children);
  }

  List<InlineSpan> _inline(String text, TextStyle style) {
    final tokens = MarkdownSyntax.inline(text);
    if (tokens.isEmpty) return [TextSpan(text: text, style: style)];
    final marker = style.copyWith(color: theme.muted, fontWeight: FontWeight.w400);
    final out = <InlineSpan>[];
    var pos = 0;
    for (final t in tokens) {
      if (t.start > pos) out.add(TextSpan(text: text.substring(pos, t.start), style: style));
      final content = text.substring(t.contentStart, t.contentEnd);
      final contentStyle = switch (t.kind) {
        InlineKind.bold => style.copyWith(fontWeight: FontWeight.w700),
        InlineKind.italic => style.copyWith(fontStyle: FontStyle.italic),
        InlineKind.code => style.copyWith(
          fontFamily: MarkdownTheme.mono,
          fontFamilyFallback: MarkdownTheme.monoFallback,
          fontSize: (style.fontSize ?? 15) * 0.9,
          backgroundColor: theme.codeBackground,
        ),
        InlineKind.link => style.copyWith(
          color: theme.accent,
          decoration: TextDecoration.underline,
          decorationColor: theme.accent.withValues(alpha: 0.4),
        ),
      };
      out
        ..add(TextSpan(text: text.substring(t.start, t.contentStart), style: marker))
        ..add(TextSpan(text: content, style: contentStyle))
        ..add(TextSpan(text: text.substring(t.contentEnd, t.end), style: marker));
      pos = t.end;
    }
    if (pos < text.length) out.add(TextSpan(text: text.substring(pos), style: style));
    return out;
  }

  // ------------------------------------------------------ list continuation

  @override
  set value(TextEditingValue newValue) {
    final old = super.value;
    final adjusted = _continueList(old, newValue) ?? newValue;
    super.value = adjusted;
  }

  /// When a single newline was typed at the end of a list item, continue the
  /// list; on an empty item, end the list instead.
  static TextEditingValue? _continueList(TextEditingValue old, TextEditingValue next) {
    if (!old.selection.isValid || !old.selection.isCollapsed || !next.selection.isCollapsed) return null;
    if (next.text.length != old.text.length + 1) return null;
    final at = old.selection.start;
    if (at < 0 || at >= next.text.length || next.text[at] != '\n') return null;
    if (next.text.substring(0, at) != old.text.substring(0, at)) return null;
    final lineStart = old.text.lastIndexOf('\n', at - 1) + 1;
    final line = old.text.substring(lineStart, at);
    final cont = MarkdownSyntax.continuation(line);
    if (cont == null) return null;
    if (cont.isEmpty) {
      // Empty item: remove its marker and do not add a new line.
      final text = old.text.replaceRange(lineStart, at, '');
      return TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: lineStart),
      );
    }
    final text = next.text.replaceRange(at + 1, at + 1, cont);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: at + 1 + cont.length),
    );
  }

  // ------------------------------------------------------------ commands

  TextSelection get _sel {
    final s = selection;
    return s.isValid ? s : TextSelection.collapsed(offset: text.length);
  }

  /// Toggles an inline marker (`**`, `*`, `` ` ``) around the selection.
  void toggleWrap(String marker) {
    final s = _sel;
    final t = text;
    final m = marker.length;
    final before = s.start >= m ? t.substring(s.start - m, s.start) : '';
    final after = s.end + m <= t.length ? t.substring(s.end, s.end + m) : '';
    if (before == marker && after == marker) {
      final updated = t.replaceRange(s.end, s.end + m, '').replaceRange(s.start - m, s.start, '');
      super.value = TextEditingValue(
        text: updated,
        selection: TextSelection(baseOffset: s.start - m, extentOffset: s.end - m),
      );
      return;
    }
    final selected = t.substring(s.start, s.end);
    super.value = TextEditingValue(
      text: t.replaceRange(s.start, s.end, '$marker$selected$marker'),
      selection: s.isCollapsed
          ? TextSelection.collapsed(offset: s.start + m)
          : TextSelection(baseOffset: s.start + m, extentOffset: s.end + m),
    );
  }

  /// Sets the block type of every line touched by the selection.
  void setLineKind(LineKind kind) {
    final s = _sel;
    final t = text;
    final start = t.lastIndexOf('\n', s.start - 1) + 1;
    var end = t.indexOf('\n', s.end);
    if (end < 0) end = t.length;
    final lines = t.substring(start, end).split('\n');
    final allAlready = lines.every((l) => MarkdownSyntax.classifyLine(l).kind == kind);
    var n = 0;
    final updated = [
      for (final l in lines)
        () {
          final body = l.substring(MarkdownSyntax.classifyLine(l).prefixLength);
          if (allAlready) return body;
          return switch (kind) {
            LineKind.heading1 => '# $body',
            LineKind.heading2 => '## $body',
            LineKind.heading3 => '### $body',
            LineKind.bullet => '- $body',
            LineKind.numbered => '${++n}. $body',
            _ => body,
          };
        }(),
    ].join('\n');
    super.value = TextEditingValue(
      text: t.replaceRange(start, end, updated),
      selection: TextSelection.collapsed(offset: start + updated.length),
    );
  }

  /// Wraps the selected lines in a fenced code block.
  void insertCodeBlock() {
    final s = _sel;
    final t = text;
    final start = t.lastIndexOf('\n', s.start - 1) + 1;
    var end = t.indexOf('\n', s.end);
    if (end < 0) end = t.length;
    final body = t.substring(start, end);
    final block = '```\n$body\n```';
    super.value = TextEditingValue(
      text: t.replaceRange(start, end, block),
      selection: TextSelection.collapsed(offset: start + 4 + body.length),
    );
  }

  void insertLink(String url, {String? label}) {
    final s = _sel;
    final t = text;
    final selected = t.substring(s.start, s.end);
    final linkText = selected.isNotEmpty ? selected : (label ?? url);
    final link = '[$linkText]($url)';
    super.value = TextEditingValue(
      text: t.replaceRange(s.start, s.end, link),
      selection: TextSelection.collapsed(offset: s.start + link.length),
    );
  }

  /// The link URL at [offset], if the caret is inside a link.
  String? linkAt(int offset) {
    final t = text;
    if (offset < 0 || offset > t.length) return null;
    final lineStart = t.lastIndexOf('\n', offset - 1) + 1;
    var lineEnd = t.indexOf('\n', offset);
    if (lineEnd < 0) lineEnd = t.length;
    final line = t.substring(lineStart, lineEnd);
    final rel = offset - lineStart;
    for (final token in MarkdownSyntax.inline(line)) {
      if (token.kind == InlineKind.link && rel >= token.start && rel <= token.end) return token.url;
    }
    return null;
  }
}
