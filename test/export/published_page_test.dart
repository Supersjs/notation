import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/export/published_page.dart';

void main() {
  test('escapes lang and alt attributes in attribute mode', () {
    final html = publishedPageHtml(
      title: 'Note',
      language: 'en" onload="alert(1)',
      pages: [Uint8List.fromList([1, 2, 3])],
    );

    expect(html, contains('lang="en&quot; onload=&quot;alert(1)"'));
    expect(html, isNot(contains('lang="en" onload="')));
    expect(html, contains('alt="Page 1"'));
  });

  test('places h1 inside main and uses accessible light-mode footer color', () {
    final html = publishedPageHtml(title: 'My Note', document: 'Hello world');

    final mainStart = html.indexOf('<main>');
    final h1Start = html.indexOf('<h1 class="note-title">My Note</h1>');
    final mainEnd = html.indexOf('</main>');
    expect(mainStart, greaterThanOrEqualTo(0));
    expect(h1Start, greaterThan(mainStart));
    expect(mainEnd, greaterThan(h1Start));

    expect(html, contains('footer { margin-top: 3rem; font-size: .8rem; color: #595959; }'));
    expect(html, isNot(contains('color: #777;')));
  });
}
