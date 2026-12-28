import 'dart:math' as math;

import '../ai/ai_prompt.dart';
import '../ai/ai_service.dart';
import '../ai/ai_texts.dart';
import '../ai/document_index.dart';
import '../ai/note_knowledge.dart';
import '../ai/text_provider.dart';
import '../automations/note_sorter.dart';
import '../data/concept_repository.dart';
import '../data/note_repository.dart';
import '../l10n/language.dart';
import '../llm/embedding_service.dart';
import 'concept_model.dart';

typedef ParsedConcept = ({String name, ConceptKind kind, String definition, String quote});
typedef ParsedRelation = ({String from, ConceptRelation relation, String to, String quote});
typedef ParsedConcepts = ({List<ParsedConcept> concepts, List<ParsedRelation> relations});

/// A piece of the text given to the model, with the page it is on (null: none).
typedef ConceptPiece = ({String text, int? page});

/// The words a model writes for the relations, without spaces, hyphens and underscores. `isPrerequisiteFor` is said from the other
/// end and turned round by the parser.
const _relationWords = {
  'isa': ConceptRelation.isA,
  'isan': ConceptRelation.isA,
  'isakindof': ConceptRelation.isA,
  'isatypeof': ConceptRelation.isA,
  'kindof': ConceptRelation.isA,
  'typeof': ConceptRelation.isA,
  'subtypeof': ConceptRelation.isA,
  'partof': ConceptRelation.partOf,
  'ispartof': ConceptRelation.partOf,
  'componentof': ConceptRelation.partOf,
  'requires': ConceptRelation.requires,
  'require': ConceptRelation.requires,
  'prerequisite': ConceptRelation.requires,
  'hasprerequisite': ConceptRelation.requires,
  'dependson': ConceptRelation.requires,
  'needs': ConceptRelation.requires,
  'causes': ConceptRelation.causes,
  'cause': ConceptRelation.causes,
  'leadsto': ConceptRelation.causes,
  'resultsin': ConceptRelation.causes,
  'usedfor': ConceptRelation.usedFor,
  'isusedfor': ConceptRelation.usedFor,
  'contrastswith': ConceptRelation.contrastsWith,
  'contrasts': ConceptRelation.contrastsWith,
  'contrast': ConceptRelation.contrastsWith,
  'oppositeof': ConceptRelation.contrastsWith,
  'differsfrom': ConceptRelation.contrastsWith,
  'exampleof': ConceptRelation.exampleOf,
  'isanexampleof': ConceptRelation.exampleOf,
  'isexampleof': ConceptRelation.exampleOf,
  'instanceof': ConceptRelation.exampleOf,
  'relatedto': ConceptRelation.relatedTo,
};
const _backwards = {'prerequisiteof', 'isprerequisiteof', 'prerequisitefor', 'isprerequisitefor', 'requiredby', 'isrequiredby', 'requiredfor', 'isrequiredfor'};

/// The most words of a name: longer is a sentence or a heading, not something of an index.
const _maxNameWords = 8;

bool _isName(String s) {
  final words = conceptWords(s);
  return words.isNotEmpty && words.length <= _maxNameWords && s.length <= 80;
}

String _unquoted(String s) {
  var t = s.trim();
  while (t.length > 1 && '"\'“”„«»`'.contains(t[0])) {
    t = t.substring(1).trim();
  }
  while (t.isNotEmpty && '"\'“”„«»`'.contains(t[t.length - 1])) {
    t = t.substring(0, t.length - 1).trim();
  }
  return t;
}

/// The concepts and relations the model wrote, in `C | name | kind | definition | quote` and `R | from | relation | to | quote` lines.
/// Every other line is left out.
ParsedConcepts parseConcepts(String text) {
  final concepts = <ParsedConcept>[];
  final relations = <ParsedRelation>[];
  for (final raw in text.split('\n')) {
    final line = raw
        .trim()
        .replaceAll('**', '')
        .replaceAll('__', '')
        .replaceFirst(RegExp(r'^([-*•]\s+|\d+[.)]\s*)'), '')
        .replaceFirst(RegExp(r'^\|'), '')
        .replaceFirst(RegExp(r'\|$'), '');
    final parts = line.split('|').map((p) => p.trim()).toList();
    if (parts.length < 5) continue;
    final type = parts[0].toLowerCase();
    // (a quote may itself hold a bar, as a formula does)
    final quote = _unquoted(parts.sublist(4).join(' | '));
    if (type == 'c' || type == 'concept') {
      final name = _unquoted(parts[1]);
      if (!_isName(name) || name.toLowerCase() == 'name') continue;
      concepts.add((name: name, kind: ConceptKind.of(parts[2]), definition: parts[3], quote: quote));
    } else if (type == 'r' || type == 'relation') {
      var from = _unquoted(parts[1]), to = _unquoted(parts[3]);
      if (!_isName(from) || !_isName(to) || from.toLowerCase() == 'from') continue;
      final word = parts[2].toLowerCase().replaceAll(RegExp(r'[\s_\-]'), '');
      var relation = _relationWords[word] ?? ConceptRelation.relatedTo;
      if (_backwards.contains(word)) {
        relation = ConceptRelation.requires;
        (from, to) = (to, from);
      }
      relations.add((from: from, relation: relation, to: to, quote: quote));
    }
  }
  return (concepts: concepts, relations: relations);
}

