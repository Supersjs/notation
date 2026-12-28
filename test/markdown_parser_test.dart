import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/markdown/document_export.dart';
import 'package:notes/markdown/latex_export.dart';
import 'package:notes/markdown/live_markdown.dart';
import 'package:notes/markdown/markdown_parser.dart';
import 'package:notes/markdown/tex_formula.dart';

void main() {
  test('inline formats', () {
    final b = parseMarkdown('a **b *c*** ~~d~~ `e` f').single;
    final r = {for (final x in b.runs) x.text: x};
    expect(r['b ']!.bold, isTrue);
    expect(r['c']!.bold && r['c']!.italic, isTrue);
    expect(r['d']!.strike, isTrue);
    expect(r['e']!.code, isTrue);
    expect(b.runs.map((x) => x.text).join(), 'a b c d e f');
  });

  test('blocks', () {
    final b = parseMarkdown('# T\n- x\n2. y\nplain');
    expect(b.map((x) => x.type), [
      MdBlockType.heading,
      MdBlockType.bullet,
      MdBlockType.numbered,
      MdBlockType.paragraph
    ]);
    expect(b[0].level, 1);
    expect(b[2].level, 2);
  });

  test('unmatched markers stay literal, source offsets are right', () {
    final src = 'x * y\n**bold**';
    final b = parseMarkdown(src);
    expect(b[0].runs.map((x) => x.text).join(), 'x * y');
    final run = b[1].runs.single;
    expect(src.substring(run.src, run.src + run.text.length), 'bold');
  });

  group('formulas', () {
    test(r'$...$ is a formula inside a line', () {
      final runs = parseMarkdown(r'the area is $\pi r^2$ here').single.runs;
      expect(runs.map((r) => (r.text, r.math)), [('the area is ', false), (r'\pi r^2', true), (' here', false)]);
      expect(runs[1].src, 'the area is \$'.length); // the source offset of the formula itself
    });

    test(r'$$...$$ on its own line is a display formula', () {
      final block = parseMarkdown(r'$$\frac{a}{b}$$').single;
      expect(block.type, MdBlockType.math);
      expect(block.runs.single.text, r'\frac{a}{b}');
      expect(block.runs.single.math, isTrue);
    });

    test('markdown marks inside a formula are left alone', () {
      final runs = parseMarkdown(r'*a* and $x_1 * y_2$').single.runs;
      expect(runs.where((r) => r.math).single.text, r'x_1 * y_2');
      expect(runs.first.italic, isTrue);
    });

    test('money is not a formula', () {
      final runs = parseMarkdown(r'it costs $5 and then $6 more').single.runs;
      expect(runs.any((r) => r.math), isFalse);
      expect(runs.map((r) => r.text).join(), r'it costs $5 and then $6 more');
    });

    test('a lone dollar sign stays text', () {
      expect(parseMarkdown(r'a $ b').single.runs.any((r) => r.math), isFalse);
      expect(parseMarkdown(r'open $x never closed').single.runs.any((r) => r.math), isFalse);
    });

    test('formulas work inside bold and in list items', () {
      final bold = parseMarkdown(r'**so $x$ it is**').single.runs;
      expect(bold.where((r) => r.math).single.bold, isTrue);
      final item = parseMarkdown(r'- $a+b$').single;
      expect(item.type, MdBlockType.bullet);
      expect(item.runs.single.math, isTrue);
    });

    test('multi-line display math block preserves inner LaTeX and offsets', () {
      const src = 'before\n  \$\$  \n  a + b\n  = c  \n  \$\$\nafter';
      final blocks = parseMarkdown(src);
      expect(blocks.map((b) => b.type), [MdBlockType.paragraph, MdBlockType.math, MdBlockType.paragraph]);
      final math = blocks[1];
      expect(math.start, 'before\n'.length);
      expect(math.end, src.length - '\nafter'.length);
      expect(blocks[2].start, math.end + 1);
      final run = math.runs.single;
      expect(run.math, isTrue);
      expect(run.text, 'a + b\n  = c');
      expect(src.substring(run.src, run.src + run.text.length), run.text);
    });

    test('empty and whitespace-only multi-line display math blocks parse safely', () {
      for (final src in const ['\$\$\n\$\$', '\$\$\n   \n\$\$']) {
        final block = parseMarkdown(src).single;
        expect(block.type, MdBlockType.math);
        expect(block.start, 0);
        expect(block.end, src.length);
        expect(block.runs.single.math, isTrue);
        expect(block.runs.single.text, '');
        expect(block.runs.single.src, '\$\$\n'.length);
      }
    });

    test('unclosed multi-line display math stays plain paragraphs', () {
      const src = '\$\$\na + b\nafter';
      final blocks = parseMarkdown(src);
      expect(blocks.map((b) => b.type), [MdBlockType.paragraph, MdBlockType.paragraph, MdBlockType.paragraph]);
      expect(blocks.first.runs.single.text, '\$\$');
    });

    test('dollar fences inside fenced code blocks are not treated as math', () {
      const src = '```tex\n\$\$\na + b\n\$\$\n```';
      final block = parseMarkdown(src).single;
      expect(block.type, MdBlockType.code);
      expect(block.lang, 'tex');
      expect(block.code, '\$\$\na + b\n\$\$');
    });

    test('table-like lines inside multi-line math stay math', () {
      const src = '\$\$\n| a | b |\n|---|---|\n| 1 | 2 |\n\$\$';
      final block = parseMarkdown(src).single;
      expect(block.type, MdBlockType.math);
      expect(block.runs.single.text, '| a | b |\n|---|---|\n| 1 | 2 |');
    });

    test('reparsed handles adding, removing and editing multi-line math delimiters', () {
      const plain = 'intro\n\$\$\na + b\n= c\n\$\$\noutro';
      final blocks = parseMarkdown(plain);
      expect(blocks.map((b) => b.type), [MdBlockType.paragraph, MdBlockType.math, MdBlockType.paragraph]);

      // Editing inside the math block stays incremental and preserves exact offsets.
      final edited = plain.replaceFirst('= c', '= d');
      final inc = reparsed(plain, blocks, edited);
      expect(inc.changedFrom, isNotNull);
      expect(inc.blocks.map((b) => (b.type, b.start, b.end)), parseMarkdown(edited).map((b) => (b.type, b.start, b.end)));
      expect(inc.blocks[1].runs.single.text, 'a + b\n= d');

      // Removing the closing delimiter triggers a full reparse back to paragraphs.
      final unclosed = plain.replaceFirst('\n\$\$', '');
      final full1 = reparsed(plain, blocks, unclosed);
      expect(full1.changedFrom, isNull);
      expect(full1.blocks.map((b) => b.type), parseMarkdown(unclosed).map((b) => b.type));
      expect(full1.blocks.every((b) => b.type == MdBlockType.paragraph), isTrue);

      // Adding the closing delimiter back triggers a full reparse into a math block.
      final reclosed = reparsed(unclosed, full1.blocks, plain);
      expect(reclosed.changedFrom, isNull);
      expect(reclosed.blocks.map((b) => b.type), [MdBlockType.paragraph, MdBlockType.math, MdBlockType.paragraph]);

      // Turning an opening fence line into non-fence text triggers a full reparse.
      final broken = plain.replaceFirst('\$\$', '\$\$x');
      final full2 = reparsed(plain, blocks, broken);
      expect(full2.changedFrom, isNull);
      expect(full2.blocks.map((b) => b.type), parseMarkdown(broken).map((b) => b.type));
    });

    test('multi-line display math exports cleanly to Markdown, plain text, HTML, DOCX and LaTeX', () {
      const src = '\$\$\na + b\n= c\n\$\$';
      expect(documentMarkdown(src), src);
      expect(documentPlainText(src), 'a + b\n= c');
      expect(documentHtml(src, const []), contains('<p class="math">\\[a + b\n= c\\]</p>'));
      final latex = documentLatex(src, const []).tex;
      expect(latex, contains('\\[\na + b\n= c\n\\]'));
      expect(documentLatex('\$\$\n\$\$', const []).tex, contains('\\[\\]'));

      final docx = documentDocx(src, const [], DocumentPages(date: DateTime(2026, 1, 1)));
      final xml = utf8.decode(ZipDecoder().decodeBytes(docx).findFile('word/document.xml')!.content as List<int>);
      expect(xml, contains('a + b</w:t></w:r><w:r><w:br/></w:r><w:r><w:rPr><w:i/></w:rPr><w:t xml:space="preserve">= c'));
    });

    testWidgets('live_markdown hides multi-line math fences outside caret and dims them inside', (tester) async {
      const src = 'before\n\$\$\na + b\n= c\n\$\$\nafter';
      final c = LiveMarkdownController()..value = const TextEditingValue(text: src);
      const base = TextStyle(fontSize: 16, color: Colors.black);

      Future<InlineSpan> pumpSpan(LiveMarkdownController controller, {TextSelection? reveal}) async {
        late InlineSpan built;
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Builder(builder: (ctx) {
              built = liveMarkdownSpan(ctx, controller, base, width: 400, reveal: reveal);
              return RichText(text: built);
            }),
          ),
        ));
        return built;
      }

      // Caret outside: block is folded into a TexFormula widget.
      final outside = await pumpSpan(c, reveal: const TextSelection.collapsed(offset: 0));
      final widgetSpans = <WidgetSpan>[];
      void collectWidgets(InlineSpan s) {
        if (s is WidgetSpan) {
          widgetSpans.add(s);
        } else if (s is TextSpan) {
          for (final ch in s.children ?? const <InlineSpan>[]) {
            collectWidgets(ch);
          }
        }
      }
      collectWidgets(outside);
      expect(widgetSpans, isNotEmpty);
      final formula = tester.widget<TexFormula>(find.byType(TexFormula));
      expect(formula.tex, 'a + b\n= c');
      expect(formula.display, isTrue);

      // Caret inside: raw source is shown with dimmed fences and normal inner LaTeX.
      final innerAt = src.indexOf('a + b') + 1;
      final inside = await pumpSpan(c, reveal: TextSelection.collapsed(offset: innerAt));
      final insideSpans = <TextSpan>[];
      void collectSpans(InlineSpan s) {
        if (s is TextSpan) {
          if (s.text != null) insideSpans.add(s);
          for (final ch in s.children ?? const <InlineSpan>[]) {
            collectSpans(ch);
          }
        }
      }
      collectSpans(inside);
      expect(insideSpans.map((s) => s.text).join(), contains('\$\$\na + b\n= c\n\$\$'));
      expect(insideSpans.firstWhere((s) => s.text!.contains('\$\$\n')).style?.color?.a, closeTo(0.4, 0.01));
      expect(insideSpans.firstWhere((s) => s.text!.contains('a + b')).style?.color, isNull);
      expect(insideSpans.firstWhere((s) => s.text!.contains('\n\$\$')).style?.color?.a, closeTo(0.4, 0.01));
      expect(find.byType(TexFormula), findsNothing);

      // Empty multi-line math renders without throwing.
      final emptyC = LiveMarkdownController()..value = const TextEditingValue(text: '\$\$\n\$\$');
      await pumpSpan(emptyC);
      expect(find.byType(TexFormula), findsOneWidget);
    });
  });
}
