import 'dart:math' as math;

import '../ai/rank_terms.dart';
import 'concept_model.dart';
import 'concept_rank.dart';

/// The concepts of the notes as they are looked up: by any of their names, from one to another, and from a question. Pure; what it is
/// made of is put together by `buildConceptData`.

/// Where a note speaks of something, in its words.
typedef ConceptSpot = ({String noteId, int? page, String quote});

class IndexedConcept {
  final String name;
  final List<String> aliases;
  final ConceptKind kind;

  /// Empty when no note defines it; [definedAt] is where it is said.
  final String definition;
  final ConceptSpot? definedAt;

  /// One for each page that mentions it.
  final List<ConceptSpot> places;

  const IndexedConcept({required this.name, this.aliases = const [], this.kind = ConceptKind.concept, this.definition = '', this.definedAt, this.places = const []});
}

/// "[from] [kind] [to]", with everywhere a note says so.
class ConceptEdge {
  final int from, to;
  final ConceptRelation kind;
  final List<ConceptSpot> evidence;

  const ConceptEdge(this.from, this.kind, this.to, this.evidence);
}

/// The longest chain of relations that says anything about how two things are connected.
const maxChainSteps = 6;

class ConceptData {
  final List<IndexedConcept> concepts;
  final List<ConceptEdge> edges;

  /// The edges of each concept, by their place in [edges].
  final List<List<int>> edgesOf;

  /// The pages that mention a concept: the node of page `i` in [graph] comes after the concepts.
  final List<({String noteId, int page})> pages;
  final ConceptRankGraph graph;

  /// The concepts that go by a name (as [conceptNorm] writes it), and by what that name may be the plural of.
  final Map<String, List<int>> _named, _singular;

  ConceptData._(this.concepts, this.edges, this.edgesOf, this.pages, this.graph, this._named, this._singular);

  factory ConceptData(List<IndexedConcept> concepts, List<ConceptEdge> edges) {
    final named = <String, List<int>>{}, singular = <String, List<int>>{};
    void add(Map<String, List<int>> to, String name, int i) {
      if (name.isEmpty) return;
      final list = to[name] ??= [];
      if (!list.contains(i)) list.add(i);
    }

    for (var i = 0; i < concepts.length; i++) {
      for (final form in [concepts[i].name, ...concepts[i].aliases]) {
        final norm = conceptNorm(form);
        add(named, norm, i);
        for (final s in singularCandidates(norm)) {
          add(singular, s, i);
        }
      }
    }
    final edgesOf = [for (var i = 0; i < concepts.length; i++) <int>[]];
    final links = <(int, int, double)>[];
    for (var e = 0; e < edges.length; e++) {
      edgesOf[edges[e].from].add(e);
      edgesOf[edges[e].to].add(e);
      links.add((edges[e].from, edges[e].to, 1));
    }
    final pages = <({String noteId, int page})>[];
    final pageAt = <(String, int), int>{};
    for (var i = 0; i < concepts.length; i++) {
      for (final p in concepts[i].places) {
        final page = p.page;
        if (page == null) continue;
        final at = pageAt[(p.noteId, page)] ??= () {
          pages.add((noteId: p.noteId, page: page));
          return pages.length - 1;
        }();
        links.add((i, concepts.length + at, 1));
      }
    }
    return ConceptData._(concepts, edges, edgesOf, pages, ConceptRankGraph(concepts.length + pages.length, links), named, singular);
  }

  /// The concepts called [name], by any of their names; several when it means several things.
  List<int> lookup(String name) {
    final split = splitAcronym(name);
    for (final form in [name, split.base, ?split.acronym]) {
      final norm = conceptNorm(form);
      final found = _named[norm] ?? _singular[norm];
      if (found != null) return found;
      for (final s in singularCandidates(norm)) {
        if (_named[s] case final list?) return list;
      }
    }
    return const [];
  }

