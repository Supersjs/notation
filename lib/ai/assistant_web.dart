part of 'assistant_chat.dart';

/// The web for one question: the two tools, the card they wait for and the mark they leave on the conversation.
///
/// What keeps web text (written by strangers) from doing anything: the app alone opens pages, and only results of a search the person
/// approved, by their number; every search waits for a tap on the exact words sent; what a page says reaches the model marked as data
/// with the app's own marks taken out; and once any of it was in a conversation, every change is asked about ([AssistantChat.webRead]).

const _webSearchName = 'web.search', _webReadName = 'web.read';

/// How long one search or one page is waited for.
const _webWait = Duration(seconds: 60);

/// A result the model was told of, by its number.
class _WebFound {
  final int number;
  final WebHit hit;
  final WebSearch by;
  DateTime? readAt;
  bool excerpt = false;
  _WebFound(this.number, this.hit, this.by);
}

/// What a question with Web on has searched and read.
class _WebTurn {
  WebSearch search;
  final ChatMessage answer;

  /// [AssistantChat._lockEvents] as the question was sent.
  final int locks;

  /// Every result told of, by number.
  final found = <int, _WebFound>{};

  /// The numbers of the last approved search, and how many of them may still be read.
  var last = <int>{};
  int readsLeft = 0;

  /// The person said no: no further card in this question.
  bool refused = false;

  _WebTurn(this.search, this.answer, this.locks);
}

/// Text written by strangers as it may be given to the model: nothing in it can pass for a mark of the app (a citation, a page, a
/// call of a tool, the end of the material).
String _webText(String s) => s
    .replaceAll(RegExp('[\u0000-\u0008\u000b-\u001f\u007f-\u009f\u200b-\u200f\u2028\u2029\u202a-\u202e\u2066-\u2069]'), '')
    .replaceAll('[', '(')
    .replaceAll(']', ')')
    .replaceAll(RegExp(r'<(?=\s*/?\s*tool)', caseSensitive: false), '‹')
    .replaceAll(RegExp(r'<{3,}'), '<')
    .replaceAll(RegExp(r'>{3,}'), '>')
    .replaceAll(handwritingMark.trim(), '');

String _webLine(String s, [int most = 300]) {
  final line = _webText(s).replaceAll(RegExp(r'\s+'), ' ').trim();
  return line.length > most ? '${line.substring(0, most)}...' : line;
}

String _webData(String material) => '${AiTexts.webData.fill()}\n<<<web\n$material\nweb>>>';

extension _Web on AssistantChat {
  List<AgentTool> _webTools(_WebTurn turn) => [
        AgentTool(
          name: _webSearchName,
          usage: 'web.search {"words"} : ${AiTexts.webSearchDoes.fill()}',
          parameters: const {
            'type': 'object',
            'properties': {'words': {'type': 'string'}},
            'required': ['words'],
          },
          describe: (args) => AgentAction(tr('Search the web')),
          run: (api, args) => _searchTool(turn, '${args['words'] ?? args.values.firstOrNull ?? ''}'.trim()),
        ),
        AgentTool(
          name: _webReadName,
          usage: 'web.read {"number"} : ${AiTexts.webReadDoes.fill()}',
          parameters: const {
            'type': 'object',
            'properties': {'number': {'type': 'array', 'items': {'type': 'integer'}}},
            'required': ['number'],
          },
          describe: (args) => AgentAction(tr('Read web pages')),
          run: (api, args) => _readTool(turn, args['number'] ?? args['numbers'] ?? args.values.firstOrNull),
        ),
      ];

