import 'graph_builder.dart' show telltaleWords;
import 'graph_model.dart';

/// What joins two nodes, as it can be told to a person.
enum JoinKind {
  /// Close in meaning, and both say [JoinReason.words].
  sharedWords,

  /// Close in meaning, with no telling word in common.
  similarMeaning,

  /// One note links to the other.
  linked,

  /// Two notes that cite the same source.
  sameSource,

  /// Two facts that give different numbers for the same thing.
  differentNumbers,

  /// A line the person added.
  userLink,

  /// A topic and a node in it.
  inTopic,

  /// A note and a fact taken from it.
  fromNote,

  /// Relations the notes state between two concepts (see [JoinReason.relations]).
  stated,
}

/// Why two nodes are joined, as data: the view puts it into the person's language.
class JoinReason {
  final JoinKind kind;

  /// The telling words both nodes say, the most telling first (only for [JoinKind.sharedWords]).
  final List<String> words;

  /// What the notes state (only for [JoinKind.stated]); [GraphRelation.reversed] is as on the edge.
  final List<GraphRelation> relations;

  const JoinReason(this.kind, [this.words = const [], this.relations = const []]);
}

/// The reasons for the lines of one graph. How many nodes say each word is counted once, when this is made, so it is kept for the graph.
class JoinReasons {
  /// The most words one reason names.
  static const maxWords = 3;

  final KnowledgeGraph graph;

  /// How many nodes say each word, and how many nodes were counted. Topic nodes are not: their names are made of their members' words.
  final Map<String, int> _nodes = {};
  int _counted = 0;

  JoinReasons(this.graph) {
    for (final n in graph.nodes) {
      if (n.kind == GraphNodeKind.topic) continue;
      _counted++;
      for (final w in _words(n)) {
        _nodes[w] = (_nodes[w] ?? 0) + 1;
      }
    }
  }

  static Set<String> _words(GraphNode n) => telltaleWords('${n.label} ${n.detail}').toSet();

  /// Why [edge] (a line of [graph]) joins its two nodes.
  JoinReason of(GraphEdge edge) => switch (edge.kind) {
        GraphEdgeKind.similar => _shared(graph.nodes[edge.a], graph.nodes[edge.b]),
        GraphEdgeKind.link => const JoinReason(JoinKind.linked),
        GraphEdgeKind.cites => const JoinReason(JoinKind.sameSource),
        GraphEdgeKind.contradicts => const JoinReason(JoinKind.differentNumbers),
        GraphEdgeKind.user => const JoinReason(JoinKind.userLink),
        GraphEdgeKind.member => const JoinReason(JoinKind.inTopic),
        GraphEdgeKind.source => const JoinReason(JoinKind.fromNote),
        GraphEdgeKind.relation => JoinReason(JoinKind.stated, const [], edge.relations),
      };

  /// The words both say. The fewer nodes say a word the more it tells, and one that more than half of them say (beyond these two) tells
  /// nothing; of words said equally often, those in the names of the nodes come first.
  JoinReason _shared(GraphNode a, GraphNode b) {
    final inNames = {...telltaleWords(a.label), ...telltaleWords(b.label)};
    int count(String w) => _nodes[w] ?? 0;
    final both = _words(a).intersection(_words(b)).where((w) => count(w) <= 2 || count(w) * 2 <= _counted).toList()
      ..sort((x, y) {
        var c = count(x).compareTo(count(y));
        if (c == 0) c = (inNames.contains(x) ? 0 : 1).compareTo(inNames.contains(y) ? 0 : 1);
        return c != 0 ? c : x.compareTo(y);
      });
    return both.isEmpty ? const JoinReason(JoinKind.similarMeaning) : JoinReason(JoinKind.sharedWords, both.take(maxWords).toList());
  }
}
