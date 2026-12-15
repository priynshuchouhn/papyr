import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/features/notes/markdown_controller.dart';
import 'package:papyr/features/notes/markdown_syntax.dart';

void main() {
  group('MarkdownSyntax', () {
    test('classifies headings, lists and fenced code', () {
      final kinds = MarkdownSyntax.classify([
        '# Title',
        '## Sub',
        '### Small',
        '- item',
        '  * nested',
        '3. third',
        '```',
        '# not a heading',
        '```',
        'plain',
      ]).map((i) => i.kind);
      expect(kinds, [
        LineKind.heading1,
        LineKind.heading2,
        LineKind.heading3,
        LineKind.bullet,
        LineKind.bullet,
        LineKind.numbered,
        LineKind.fence,
        LineKind.code,
        LineKind.fence,
        LineKind.paragraph,
      ]);
    });

    test('a hash without a space is not a heading', () {
      expect(MarkdownSyntax.classifyLine('#hashtag').kind, LineKind.paragraph);
    });

    test('inline tokens', () {
      final tokens = MarkdownSyntax.inline('a **b** *c* `d` [e](https://x.y)');
      expect(tokens.map((t) => t.kind), [InlineKind.bold, InlineKind.italic, InlineKind.code, InlineKind.link]);
      expect(tokens.last.url, 'https://x.y');
    });

    test('plain text strips syntax for search', () {
      const md = '# Bread\n- 500g **flour**\n```\ncode\n```\nsee [docs](https://a.b)';
      expect(MarkdownSyntax.toPlainText(md), 'Bread\n500g flour\ncode\nsee docs');
    });

    test('excerpt is capped', () {
      final e = MarkdownSyntax.excerpt('word ' * 200, maxChars: 20);
      expect(e.length, lessThanOrEqualTo(21));
      expect(e, endsWith('…'));
    });

    test('list continuation', () {
      expect(MarkdownSyntax.continuation('- milk'), '- ');
      expect(MarkdownSyntax.continuation('  * eggs'), '  * ');
      expect(MarkdownSyntax.continuation('9. nine'), '10. ');
      expect(MarkdownSyntax.continuation('- '), '');
      expect(MarkdownSyntax.continuation('text'), isNull);
    });
  });

  group('MarkdownEditingController', () {
    MarkdownEditingController controller(String text, {int? at, int? end}) {
      final c = MarkdownEditingController(
        text: text,
        theme: const MarkdownTheme(
          text: Colors.black,
          muted: Colors.grey,
          accent: Colors.indigo,
          codeBackground: Colors.white,
        ),
      );
      c.selection = TextSelection(baseOffset: at ?? text.length, extentOffset: end ?? at ?? text.length);
      return c;
    }

    test('Enter continues a list', () {
      final c = controller('- one');
      c.value = const TextEditingValue(text: '- one\n', selection: TextSelection.collapsed(offset: 6));
      expect(c.text, '- one\n- ');
      expect(c.selection.baseOffset, 8);
    });

    test('Enter on an empty item ends the list', () {
      final c = controller('- one\n- ');
      c.value = const TextEditingValue(text: '- one\n- \n', selection: TextSelection.collapsed(offset: 9));
      expect(c.text, '- one\n');
    });

    test('toggleWrap bolds and unbolds a selection', () {
      final c = controller('hello world', at: 0, end: 5);
      c.toggleWrap('**');
      expect(c.text, '**hello** world');
      c.toggleWrap('**');
      expect(c.text, 'hello world');
    });

    test('setLineKind switches heading level', () {
      final c = controller('Title', at: 2);
      c.setLineKind(LineKind.heading2);
      expect(c.text, '## Title');
      c.setLineKind(LineKind.paragraph);
      expect(c.text, 'Title');
    });

    test('insertLink and linkAt', () {
      final c = controller('', at: 0);
      c.insertLink('https://example.com', label: 'site');
      expect(c.text, '[site](https://example.com)');
      expect(c.linkAt(2), 'https://example.com');
    });
  });
}
