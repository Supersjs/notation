// Takes the concepts and relations out of a folder of text pages with the app's own prompt, parser, quote check and merge, and writes
// sheets to be judged by hand (see README.md). BENCH_PAGES is the folder of pages, BENCH_OUT the folder to write, BENCH_LLM and
// BENCH_LLM_MODEL (and BENCH_LLM_KEY) the model. It reads the .txt files of BENCH_PAGES and nothing else: it never opens the app's
// library, so none of anyone's notes can get into it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/ai_prompt.dart';
import 'package:notes/ai/ai_service.dart';
import 'package:notes/ai/note_knowledge.dart';
import 'package:notes/ai/openai_provider.dart';
import 'package:notes/ai/text_provider.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/concept_repository.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/graph/concept_extractor.dart';
import 'package:notes/graph/concept_merge.dart';
import 'package:notes/graph/concept_model.dart';
import 'package:notes/graph/graph_service.dart';
import 'package:notes/llm/embedding_service.dart';
import 'package:notes/sync/caldav_service.dart' show SecretStore;

class _Secret implements SecretStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
  @override
  Future<void> delete() async => value = null;
}

/// The app's own client for the service, with every answer to an extraction kept, so that what the gate dropped can be counted.
class _Records extends ChangeNotifier implements TextModelProvider, ContextSized, ParallelRequests {
  _Records(this._inner);
  final OpenAiProvider _inner;
  final answers = <String>[];

  @override
  int get contextChars => _inner.contextChars;
  @override
  int get parallelRequests => _inner.parallelRequests;
  @override
  String get id => _inner.id;
  @override
  String get label => _inner.label;
  @override
  String get description => _inner.description;
  @override
  ProviderState get state => _inner.state;
  @override
  String? get reason => _inner.reason;
  @override
  Future<void> prepare() => _inner.prepare();
  @override
  Future<String> complete(AiPrompt prompt, {int maxTokens = 256, void Function(String partial)? onPartial, AiCancel? cancel}) async {
    final answer = await _inner.complete(prompt, maxTokens: maxTokens, onPartial: onPartial, cancel: cancel);
    answers.add(answer);
    return answer;
  }
}

/// The sentence model the app downloads, run by the script of the retrieval bench.
class _Embedder implements TextEmbedder {
  _Embedder(this._p) : _lines = StreamIterator(_p.stdout.transform(utf8.decoder).transform(const LineSplitter()));
  final Process _p;
  final StreamIterator<String> _lines;
  Future<void> _queue = Future.value();
  @override
  String get modelId => 'multilingual-minilm';

  Future<void> ready() async => expect(await _lines.moveNext(), isTrue);

  @override
  Future<Float32List> embed(String text) {
    final r = _queue.then((_) async {
      _p.stdin.writeln(jsonEncode({'t': text, 'q': false}));
      await _lines.moveNext();
      return Float32List.fromList([for (final x in jsonDecode(_lines.current) as List) (x as num).toDouble()]);
    });
    _queue = r.then((_) {}, onError: (_) {});
    return r;
  }
}

