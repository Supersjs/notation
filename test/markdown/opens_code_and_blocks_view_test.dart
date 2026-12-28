import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/markdown/live_markdown.dart';
import 'package:notes/markdown/markdown_parser.dart';
import 'package:notes/markdown/markdown_view.dart';

void main() {
  test('opensCode handles closed code blocks, unclosed fences, and custom block lists', () {
    const closed = 'intro\n```dart\nfinal x = 1;\n```\nafter';
    final closedBlocks = parseMarkdown(closed);
    expect(opensCode(closed, closedBlocks, 0), isFalse);
    expect(opensCode(closed, closedBlocks, closed.indexOf('final x')), isTrue);
    expect(opensCode(closed, closedBlocks, closed.indexOf('after')), isFalse);

    const unclosed = 'intro\n```python\nprint(1)\nnext';
    final unclosedBlocks = parseMarkdown(unclosed);
    expect(opensCode(unclosed, unclosedBlocks, 0), isFalse);
    expect(opensCode(unclosed, unclosedBlocks, unclosed.indexOf('print')), isTrue);
    expect(opensCode(unclosed, unclosedBlocks, unclosed.indexOf('next')), isTrue);

    // Custom block list without precomputed Expando metadata still falls back accurately.
    final copiedBlocks = [for (final b in unclosedBlocks) b];
    expect(opensCode(unclosed, copiedBlocks, unclosed.indexOf('intro')), isFalse);
    expect(opensCode(unclosed, copiedBlocks, unclosed.indexOf('next')), isTrue);
    // Repeated lookup hits the cache for the same (text, blocks).
    expect(opensCode(unclosed, copiedBlocks, unclosed.indexOf('print')), isTrue);

    // Reparse propagates first unclosed fence cleanly across edits before and after it.
    const editedBefore = 'intro!\n```python\nprint(1)\nnext';
    final reparsedAfter = reparsed(unclosed, unclosedBlocks, editedBefore);
    expect(opensCode(editedBefore, reparsedAfter.blocks, editedBefore.indexOf('print')), isTrue);
    expect(opensCode(editedBefore, reparsedAfter.blocks, 0), isFalse);
  });

  testWidgets('MarkdownBlocksView renders from source and assigns sequential code block keys', (tester) async {
    const md = '```dart\nfinal a = 1;\n```\n\ntext\n\n```dart\nfinal b = 2;\n```';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MarkdownBlocksView(source: md, fontSize: 16),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('code-block')), findsOneWidget);
    expect(find.byKey(const ValueKey('code-block-1')), findsOneWidget);
  });
}
