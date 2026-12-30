import '../ai/ai_texts.dart';
import '../data/note_repository.dart';
import 'concept_index.dart';
import 'concept_lookup.dart';
import 'concept_model.dart';

/// What the tool that looks up a concept answers (for the assistant and for agents outside the app).

/// Where the concepts of the notes can be looked up. With [only], in those notes alone.
abstract interface class ConceptApi {
  /// Whether there is anything to look up: the tool is offered only then.
  Future<bool> hasConcepts({Set<String>? only});

  /// What the notes say of the concept [name], or with [to] how the two are connected.
  Future<String> concept(String name, {String? to, Set<String>? only});
}

/// A place the answer quotes, for the assistant to cite.
typedef ConceptSource = ({String noteId, String title, int? page, String text});

/// The most characters of an answer.
const maxConceptAnswer = 6000;
const _mostPerRelation = 6, _mostPlaces = 15;

const _said = {
  ConceptRelation.isA: 'is a',
  ConceptRelation.partOf: 'is part of',
  ConceptRelation.requires: 'requires',
  ConceptRelation.causes: 'causes',
  ConceptRelation.usedFor: 'is used for',
  ConceptRelation.contrastsWith: 'contrasts with',
  ConceptRelation.exampleOf: 'is an example of',
  ConceptRelation.relatedTo: 'is related to',
};

/// "A requires B".
String relationLine(ConceptData data, ConceptEdge e) => '${data.concepts[e.from].name} ${_said[e.kind]} ${data.concepts[e.to].name}';

String _cut(String text, int most) {
  final one = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length > most ? '${one.substring(0, most)}...' : one;
}

/// The answer to a look-up of [name] (and [to]) in the notes that may be seen (see [ConceptIndex]). [nameOf] is what a note is called
/// in the marks, when that is not its title.
Future<({String text, List<ConceptSource> sources})> conceptAnswer(NoteRepository notes, String name, {String? to, Set<String>? only, Future<String?> Function(String id)? nameOf}) async {
  final data = await ConceptIndex.of(notes).data(only: only);
  if (data == null) return (text: 'No concepts have been read from these notes.', sources: const <ConceptSource>[]);
  // (asked now: a note that was locked since is left out here too)
  final titles = <String, String>{for (final n in await notes.listNotes()) if (!n.locked && (only == null || only.contains(n.id))) n.id: n.title.trim().isEmpty ? 'Untitled' : n.title};
  // (only the notes that are quoted are given a name of their own)
  final renamed = <String>{};
  Future<void> call(ConceptSpot? spot) async {
    final id = spot?.noteId;
    if (nameOf == null || id == null || !titles.containsKey(id) || !renamed.add(id)) return;
    titles[id] = await nameOf(id) ?? titles[id]!;
  }
  final sources = <ConceptSource>[];
  final out = StringBuffer(AiTexts.conceptNotice.fill());
  var full = false;

  String mark(ConceptSpot s) => '[${titles[s.noteId]} - ${s.page == null ? 'Title' : 'Page ${s.page! + 1}'}] (note id ${s.noteId})';
  // (false when there was no room: nothing after it is added either)
  bool line(String text, [ConceptSpot? spot, String? quoted]) {
    if (full || out.length + text.length + 1 > maxConceptAnswer - 40) {
      full = true;
      return false;
    }
    out.write('\n$text');
    if (spot != null) sources.add((noteId: spot.noteId, title: titles[spot.noteId]!, page: spot.page, text: quoted ?? spot.quote));
    return true;
  }

  ConceptSpot? seen(List<ConceptSpot> spots) => spots.where((s) => titles.containsKey(s.noteId)).firstOrNull;

  Future<void> edge(ConceptEdge e, [String start = '-']) async {
    final spot = seen(e.evidence);
    if (spot == null || full) return;
    await call(spot);
    final quote = _cut(spot.quote, 200);
    line('$start ${relationLine(data, e)} ${mark(spot)}${quote.isEmpty ? '' : ': "$quote"'}', spot, quote);
  }

  ({String text, List<ConceptSource> sources}) done() => (text: full ? '$out\n(Cut short: there is more.)' : '$out', sources: sources);

  String unknown(String asked) {
    final near = data.near(asked);
    return 'No concept called "${_cut(asked, 80)}" was read in the notes. ${near.isEmpty ? 'No name is close to it.' : 'The nearest names: ${near.map((n) => '"$n"').join(', ')}.'}';
  }

  final from = data.lookup(name);
  if (from.isEmpty) {
    line(unknown(name));
    return done();
  }
  if (to != null) {
    final goal = data.lookup(to);
    if (goal.isEmpty) {
      line(unknown(to));
      return done();
    }
    final a = data.concepts[from.first].name, b = data.concepts[goal.first].name;
    if (from.any(goal.contains)) {
      line('"${_cut(name, 80)}" and "${_cut(to, 80)}" are names of the same concept here: $a.');
      return done();
    }
    // (a step that no note may be quoted for is no step)
    final chains = [for (final c in data.chains(from, goal)) if (c.every((e) => seen(data.edges[e].evidence) != null)) c];
    if (chains.isEmpty) {
      line(AiTexts.conceptNoPath.fill({'from': a, 'to': b}));
      return done();
    }
    line('The shortest chains of relations between $a and $b:');
    for (final (i, chain) in chains.indexed) {
      line('Chain ${i + 1}:');
      for (final (k, e) in chain.indexed) {
        await edge(data.edges[e], '${k + 1}.');
      }
    }
    return done();
  }

  for (final i in from) {
    final c = data.concepts[i];
    line('\nConcept: ${c.name} (${c.kind.name})');
    if (c.aliases.isNotEmpty) line('Also written: ${_cut(c.aliases.join(', '), 300)}');
    final defined = c.definedAt;
    if (defined != null && titles.containsKey(defined.noteId)) {
      await call(defined);
      final definition = _cut(c.definition, 500);
      line('Definition: $definition ${mark(defined)}', defined, '$definition ${defined.quote}');
    }
    for (final kind in ConceptRelation.values) {
      final of = [for (final e in data.edgesOf[i]) if (data.edges[e].kind == kind && seen(data.edges[e].evidence) != null) data.edges[e]];
      if (of.isEmpty) continue;
      line('Relations "${_said[kind]}":');
      for (final e in of.take(_mostPerRelation)) {
        await edge(e);
      }
      if (of.length > _mostPerRelation) line('(${of.length - _mostPerRelation} more)');
    }
    final places = [for (final p in c.places) if (titles.containsKey(p.noteId)) p];
    if (places.isNotEmpty) line('Mentioned in:');
    for (final p in places.take(_mostPlaces)) {
      if (full) break;
      await call(p);
      line('- ${mark(p)}', p);
    }
    if (places.length > _mostPlaces) line('(${places.length - _mostPlaces} more places)');
  }
  return done();
}
