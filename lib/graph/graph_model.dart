import 'dart:convert';

import 'concept_model.dart';

export 'concept_model.dart' show ConceptRelation;

/// What a node of the graph stands for. (New ones at the end: graphs that were kept are read by the number.)
enum GraphNodeKind { note, fact, topic, concept }

/// Why two nodes are joined.
enum GraphEdgeKind {
  /// Their meaning is close.
  similar,

  /// One note links to the other.
  link,

  /// A topic and a node in it.
  member,

  /// A note and a fact taken from it.
  source,

  /// Two notes that cite the same source. (After the others: graphs that were kept are read by the number.)
  cites,

  /// Two facts of different notes that give different numbers for the same thing. (Last: graphs that were kept are read by the number.)
  contradicts,

  /// A line the person added. Only in a graph with its edits (see graph_edits.dart): a kept graph never has it, older versions could not
  /// read it.
  user,

  /// Two concepts that notes state a relation between (see [GraphEdge.relations]). (Last.)
  relation,
}

/// What a kind of graph is, said in one place. A kept graph names its kind with a word ([KnowledgeGraph.mode]).
enum GraphMode {
  notes(GraphNodeKind.note, hasPages: false, studied: false, topicHubs: false, noteHubs: false),
  facts(GraphNodeKind.fact, hasPages: true, studied: true, topicHubs: true, noteHubs: true),
  concepts(GraphNodeKind.concept, hasPages: true, studied: true, topicHubs: true, noteHubs: false);

  /// What the things the graph is about are drawn as.
  final GraphNodeKind nodeKind;

  /// Whether they are from a page of a note (else from a note as a whole).
  final bool hasPages;

  /// Whether there is something to be asked about: flashcards, quizzes, what is known of a topic.
  final bool studied;

  /// Whether topics get a node of their own, and whether the notes can have one.
  final bool topicHubs, noteHubs;

  const GraphMode(this.nodeKind, {required this.hasPages, required this.studied, required this.topicHubs, required this.noteHubs});

  static GraphMode of(String mode) => values.where((m) => m.name == mode).firstOrNull ?? notes;
}

/// A place a concept is mentioned: the note, the page, the words that show it, and the name and definition as that note has them (so
/// that what one note said can be taken out again when it is locked).
class GraphPlace {
  final String noteId;
  final int? page;
  final String quote, name, definition;

  const GraphPlace({required this.noteId, this.page, this.quote = '', this.name = '', this.definition = ''});
}

/// The words of a note that state a relation.
class GraphEvidence {
  final String noteId;
  final int? page;
  final String quote;

  const GraphEvidence({required this.noteId, this.page, this.quote = ''});
}

/// One relation of the pair of nodes an edge joins, from its [GraphEdge.a] to its [GraphEdge.b] - or the other way round when [reversed].
class GraphRelation {
  final ConceptRelation kind;
  final bool reversed;
  final List<GraphEvidence> evidence;

  const GraphRelation(this.kind, {this.reversed = false, this.evidence = const []});

  GraphRelation turned() => GraphRelation(kind, reversed: !reversed, evidence: evidence);
}

/// [relations] with those that say the same made one, each piece of evidence once.
List<GraphRelation> joinRelations(Iterable<GraphRelation> relations) {
  final out = <(ConceptRelation, bool), Map<(String, int?, String), GraphEvidence>>{};
  for (final r in relations) {
    final evidence = out[(r.kind, r.reversed)] ??= {};
    for (final e in r.evidence) {
      evidence.putIfAbsent((e.noteId, e.page, e.quote), () => e);
    }
  }
  return [for (final e in out.entries) GraphRelation(e.key.$1, reversed: e.key.$2, evidence: e.value.values.toList())];
}

/// One thing a note says that can be asked about: a fact, a concept's definition, or the words that state a relation.
class GraphStatement {
  /// The node it is from (of a relation: its first end), an index into the graph's nodes.
  final int node;
  final String title, sentence;

  /// Null: it was added by hand.
  final String? noteId;
  final int? page;

  const GraphStatement(this.node, this.title, this.sentence, this.noteId, this.page);
}

/// The [KnowledgeGraph.embedder] of a graph the person makes by hand (it was not made from notes, all of it is in its edits).
const manualEmbedder = 'manual';

/// A node of the knowledge graph: a fact, a note, or a hub that joins a topic or a note. [x] and [y] come from the layout.
class GraphNode {
  final String id;
  final GraphNodeKind kind;
  final String label;

  /// The longer text (a fact's sentence), if any.
  final String detail;

  /// The note it is from (a note's own id for a note), and the page in it (zero-based), if known.
  final String? noteId;
  final int? page;

  /// A fact's kind (Fact, Definition, Data, Method, Result, Claim); of a concept the name of its [ConceptKind].
  final String? tag;