  /// The card: the words to send (null: no search). Stop and a lock take it away.
  Future<String?> _askWords(_WebTurn turn, String words, {bool nothingFound = false, String? problem, bool fallback = false}) async {
    final cancel = _cancel;
    // (words proposed from a note that was locked since are not put before the person)
    if (_lockEvents != turn.locks) stop();
    if (cancel?.cancelled ?? true) return null;
    final done = Completer<String?>();
    _webAsk = WebAsk(
      words: words,
      goesTo: turn.search.name,
      costs: turn.search.costs,
      nothingFound: nothingFound,
      problem: problem,
      fallback: fallback,
      searchWeb: (sent) {
        // (what is sent is what is in the field at this tap, as it is)
        if (sent.trim().isNotEmpty && !done.isCompleted) done.complete(sent);
      },
      skipWeb: () {
        if (!done.isCompleted) done.complete(null);
      },
    );
    status = tr('Waiting for your answer...');
    _notify();
    try {
      return await done.future;
    } finally {
      _webAsk = null;
      _notify();
    }
  }

  Future<String> _searchTool(_WebTurn turn, String proposed) async {
    if (proposed.isEmpty) throw ExtensionError('"words" has to be the words to search for.');
    if (turn.refused) return AiTexts.webSaidNo.fill();
    final cancel = _cancel;
    var words = proposed;
    var nothing = false, fallback = false;
    String? problem;
    while (true) {
      final sent = await _askWords(turn, words, nothingFound: nothing, problem: problem, fallback: fallback);
      if (cancel?.cancelled ?? true) return AiTexts.webSaidNo.fill();
      if (sent == null) {
        turn.refused = true;
        return AiTexts.webSaidNo.fill();
      }
      words = sent;
      nothing = false;
      problem = null;
      fallback = false;
      final search = turn.search;
      _webProgress = WebProgress(sent);
      turn.answer.webBy = search.name;
      status = tr('Searching {name}...', {'name': search.name});
      _notify();
      final List<WebHit> hits;
      try {
        hits = await untilStopped(search.search(sent, cancel: cancel), cancel, limit: _webWait, onLimit: () => StateError(tr('{name} took too long.', {'name': search.name})));
      } catch (e) {
        if (cancel?.cancelled ?? true) return AiTexts.webSaidNo.fill();
        problem = userMessage(e);
        _webProgress = null;
        // (another service is only offered: it takes a tap of its own)
        if (search is WebSearchWithFallback) {
          turn.search = search.fallback;
          fallback = true;
        }
        continue;
      }
      if (cancel?.cancelled ?? true) return AiTexts.webSaidNo.fill();
      final usable = [for (final h in hits) if (webAddress(h.url) != null) h].take(maxWebHits).toList();
      if (usable.isEmpty) {
        nothing = true;
        _webProgress = null;
        continue;
      }
      final first = turn.found.length + 1;
      for (final (i, h) in usable.indexed) {
        turn.found[first + i] = _WebFound(first + i, h, search);
      }
      turn.last = {for (var i = 0; i < usable.length; i++) first + i};
      turn.readsLeft = maxWebPages;
      _webRead = true;
      return _webData([
        for (final (i, h) in usable.indexed)
          '(W${first + i}) ${_webLine(h.title, 200)} - ${_webLine(h.site, 100)}${h.snippet.trim().isEmpty ? '' : '\n${_webLine(h.snippet)}'}',
      ].join('\n\n'));
    }
  }