/// How many letters of a word may be wrong (misread handwriting) for it to count as the same. Not measured.
int _allowedErrors(int length) => length <= 3
    ? 0
    : length <= 6
        ? 1
        : 2;

bool _sameWord(String a, String b) {
  if (a == b) return true;
  final allowed = _allowedErrors(math.min(a.length, b.length));
  if (allowed == 0 || (a.length - b.length).abs() > allowed) return false;
  var row = List<int>.generate(b.length + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final next = List<int>.filled(b.length + 1, i);
    var best = i;
    for (var j = 1; j <= b.length; j++) {
      next[j] = math.min(math.min(row[j] + 1, next[j - 1] + 1), row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
      best = math.min(best, next[j]);
    }
    if (best > allowed) return false;
    row = next;
  }
  return row[b.length] <= allowed;
}

/// Finds whether words the model says it copied are really in a window, and on which page.
class QuoteFinder {
  final List<String> _words = [];
  final List<int?> _pages = [];

  QuoteFinder(List<ConceptPiece> pieces) {
    for (final p in pieces) {
      for (final w in conceptWords(p.text)) {
        _words.add(w);
        _pages.add(p.page);
      }
    }
  }

  /// The share of the words of a quote that must be found, in order and close together. A quote of three words or less must be there
  /// whole. Not measured.
  static const share = 0.75;

  /// The most words of a quote that are looked at.
  static const maxWords = 40;

  /// Null when [quote] is not in the window; otherwise the page of the place that matches it best (the first of equals).
  ({int? page})? find(String quote) {
    var q = conceptWords(quote);
    if (q.length > maxWords) q = q.sublist(0, maxWords);
    // (one short word is in any text: it shows nothing)
    if (q.isEmpty || (q.length == 1 && q.single.length < 4)) return null;
    final needed = q.length <= 3 ? q.length : (q.length * share).ceil();
    final hits = [for (final w in q) [for (final t in _words) _sameWord(w, t)]];
    final int reach = q.length + math.max<int>(2, q.length ~/ 3);

    // how many words of the quote stand, in order, between [start] and [end]
    int run(int start, int end) {
      final row = List<int>.filled(q.length + 1, 0);
      for (var t = start; t < end; t++) {
        var diagonal = 0;
        for (var i = 1; i <= q.length; i++) {
          final above = row[i];
          row[i] = hits[i - 1][t] ? diagonal + 1 : math.max(above, row[i - 1]);
          diagonal = above;
        }
      }
      return row[q.length];
    }

    var best = 0, at = -1;
    for (var start = 0; start < _words.length && best < q.length; start++) {
      if (!hits.any((h) => h[start])) continue;
      final found = run(start, math.min(_words.length, start + reach));
      if (found > best) {
        best = found;
        at = start;
      }
    }
    if (best < needed) return null;
    // (a stray "a" or "the" before the place, perhaps on the page before, must not give the page)
    final end = math.min(_words.length, at + reach);
    while (at + 1 < end && run(at + 1, end) == best) {
      at++;
    }
    return (page: _pages[at]);
  }
}

bool _sameForm(String a, String b) => a == b || singularCandidates(a).contains(b) || singularCandidates(b).contains(a);

/// Whether the words of [name] stand together in [quote], singular or plural.
bool _namedIn(String name, String quote) {
  final n = conceptWords(name), q = conceptWords(quote);
  if (n.isEmpty) return false;
  for (var start = 0; start + n.length <= q.length; start++) {
    var all = true;
    for (var k = 0; all && k < n.length; k++) {
      all = _sameForm(n[k], q[start + k]);
    }
    if (all) return true;
  }
  return false;
}

/// What of the answers of a note's windows is kept: a line counts only when its quote is in its window (whose place gives the page), and
/// a relation only between two concepts of this note - one that is missing is made (without a definition) when the quote names it.
({List<ConceptMention> mentions, List<ConceptRelationRow> relations}) gateConcepts(String noteId, List<({List<ConceptPiece> pieces, ParsedConcepts answer})> windows) {
  final finders = [for (final w in windows) QuoteFinder(w.pieces)];
  final mentions = <ConceptMention>[];
  final at = <String, int>{}; // norm and page -> the mention of it
  void keep(ConceptMention m) {
    final k = '${m.norm}\u0000${m.page}';
    final i = at[k];
    if (i == null) {
      at[k] = mentions.length;
      mentions.add(m);
    } else if (mentions[i].definition.isEmpty && m.definition.isNotEmpty) {
      mentions[i] = m;
    }
  }

  for (var w = 0; w < windows.length; w++) {
    for (final c in windows[w].answer.concepts) {
      final found = finders[w].find(c.quote);
      if (found != null) keep(ConceptMention(noteId: noteId, page: found.page, name: c.name, kind: c.kind, definition: c.definition, quote: c.quote));
    }
  }

  // every name the concepts of this note go by -> how it is written
  final names = <String, String>{};
  void know(ConceptMention m) {
    names.putIfAbsent(m.norm, () => m.name);
    final short = m.acronym;
    if (short != null) names.putIfAbsent(conceptNorm(short), () => m.name);
  }

  mentions.forEach(know);

  String? resolve(String end) {
    final norm = conceptNorm(splitAcronym(end).base);
    final direct = names[norm];
    if (direct != null) return direct;
    for (final e in names.entries) {
      if (_sameForm(norm, e.key)) return e.value;
    }
    return null;
  }

  final relations = <ConceptRelationRow>[];
  final seen = <String>{};
  for (var w = 0; w < windows.length; w++) {
    for (final r in windows[w].answer.relations) {
      final found = finders[w].find(r.quote);
      if (found == null) continue;
      var from = resolve(r.from), to = resolve(r.to);
      bool named(String end) => _namedIn(end, r.quote) && (finders[w].find(end) != null || conceptNorm(end).length < 4);
      if ((from == null && !named(r.from)) || (to == null && !named(r.to))) continue;
      final a = from ?? r.from, b = to ?? r.to;
      if (_sameForm(conceptNorm(splitAcronym(a).base), conceptNorm(splitAcronym(b).base))) continue;
      for (final missing in [if (from == null) r.from, if (to == null) r.to]) {
        final m = ConceptMention(noteId: noteId, page: found.page, name: missing, quote: r.quote);
        keep(m);
        know(m);
      }
      if (!seen.add('${conceptNorm(a)}\u0000${r.relation.name}\u0000${conceptNorm(b)}')) continue;
      relations.add(ConceptRelationRow(noteId: noteId, page: found.page, from: a, kind: r.relation, to: b, quote: r.quote));
    }
  }
  return (mentions: mentions, relations: relations);
}

/// What the person is told when there is no model to find the concepts.
String get noConceptWriterMessage => tr('Finding the concepts needs an AI model: set one up in the Settings (on this device, or a service).');

/// Takes the concepts and their relations out of the notes and keeps them, a note at a time and only when its text changed, as
/// `FactExtractor` does with facts.
class ConceptExtractor {
  final NoteRepository _notes;
  final ConceptRepository concepts;
  final AiService? ai;
  final TextEmbedder embedder;

  /// Who is asked instead of the provider of [ai] (the background reading counts its requests, see `GraphReading`).
  final TextModelProvider? asked;

  ConceptExtractor(this._notes, this.embedder, {this.ai, this.asked}) : concepts = ConceptRepository(_notes.database);

  TextModelProvider? get _provider => asked ?? ai?.provider;

  /// The notes this extractor found read as they are, or read: note -> the hash of the text.
  final readHashes = <String, int>{};

  /// How many requests reading note [id] would take (0: something to write down without asking); null: it is read as it is.
  Future<int?> pendingRequests(String id) async {
    final chunks = await chunksOfNote(_notes, id);
    final text = chunks.map((c) => c.text).join('\n');
    final state = await concepts.state(id);
    if (state != null && state.textHash == NoteSorter.hashOf(text) && state.extractor == version) return null;
    if (text.trim().length < NoteSorter.minText) return 0;
    return _windows(chunks).where(_worth).length;
  }

  static bool _worth(List<ConceptPiece> window) => window.fold<int>(0, (n, p) => n + p.text.length) >= 40;

  /// What `concept_state.extractor` says of what was read with this prompt and this gate.
  static const version = 'c1';

  /// How many times a window the model gave nothing usable for is asked again.
  static const retries = 2;

  /// The most windows of one note that are read.
  static const maxWindows = 40;

  static AiPrompt promptFor(String text) => AiTask.conceptExtraction.template.fill({'text': text}, format: AiTexts.conceptsFormat.fill(), exact: true);

  /// The length of a window of a note given to the model at once (characters), after what the provider can read.
  int get windowLength {
    final p = _provider;
    final context = p is ContextSized ? (p as ContextSized).contextChars : 3500;
    return (context ~/ 2).clamp(1600, 4800);
  }

  bool get canWrite => ai?.provider?.state == ProviderState.ready;

  /// How many windows the model gave nothing usable for in the runs of this extractor (after the retries).
  int unreadWindows = 0;

  /// Reads note [id] unless that is up to date. Returns how many mentions are kept of it. Throws when there is no model or the model
  /// fails; what was kept stays then, as it does when the run is cancelled.
  Future<int> extract(String id, {AiCancel? cancel, AiPool? pool}) async {
    final chunks = await chunksOfNote(_notes, id);
    final text = chunks.map((c) => c.text).join('\n');
    final hash = NoteSorter.hashOf(text);
    final state = await concepts.state(id);
    if (state != null && state.textHash == hash && state.extractor == version) {
      if (state.model == embedder.modelId) {
        readHashes[id] = hash;
        return concepts.mentionCount(id);
      }
      // (another sentence model: the vectors are made again from what is kept, without asking the AI model)
      return _keep(id, hash, await concepts.mentionsOf(id), await concepts.relationsOf(id), cancel);
    }
    var found = (mentions: <ConceptMention>[], relations: <ConceptRelationRow>[]);
    if (text.trim().length >= NoteSorter.minText) {
      final provider = _provider;
      if (provider == null || provider.state != ProviderState.ready) throw StateError(noConceptWriterMessage);
      final big = provider is ContextSized && (provider as ContextSized).contextChars > 20000;

      /// Null: nothing usable came.
      Future<ParsedConcepts?> read(List<ConceptPiece> window) async {
        for (var attempt = 0; attempt <= retries; attempt++) {
          if (cancel?.cancelled ?? false) return null;
          try {
            Future<String> ask() => AiService.completeWhole(provider, promptFor(window.map((p) => p.text).join('\n')), maxTokens: big ? 2400 : 1200, cancel: cancel);
            final answer = await (pool == null ? ask() : pool.run(ask));
            final parsed = parseConcepts(answer);
            // (an empty answer: the window has nothing to take out, which is not an error)
            if (answer.trim().isEmpty || parsed.concepts.isNotEmpty || parsed.relations.isNotEmpty) return parsed;
          } catch (_) {
            if (cancel?.cancelled ?? false) return null;
            if (attempt == retries) rethrow;
          }
        }
        unreadWindows++;
        return null;
      }

      final windows = _windows(chunks).where(_worth).toList();
      final width = pool?.width ?? (provider is ParallelRequests ? parallelOf(provider) : (big ? 3 : 1));
      final answers = await runParallel(windows, width, (w, _) => read(w), cancel: cancel);
      if (cancel?.cancelled ?? false) return 0;
      // (a model that could make nothing of any window has not read the note)
      if (windows.isNotEmpty && answers.every((a) => a == null)) return 0;
      found = gateConcepts(id, [
        for (var k = 0; k < windows.length; k++)
          if (answers[k] != null) (pieces: windows[k], answer: answers[k]!),
      ]);
    }
    return _keep(id, hash, found.mentions, found.relations, cancel);
  }

  Future<int> _keep(String id, int hash, List<ConceptMention> found, List<ConceptRelationRow> relations, AiCancel? cancel) async {
    final mentions = [
      for (final m in found) m.withVector(await embedder.embed(m.definition.isNotEmpty ? m.definition : '${m.name}. ${m.quote}')),
    ];
    if (cancel?.cancelled ?? false) return 0;
    await concepts.replaceNote(id, hash, embedder.modelId, version, mentions, relations);
    readHashes[id] = hash;
    return mentions.length;
  }

  /// The note in windows of about [windowLength] characters, each the pieces it is made of with their pages; a long passage is cut at
  /// its sentences. A very long note is read as an even spread of its windows.
  List<List<ConceptPiece>> _windows(List<DocChunk> chunks) {
    final max = windowLength;
    final windows = <List<ConceptPiece>>[];
    var window = <ConceptPiece>[];
    var length = 0;
    void add(String piece, int? page) {
      if (window.isNotEmpty && length + piece.length + 1 > max) {
        windows.add(window);
        window = [];
        length = 0;
      }
      window.add((text: piece, page: page));
      length += piece.length + 1;
    }

    for (final c in chunks) {
      if (c.text.length <= max) {
        add(c.text, c.page);
      } else {
        for (final sentence in c.text.split(RegExp(r'(?<=[.!?])\s+'))) {
          for (var i = 0; i < sentence.length; i += max) {
            add(sentence.substring(i, math.min(sentence.length, i + max)), c.page);
          }
        }
      }
    }
    if (window.isNotEmpty) windows.add(window);
    if (windows.length <= maxWindows) return windows;
    final step = windows.length / maxWindows;
    return [for (var i = 0; i < maxWindows; i++) windows[(i * step).floor()]];
  }
}