  /// Where a concept is mentioned (empty for other nodes), and what tells it from another of the same name (see [ConceptAnswer]).
  final List<GraphPlace> places;
  final String scope;

  /// Its topic, or -1 when it belongs to none.
  int cluster;
  double x, y;
  double size;

  /// Whether the person pinned it: it stays where it is when the picture is made again. Not part of the made graph (see `encode`):
  /// it comes from the person's edits.
  bool pinned;

  GraphNode({
    required this.id,
    required this.kind,
    required this.label,
    this.detail = '',
    this.noteId,
    this.page,
    this.tag,
    this.cluster = -1,
    this.x = 0,
    this.y = 0,
    this.size = 1,
    this.pinned = false,
    this.places = const [],
    this.scope = '',
  });

  /// The other names a concept goes by in its places, abbreviations included.
  List<String> get aliases {
    final out = <String, String>{};
    for (final p in places) {
      final split = splitAcronym(p.name);
      for (final form in [split.base, ?split.acronym]) {
        if (form.isNotEmpty && form.toLowerCase() != label.toLowerCase()) out.putIfAbsent(form.toLowerCase(), () => form);
      }
    }
    return out.values.toList()..sort();
  }
}

/// A line between two nodes, [weight] telling how strong the link is (similarity, or 1 for a link written in a note).
class GraphEdge {
  /// Indexes into [KnowledgeGraph.nodes].
  final int a, b;
  final double weight;
  final GraphEdgeKind kind;

  /// All the relations of the pair (an edge of the kind [GraphEdgeKind.relation]): one line is drawn for them, and they are listed.
  final List<GraphRelation> relations;

  const GraphEdge(this.a, this.b, this.weight, this.kind, [this.relations = const []]);
}

/// A topic: a group of nodes that are about the same thing.
class GraphCluster {
  final int id;
  final String label;
  final int size;

  /// Whether the name was written by a model (else it comes from the titles of what is in the topic).
  final bool named;

  /// The theme the topic is part of (a group of topics), or -1 when it has none (a topic the person made, or an older graph).
  final int theme;
  const GraphCluster(this.id, this.label, this.size, {this.named = false, this.theme = -1});
}

/// A built graph with its layout: what the view draws, and what is kept between runs.
class KnowledgeGraph {
  /// 'notes', 'facts' or 'concepts' (the name of a [GraphMode], see [kind]).
  final String mode;
  final DateTime builtAt;
  final List<GraphNode> nodes;
  final List<GraphEdge> edges;
  final List<GraphCluster> clusters;

  /// How the vectors were made ('lexical' when there was no sentence model), for the view to say.
  final String embedder;

  /// Whether the person's edits are laid over it: such a graph is for showing, and is never kept.
  final bool edited;

  KnowledgeGraph({required this.mode, required this.builtAt, required this.nodes, required this.edges, required this.clusters, this.embedder = '', this.edited = false});

  bool get isEmpty => nodes.isEmpty;

  GraphMode get kind => GraphMode.of(mode);

  /// The relations of the node [index]: with the node at the other end, and whether this one is what the relation is said of.
  List<({int other, GraphRelation relation, bool from})> relationsOf(int index) => [
        for (final e in edges)
          if (e.a == index || e.b == index)
            for (final r in e.relations) (other: e.a == index ? e.b : e.a, relation: r, from: (e.a == index) != r.reversed),
      ];

  /// What the notes of a studied graph say in the topic [cluster] (null: in all of it): each fact; of concepts each definition, and
  /// the words of each relation that has an end there. The same words from the same place are one.
  List<GraphStatement> statements([int? cluster]) {
    if (!kind.studied) return const [];
    final out = <(String?, int?, String), GraphStatement>{};
    void add(int node, String title, String sentence, String? noteId, int? page) {
      if (sentence.isNotEmpty) out.putIfAbsent((noteId, page, sentence), () => GraphStatement(node, title, sentence, noteId, page));
    }

    bool inTopic(int i) => cluster == null || nodes[i].cluster == cluster;
    for (var i = 0; i < nodes.length; i++) {
      final n = nodes[i];
      if (n.kind == kind.nodeKind && inTopic(i)) add(i, n.label, n.detail, n.noteId, n.page);
    }
    for (final e in edges) {
      if (e.relations.isEmpty || !(inTopic(e.a) || inTopic(e.b))) continue;
      for (final r in e.relations) {
        final from = r.reversed ? e.b : e.a, to = r.reversed ? e.a : e.b;
        for (final s in r.evidence) {
          add(from, '${nodes[from].label} - ${nodes[to].label}', s.quote, s.noteId, s.page);
        }
      }
    }
    return out.values.toList();
  }