  Future<String> _readTool(_WebTurn turn, Object? asked) async {
    // (numbers only: an address is never taken, from whoever it comes)
    final numbers = <int>{};
    for (final n in asked is List ? asked : [asked]) {
      final number = n is int ? n : int.tryParse(RegExp(r'^\s*\[?\s*W?\s*(\d{1,3})\s*\]?\s*$', caseSensitive: false).firstMatch('${n ?? ''}')?[1] ?? '');
      if (number == null || !turn.last.contains(number)) {
        throw ExtensionError('Only the numbers of the results of the last search can be read. There is no result "${_webLine('$n', 40)}".');
      }
      numbers.add(number);
    }
    if (numbers.isEmpty) throw ExtensionError('"number" has to be the number of a result of the last search.');
    if (turn.readsLeft <= 0) throw ExtensionError('No more pages can be read for this search: $maxWebPages are the most.');
    final taken = numbers.take(turn.readsLeft).toList();
    turn.readsLeft -= taken.length;
    final cancel = _cancel;
    final items = [for (final n in taken) turn.found[n]!];
    void show(int number, WebReadState state) {
      final progress = _webProgress;
      if (progress == null) return;
      final hit = turn.found[number]!.hit;
      final pages = [...progress.pages];
      final at = pages.indexWhere((p) => identical(p.hit, hit));
      at < 0 ? pages.add((hit: hit, state: state)) : pages[at] = (hit: hit, state: state);
      _webProgress = WebProgress(progress.words, pages);
      _notify();
    }

    for (final item in items) {
      show(item.number, WebReadState.waiting);
    }
    // (one page may take what one result may, shared by those asked for together)
    final room = math.min(maxPageText, math.max(1500, ai.contextChars ~/ 4) ~/ items.length - 300);
    final out = <String>[];
    for (final item in items) {
      if (cancel?.cancelled ?? true) break;
      show(item.number, WebReadState.reading);
      status = tr('Reading {site}...', {'site': item.hit.site});
      _notify();
      try {
        final page = await untilStopped(item.by.read(item.hit, cancel: cancel), cancel, limit: _webWait, onLimit: () => StateError(tr('The page took too long.')));
        if (cancel?.cancelled ?? true) break;
        item
          ..readAt = page.readAt
          ..excerpt = page.excerptOnly;
        _webRead = true;
        final text = _webText(page.text);
        out.add('(W${item.number}) ${_webLine(item.hit.title, 200)}\n${page.excerptOnly ? '${AiTexts.webExcerpt.fill()}\n' : ''}'
            '${text.length > room ? '${text.substring(0, room)}...' : text}');
        show(item.number, WebReadState.read);
      } catch (e) {
        if (cancel?.cancelled ?? true) break;
        out.add('(W${item.number}) could not be read.');
        show(item.number, WebReadState.failed);
      }
    }
    final left = numbers.length - taken.length;
    return '${_webData(out.join('\n\n'))}${left > 0 ? '\nNot read, $maxWebPages pages are the most for one search: $left.' : ''}';
  }

  /// Makes of the citations of the web in [answer] the sources it shows: those it cites, numbered in the order it names them, then
  /// those it read. A number the app did not give is taken out.
  void _webSources(ChatMessage answer, _WebTurn? turn) {
    final found = turn?.found ?? const <int, _WebFound>{};
    final cited = <int>[];
    replaceWebMarks(answer.text, (numbers) {
      for (final n in numbers) {
        if (found.containsKey(n) && !cited.contains(n)) cited.add(n);
      }
      return '';
    });
    final kept = [...cited, for (final f in found.values) if (f.readAt != null && !cited.contains(f.number)) f.number];
    final renumbered = {for (final (i, n) in kept.indexed) n: i + 1};
    answer
      ..webNumbers = renumbered
      ..text = _webRenumbered(answer.text, renumbered)
      ..web = [
        for (final n in kept)
          WebSource(
              number: renumbered[n]!,
              title: _webLine(found[n]!.hit.title, 200),
              site: found[n]!.hit.site,
              url: found[n]!.hit.url,
              readAt: found[n]!.readAt ?? DateTime.now(),
              used: cited.contains(n),
              excerpt: found[n]!.excerpt || found[n]!.readAt == null),
      ];
  }

  String _webRenumbered(String text, Map<int, int> numbers) {
    const gone = '\u0002';
    final out = replaceWebMarks(text, (cited) {
      final known = [for (final n in cited) if (numbers[n] case final m?) 'W$m'];
      return known.isEmpty ? gone : '[${known.join(', ')}]';
    });
    // (a mark that was taken out takes the space before it along)
    return out.replaceAll(RegExp('[ \t]*$gone'), '');
  }
}
