/// The web, for one question: what a search is, what it finds, and what the screens show of it. Web text is written by strangers, so
/// nothing here does anything by itself: a search is only made with the words the person approved, and only its results can be read,
/// by their number.
library;

import 'dart:async';

import '../ai/citations.dart' show replaceInProse;
import '../ai/text_provider.dart' show AiCancel;

/// Where the person wants questions looked up (a setting): the AI service in use when it can search, else Wikipedia; or Wikipedia only.
enum WebChoice { automatic, wikipedia }

/// One result of a search.
class WebHit {
  final String title, snippet;

  /// Always `http` or `https` (see [webAddress]).
  final Uri url;

  /// What the search service gave of the page itself; may be empty.
  final String excerpt;

  const WebHit({required this.title, required this.url, this.snippet = '', this.excerpt = ''});

  /// The server the page is on, as the person is shown it.
  String get site => url.host.startsWith('www.') ? url.host.substring(4) : url.host;
}

/// A page that was read.
class WebPage {
  final WebHit hit;
  final String text;
  final DateTime readAt;

  /// The page could not be opened: [text] is what the search service gave of it.
  final bool excerptOnly;

  const WebPage(this.hit, this.text, this.readAt, {this.excerptOnly = false});
}

/// A way to search the web. What fails throws a [StateError] with a text for the person.
abstract class WebSearch {
  /// Where the words go, as the person is told.
  String get name;

  /// Whether the service charges for a search.
  bool get costs;

  /// At most [maxWebHits] results for [words], which are sent as they are.
  Future<List<WebHit>> search(String words, {AiCancel? cancel});

  Future<WebPage> read(WebHit hit, {AiCancel? cancel});
}

const maxWebHits = 8;

/// How many pages are read for one search.
const maxWebPages = 3;

/// "Search freely for this question": how many searches it covers, the approved one included, and how many pages in all.
const maxFreeSearches = 5, maxFreePages = 8;

/// [text] as an address that may be shown and opened: `http` or `https` with a server, without a name and password in it; else null.
Uri? webAddress(Object? text) {
  final url = Uri.tryParse('${text ?? ''}'.trim());
  if (url == null || (url.scheme != 'http' && url.scheme != 'https') || url.host.isEmpty || url.userInfo.isNotEmpty) return null;
  return url;
}

/// Where an answer's words from the web come from: kept with the message.
class WebSource {
  /// What the answer cites it by: `[W1]`.
  final int number;
  final String title, site;
  final Uri url;
  final DateTime readAt;

  /// Whether the answer cites it.
  final bool used;

  /// Only what the search service gave of the page was read.
  final bool excerpt;

  const WebSource({required this.number, required this.title, required this.site, required this.url, required this.readAt, this.used = false, this.excerpt = false});

  Map<String, Object?> toJson() => {
        'n': number,
        't': title,
        's': site,
        'u': '$url',
        'r': readAt.millisecondsSinceEpoch,
        if (used) 'used': true,
        if (excerpt) 'x': true,
      };

  /// Null for what is no source, or one whose address may not be opened (a kept conversation is not trusted with that).
  static WebSource? fromJson(Object? j) {
    if (j is! Map) return null;
    final url = webAddress(j['u']);
    final number = j['n'], read = j['r'];
    if (url == null || number is! num || read is! num || read.abs() > 8640000000000000) return null;
    return WebSource(
      number: number.toInt(),
      title: '${j['t'] ?? ''}',
      // (the site is what the person is shown before it is opened: taken from the address, not from what was kept)
      site: WebHit(title: '', url: url).site,
      url: url,
      readAt: DateTime.fromMillisecondsSinceEpoch(read.toInt()),
      used: j['used'] == true,
      excerpt: j['x'] == true,
    );
  }
}

/// The card that is open: the words that would be sent, to look at, change and approve.
class WebAsk {
  /// What the model proposed (or what was sent before, on a card that comes back).
  final String words;

  /// Where they would go.
  final String goesTo;
  final bool costs;

  /// The search before this card found nothing.
  final bool nothingFound;

  /// The search before this card failed, in words for the person.
  final String? problem;

  /// The AI service could not search: this card offers Wikipedia instead.
  final bool fallback;

  /// Whether "Search freely for this question" is offered: once for a question.
  final bool canSearchFreely;

  /// Sends [words], as they are (an empty field sends nothing). [freely]: further searches for this answer need no card, within the
  /// limits of the app ([maxFreeSearches]).
  final void Function(String words, {bool freely}) searchWeb;

  /// No search.
  final void Function() skipWeb;

  const WebAsk({required this.words, required this.goesTo, required this.searchWeb, required this.skipWeb, this.costs = false, this.nothingFound = false, this.problem, this.fallback = false, this.canSearchFreely = false});
}

enum WebReadState { waiting, reading, read, failed }

/// What an approved search is doing: the pages it reads.
class WebProgress {
  final String words;
  final List<({WebHit hit, WebReadState state})> pages;

  /// The searches made before it for the same answer, oldest first.
  final List<WebProgress> earlier;
  const WebProgress(this.words, [this.pages = const [], this.earlier = const []]);
}

final _webMarks = RegExp(r'\[\s*W\s*\d+(?:\s*[,;]\s*W?\s*\d+)*\s*\]', caseSensitive: false);

/// The numbers in the citations of web sources in [text] (`[W1]`, `[W1, W2]`), in the order they are first named; [change] gives what
/// each citation becomes. Code and formulas are left alone.
String replaceWebMarks(String text, String Function(List<int> numbers) change) =>
    replaceInProse(text, _webMarks, (m) => change([for (final n in RegExp(r'\d+').allMatches(m[0]!)) int.tryParse(n[0]!) ?? 0]));

/// [text] with each citation of one of [sources] as a small link (`web:1`), for the chat.
String webLinked(String text, List<WebSource> sources) {
  const sup = '⁰¹²³⁴⁵⁶⁷⁸⁹';
  final known = {for (final s in sources) s.number};
  return replaceWebMarks(text, (numbers) {
    final links = [
      for (final n in numbers)
        if (known.contains(n)) '[ᵂ${'$n'.split('').map((d) => sup[int.parse(d)]).join()}](web:$n)',
    ];
    return links.join('\u2009');
  });
}

/// [work], given up when [cancel] is stopped or after [limit]: what is under way may go on, but nothing waits for it.
Future<T> untilStopped<T>(Future<T> work, AiCancel? cancel, {Duration limit = const Duration(seconds: 60), required Object Function() onLimit}) {
  final done = Completer<T>();
  Timer? watcher;
  Timer? deadline;
  void end(void Function() complete) {
    watcher?.cancel();
    deadline?.cancel();
    if (!done.isCompleted) complete();
  }

  work.then((v) => end(() => done.complete(v)), onError: (Object e, StackTrace s) => end(() => done.completeError(e, s)));
  deadline = Timer(limit, () => end(() => done.completeError(onLimit())));
  if (cancel != null) {
    watcher = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (cancel.cancelled) end(() => done.completeError(const WebStopped()));
    });
  }
  return done.future;
}

/// The person pressed Stop.
class WebStopped implements Exception {
  const WebStopped();
}

/// A search that has another to offer when it cannot search. The other is only offered: it takes a tap of the person's own.
abstract class WebSearchWithFallback implements WebSearch {
  WebSearch get fallback;
}