  /// The places the topic [cluster] rests on, with the nodes that are there: of facts theirs; of concepts where they are defined and
  /// where their relations are stated; in a graph of notes the notes. A place can be listed for several nodes, a node once at a place.
  Map<(String, int?), List<GraphNode>> topicPlaces(int cluster) {
    final out = <(String, int?), Set<GraphNode>>{};
    void add(String noteId, int? page, GraphNode n) => (out[(noteId, kind.hasPages ? page : null)] ??= {}).add(n);
    for (final n in nodes) {
      if (n.cluster != cluster || n.kind != kind.nodeKind) continue;
      if (kind != GraphMode.concepts) {
        if (n.noteId != null) add(n.noteId!, n.page, n);
      } else {
        if (n.noteId != null && n.detail.isNotEmpty) add(n.noteId!, n.page, n);
        for (final p in n.places) {
          if (p.definition.isNotEmpty) add(p.noteId, p.page, n);
        }
      }
    }
    for (final e in edges) {
      for (final r in e.relations) {
        for (final n in [nodes[e.a], nodes[e.b]]) {
          if (n.cluster != cluster) continue;
          for (final s in r.evidence) {
            add(s.noteId, s.page, n);
          }
        }
      }
    }
    return {for (final e in out.entries) e.key: e.value.toList()};
  }

  String encode() {
    assert(!edited && !edges.any((e) => e.kind == GraphEdgeKind.user), 'a graph with edits is never kept');
    return jsonEncode({
        'v': 1,
        'mode': mode,
        'at': builtAt.millisecondsSinceEpoch,
        'emb': embedder,
        'nodes': [
          for (final n in nodes)
            [
              n.id, n.kind.index, n.label, n.detail, n.noteId, n.page, n.tag, n.cluster, _r(n.x), _r(n.y), _r(n.size),
              // (only concepts have these: notes and facts are written as they always were)
              if (n.places.isNotEmpty) [for (final p in n.places) [p.noteId, p.page, p.quote, p.name, p.definition]],
              if (n.places.isNotEmpty && n.scope.isNotEmpty) n.scope,
            ],
        ],
        'edges': [
          for (final e in edges)
            [
              e.a, e.b, _r(e.weight), e.kind.index,
              if (e.relations.isNotEmpty) [for (final r in e.relations) [r.kind.name, r.reversed ? 1 : 0, [for (final s in r.evidence) [s.noteId, s.page, s.quote]]]],
            ],
        ],
        // (older versions read [id, label, size] and a 1 when named: a theme goes after that place, which is then a 0 when not named)
        'clusters': [
          for (final c in clusters) [c.id, c.label, c.size, if (c.theme >= 0) ...[c.named ? 1 : 0, c.theme] else if (c.named) 1],
        ],
      });
  }

  static double _r(double v) => (v * 100).roundToDouble() / 100;

  static KnowledgeGraph? decode(String source) {
    try {
      final m = jsonDecode(source) as Map;
      if (m['v'] != 1) return null;
      return KnowledgeGraph(
        mode: m['mode'] as String,
        builtAt: DateTime.fromMillisecondsSinceEpoch(m['at'] as int),
        embedder: m['emb'] as String? ?? '',
        nodes: [
          for (final n in (m['nodes'] as List).cast<List>())
            GraphNode(
              id: n[0] as String,
              kind: GraphNodeKind.values[n[1] as int],
              label: n[2] as String,
              detail: n[3] as String,
              noteId: n[4] as String?,
              page: n[5] as int?,
              tag: n[6] as String?,
              cluster: n[7] as int,
              x: (n[8] as num).toDouble(),
              y: (n[9] as num).toDouble(),
              size: (n[10] as num).toDouble(),
              places: n.length > 11 ? [for (final p in (n[11] as List).cast<List>()) GraphPlace(noteId: p[0] as String, page: p[1] as int?, quote: p[2] as String, name: p[3] as String, definition: p[4] as String)] : const [],
              scope: n.length > 12 ? n[12] as String : '',
            ),
        ],
        edges: [
          for (final e in (m['edges'] as List).cast<List>())
            GraphEdge(e[0] as int, e[1] as int, (e[2] as num).toDouble(), e[3] == GraphEdgeKind.user.index ? throw const FormatException('not a kept graph') : GraphEdgeKind.values[e[3] as int], [
              if (e.length > 4)
                for (final r in (e[4] as List).cast<List>())
                  GraphRelation(ConceptRelation.of(r[0] as String), reversed: r[1] == 1, evidence: [for (final s in (r[2] as List).cast<List>()) GraphEvidence(noteId: s[0] as String, page: s[1] as int?, quote: s[2] as String)]),
            ]),
        ],
        clusters: [
          for (final c in (m['clusters'] as List).cast<List>()) GraphCluster(c[0] as int, c[1] as String, c[2] as int, named: c.length > 3 && c[3] == 1, theme: c.length > 4 ? c[4] as int : -1),
        ],
      );
    } catch (_) {
      return null;
    }
  }
}
