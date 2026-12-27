import 'package:flutter_test/flutter_test.dart';
import 'package:notes/web_search/web_search.dart';

WebSource _source(int n, String url, {String title = 'Title](https://evil.example)'}) =>
    WebSource(number: n, title: title, site: 'whatever was kept', url: Uri.parse(url), readAt: DateTime(2026, 12, 27));

void main() {
  final sources = [_source(1, 'https://de.wikipedia.org/wiki/Eigenwert_(Mathematik)'), _source(2, 'https://www.example.org/a b?x=1\$2')];

  test('a citation becomes a link that says the server, never the title; brackets and spaces cannot leave the address', () {
    final out = webWritten('Ranks [W1]. More [W1, W2].', sources);
    expect(out, 'Ranks ([de.wikipedia.org](https://de.wikipedia.org/wiki/Eigenwert_%28Mathematik%29)). '
        'More ([de.wikipedia.org](https://de.wikipedia.org/wiki/Eigenwert_%28Mathematik%29), [example.org](https://www.example.org/a%20b?x=1%242)).');
    expect(out, isNot(contains('evil')));
  });

  test('plain text says the server only', () {
    expect(webWritten('Ranks [W2].', sources, links: false), 'Ranks (example.org).');
  });

  test('a number of no source goes with its space, as does an address that may not be opened; code is left alone', () {
    expect(webWritten('A [W9] and `[W1]`.', sources), 'A and `[W1]`.');
    expect(webWritten('B [W1].', [_source(1, 'file:///etc/passwd')]), 'B.');
  });

  test('a text without web sources is as it was', () {
    expect(webWritten('The note says [W1].', const []), 'The note says [W1].');
  });

  test('words selected in a shown answer say the server for the small number', () {
    expect(webSelected('Ranks ᵂ¹ and ᵂ²', sources), 'Ranks  (de.wikipedia.org) and  (example.org)');
  });

}