  /// The names closest to [name] by their letters, for one that is not known.
  List<String> near(String name, {int most = 5}) {
    final asked = _trigrams(conceptNorm(name));
    if (asked.isEmpty) return const [];
    final best = <int, double>{};
    for (final e in _named.entries) {
      final has = _trigrams(e.key);
      var common = 0;
      for (final t in has) {
        if (asked.contains(t)) common++;
      }
      final score = 2 * common / (asked.length + has.length);
      if (score < 0.35) continue;
      for (final i in e.value) {
        best[i] = math.max(best[i] ?? 0, score);
      }
    }
    final order = best.keys.toList()..sort((a, b) => best[a] != best[b] ? best[b]!.compareTo(best[a]!) : a.compareTo(b));
    return {for (final i in order) concepts[i].name}.take(most).toList();
  }

  static Set<String> _trigrams(String norm) {
    if (norm.isEmpty) return const {};
    final s = '  $norm ';
    return {for (var i = 0; i + 3 <= s.length; i++) s.substring(i, i + 3)};
  }

  int _other(int edge, int node) => edges[edge].from == node ? edges[edge].to : edges[edge].from;

  /// The shortest chains of relations from one of [from] to one of [to], at most [most], each as the edges of its steps. A relation is
  /// walked either way. Empty when there is none of at most [maxChainSteps] steps.
  List<List<int>> chains(List<int> from, List<int> to, {int most = 3}) {
    // (how far each concept is from the goal)
    final far = <int, int>{for (final t in to) t: 0};
    var ring = [...far.keys];
    for (var d = 1; d <= maxChainSteps && ring.isNotEmpty && !from.any(far.containsKey); d++) {
      final next = <int>[];
      for (final node in ring) {
        for (final e in edgesOf[node]) {
          final other = _other(e, node);
          if (far.containsKey(other)) continue;
          far[other] = d;
          next.add(other);
        }
      }
      ring = next;
    }
    final starts = [for (final f in from) if (far.containsKey(f)) f];
    if (starts.isEmpty) return const [];
    final shortest = starts.map((s) => far[s]!).reduce(math.min);
    if (shortest == 0) return const [];
    final out = <List<int>>[];
    final path = <int>[];
    void walk(int node) {
      if (out.length >= most) return;
      if (far[node] == 0) {
        out.add([...path]);
        return;
      }
      // (one step to each neighbour: two relations between the same two concepts are the same chain)
      final taken = <int>{};
      for (final e in edgesOf[node]) {
        final other = _other(e, node);
        if (far[other] != far[node]! - 1 || !taken.add(other)) continue;
        path.add(e);
        walk(other);
        path.removeLast();
      }
    }

    for (final s in starts) {
      if (far[s] == shortest) walk(s);
    }
    return out;
  }

  static final _elided = RegExp(r'''(?<!\p{L})(?:l|d|qu|dell|nell|all|sull)['’](?=\p{L})''', caseSensitive: false, unicode: true);
  static final _wordPattern = RegExp(r'[\p{L}\p{N}]+', unicode: true);

  /// The concepts [question] names, one list for each name said (a name of several things has them all). The longest name is taken
  /// first; a word that says nothing by itself ("the", "how") names nothing.
  List<List<int>> named(String question) {
    final words = conceptWords(question.replaceAll(_elided, ''));
    final written = {for (final m in _wordPattern.allMatches(question)) m[0]!};
    final out = <List<int>>[];
    final said = <int>{};
    for (var i = 0; i < words.length; i++) {
      for (var n = math.min(6, words.length - i); n >= 1; n--) {
        final name = words.sublist(i, i + n).join(' ');
        // (a short word is a name only when it is written as an abbreviation)
        if (n == 1 && (rankTerms(name).isEmpty || (name.length < 3 && !written.contains(name.toUpperCase())))) continue;
        var found = _named[name];
        if (found == null) {
          for (final s in singularCandidates(name)) {
            found ??= _named[s];
          }
        }
        if (found == null) continue;
        if (!found.any(said.contains)) out.add(found);
        said.addAll(found);
        i += n - 1;
        break;
      }
    }
    return out;
  }
}