/// A line of a CSV file.
String _row(List<Object?> cells) => cells.map((c) => '"${'${c ?? ''}'.replaceAll('"', '""')}"').join(',');

/// A page file is a note; a line that says only `=== page ===` begins its next page.
final _pageBreak = RegExp(r'^=== page ===\s*$', multiLine: true);

/// Which merges there are in [concepts]: for each concept, what one note calls and says of it against what every other note (or other
/// name in the same note) does.
Iterable<({Concept concept, String how, ConceptMention main, ConceptMention other})> _merges(List<Concept> concepts, List<ConceptAnswer> answers) sync* {
  for (final c in concepts) {
    final groups = <(String, String), ConceptMention>{};
    for (final m in c.mentions) {
      final key = (m.noteId, m.norm);
      if (groups[key] == null || groups[key]!.definition.isEmpty) groups[key] = m;
    }
    if (groups.length < 2) continue;
    final main = groups.values.where((m) => m.norm == c.norm && m.definition == c.definition).firstOrNull ?? groups.values.first;
    for (final m in groups.values) {
      if (identical(m, main)) continue;
      final asked = answers.any((a) => a.same && (a.nameA == m.norm || a.nameB == m.norm));
      yield (concept: c, how: m.norm == main.norm ? 'same name' : asked ? 'model said yes' : 'plural or abbreviation', main: main, other: m);
    }
  }
}

void main() {
  final env = Platform.environment, pages = env['BENCH_PAGES'];
  test('the pages', () async {
    AppDatabase.initFfi();
    final out = Directory(env['BENCH_OUT']!)..createSync(recursive: true);
    final model = env['BENCH_LLM_MODEL']!;
    // (a sheet that may have been judged is never written over)
    expect(File('${out.path}/relations.csv').existsSync(), isFalse, reason: 'BENCH_OUT holds the sheets of an earlier run');

    final inner = OpenAiProvider(secret: _Secret());
    await inner.save(OpenAiConfig(baseUrl: env['BENCH_LLM']!, model: model, contextTokens: int.parse(env['BENCH_CONTEXT_TOKENS'] ?? '0')), env['BENCH_LLM_KEY'] ?? '');
    final process = await Process.start('python3', [File('tool/retrieval_bench/embed.py').absolute.path, out.absolute.path, 'minilm']);
    unawaited(process.stderr.transform(utf8.decoder).forEach(stderr.write));
    final embedder = _Embedder(process);
    await embedder.ready();

    final relations = [_row(['verdict', 'language', 'model', 'file', 'page', 'from', 'relation', 'to', 'quote'])];
    final concepts = [_row(['verdict', 'language', 'model', 'file', 'page', 'name', 'kind', 'definition', 'quote'])];
    final merges = [_row(['verdict', 'language', 'model', 'how', 'concept', 'name a', 'definition a', 'quote a', 'file a', 'name b', 'definition b', 'quote b', 'file b'])];
    final stats = <Map<String, Object?>>[];

    // (each language is a library of its own, as one person's notes of a subject would be)
    final languages = Directory(pages!).listSync().whereType<Directory>().toList()..sort((a, b) => a.path.compareTo(b.path));
    for (final folder in languages) {
      final language = folder.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      final db = File('${out.path}/concept_bench_$language.db');
      if (db.existsSync()) db.deleteSync();
      final repo = NoteRepository(await AppDatabase.open(path: db.absolute.path));
      final store = ConceptRepository(repo.database);
      final provider = _Records(inner);
      final names = <String, String>{};
      final count = <String, int>{'pages': 0, 'relationsWritten': 0, 'relationsQuoteNotFound': 0, 'relationsKept': 0, 'conceptsWritten': 0, 'conceptsQuoteNotFound': 0, 'conceptsKept': 0, 'unreadWindows': 0};
      void add(String key, int n) => count[key] = count[key]! + n;

      final files = folder.listSync().whereType<File>().where((f) => f.path.endsWith('.txt')).toList()..sort((a, b) => a.path.compareTo(b.path));
      for (final file in files) {
        final name = file.uri.pathSegments.last;
        final id = await repo.createNote(title: name.substring(0, name.length - 4));
        names[id] = name;
        final text = file.readAsStringSync().split(_pageBreak).map((p) => p.trim()).toList();
        await repo.text.savePdfText(id, text);
        add('pages', text.length);

        provider.answers.clear();
        final extractor = ConceptExtractor(repo, embedder, asked: provider);
        await extractor.extract(id);
        add('unreadWindows', extractor.unreadWindows);
        final finder = QuoteFinder([for (final c in await chunksOfNote(repo, id)) (text: c.text, page: c.page)]);
        for (final answer in provider.answers) {
          final written = parseConcepts(answer);
          add('relationsWritten', written.relations.length);
          add('relationsQuoteNotFound', written.relations.where((r) => finder.find(r.quote) == null).length);
          add('conceptsWritten', written.concepts.length);
          add('conceptsQuoteNotFound', written.concepts.where((c) => finder.find(c.quote) == null).length);
        }
        for (final r in await store.relationsOf(id)) {
          add('relationsKept', 1);
          relations.add(_row(['', language, model, name, r.page == null ? null : r.page! + 1, r.from, r.kind.name, r.to, r.quote]));
        }
        for (final m in await store.mentionsOf(id)) {
          add('conceptsKept', 1);
          concepts.add(_row(['', language, model, name, m.page == null ? null : m.page! + 1, m.name, m.kind.name, m.definition, m.quote]));
        }
        stdout.writeln('READ $language/$name');
      }

      // the merge as the app makes it, with its questions to the model about names that may be one concept
      final graphs = GraphService(repo, ai: AiService(providers: [provider]), embedder: embedder, embedderReady: () => true)..nameTopics = false;
      await graphs.generate('concepts');
      final answers = await store.answers();
      final merged = mergeConcepts(await store.allMentions(), answers: answers);
      for (final m in _merges(merged.concepts, answers)) {
        merges.add(_row(['', language, model, m.how, m.concept.name, m.main.name, m.main.definition, m.main.quote, names[m.main.noteId], m.other.name, m.other.definition, m.other.quote, names[m.other.noteId]]));
      }
      stats.add({'language': language, 'model': model, ...count, 'questionsAnswered': answers.length});
      await repo.database.close();
    }

    File('${out.path}/relations.csv').writeAsStringSync('${relations.join('\n')}\n');
    File('${out.path}/concepts.csv').writeAsStringSync('${concepts.join('\n')}\n');
    File('${out.path}/merges.csv').writeAsStringSync('${merges.join('\n')}\n');
    File('${out.path}/stats.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(stats));
    process.kill();
  }, skip: pages == null ? 'needs BENCH_PAGES (see README.md)' : null, timeout: Timeout.none);
}
