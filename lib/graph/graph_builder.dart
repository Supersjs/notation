import 'dart:math' as math;
import 'dart:typed_data';

import 'communities.dart';
import 'graph_model.dart';

/// Whether this is the browser build (the same check as `kIsWeb`, without pulling Flutter into this file).
const _web = bool.fromEnvironment('dart.library.js_interop');

/// One thing to put in the graph: a note or a fact, with the vector that says what it is about.
class GraphInput {
  final String id;
  final GraphNodeKind kind;
  final String label;
  final String detail;
  final String? noteId;
  final int? page;
  final String? tag;

  /// Length 1; null when there is nothing to read it from (the node then has no similar edges).
  final Float32List? vector;

  /// Words that tell what it is about (they name its topic).
  final List<String> keywords;

  /// Whether the label is only a stand-in ("Untitled"), which must not name a topic.
  final bool nameless;

  /// See [GraphNode.places] and [GraphNode.scope].
  final List<GraphPlace> places;
  final String scope;

  const GraphInput({
    required this.id,
    required this.kind,
    required this.label,
    this.detail = '',
    this.noteId,
    this.page,
    this.tag,
    this.vector,
    this.keywords = const [],
    this.nameless = false,
    this.places = const [],
    this.scope = '',
  });
}

/// A relation the notes state from one input to another (by their ids); [GraphRelation.reversed] is not used here.
typedef GraphLink = ({String from, String to, GraphRelation relation});

/// How the structure is made.
class GraphSettings {
  /// How many nearest neighbours each node is joined to at most.
  final int neighbours;

  /// The least cosine for two nodes to be joined.
  final double minSimilarity;

  /// A topic with fewer nodes than this is folded into the nearest bigger one.
  final int minTopicSize;

  /// Whether a topic gets a node of its own, joined to its members (only for topics of at least 3).
  final bool topicHubs;

  /// Whether a note gets a node, joined to the facts taken from it.
  final bool noteHubs;

  /// The most similar lines a node has, counting those the other end asked for (null: no such limit), and what their weight is
  /// times: in a graph of stated relations a likeness says less.
  final int? similarCap;
  final double similarWeight;

  const GraphSettings({this.neighbours = 4, this.minSimilarity = 0.45, this.minTopicSize = 2, this.topicHubs = true, this.noteHubs = false, this.similarCap, this.similarWeight = 1});
}

/// The words that tell topics apart: lower case, three letters or more, without the little words of English, German and French.
const _little = {
  'the', 'and', 'for', 'are', 'was', 'were', 'with', 'from', 'that', 'this', 'these', 'those', 'which', 'has', 'have', 'had', 'can',
  'not', 'but', 'into', 'its', 'their', 'than', 'then', 'such', 'also', 'may', 'will', 'been', 'being', 'each', 'one', 'two', 'all',
  'der', 'die', 'das', 'und', 'ist', 'sind', 'war', 'mit', 'von', 'zu', 'den', 'dem', 'des', 'ein', 'eine', 'einen', 'einer',
  'nicht', 'auch', 'auf', 'für', 'bei', 'als', 'oder', 'aber', 'wird', 'werden', 'sich', 'wie', 'kann', 'les', 'est', 'sont', 'une',
  'pour', 'dans', 'que', 'qui', 'avec', 'sur', 'aux',
};

List<String> telltaleWords(String text) => [
      for (final m in RegExp(r'[\p{L}\p{N}]{3,}', unicode: true).allMatches(text.toLowerCase()))
        if (!_little.contains(m[0]!) && !RegExp(r'^\d+$').hasMatch(m[0]!)) m[0]!,
    ];

/// The graph of [inputs] (without positions: see `layoutGraph`). [links] joins nodes by their ids (a note that links to another).
/// A pure function: the same input gives the same graph.
///
/// [shared] joins notes that cite the same sources: the two ids and how many sources they have in common.
///
/// [relations] are the stated ones: a pair has one line that holds all of them, and no similar line besides.
KnowledgeGraph buildGraph(String mode, List<GraphInput> inputs, {List<GraphLink> relations = const [], List<(String, String)> links = const [], List<(String, String, int)> shared = const [], List<(String, String)> clashes = const [], GraphSettings settings = const GraphSettings(), String embedder = '', DateTime? now}) {
  final nodes = <GraphNode>[
    for (final i in inputs) GraphNode(id: i.id, kind: i.kind, label: i.label, detail: i.detail, noteId: i.noteId, page: i.page, tag: i.tag, places: i.places, scope: i.scope),
  ];
  final n = nodes.length;
  final index = {for (var i = 0; i < n; i++) nodes[i].id: i};
  final weights = <int, double>{}; // a * n + b (a < b) -> weight
  final kinds = <int, GraphEdgeKind>{};

  void join(int a, int b, double w, GraphEdgeKind kind) {
    if (a == b) return;
    final lo = math.min(a, b), hi = math.max(a, b);
    final key = lo * n + hi;
    final old = weights[key];
    if (old == null || w > old) {
      weights[key] = w;
      kinds[key] = kind;
    } else if (kind == GraphEdgeKind.contradicts) {
      kinds[key] = kind; // (the same two facts are close in meaning, and that is why they clash: the clash is what is told)
    } else if (kind == GraphEdgeKind.link || (kind == GraphEdgeKind.cites && kinds[key] != GraphEdgeKind.link)) {
      // what a person wrote down (a link, a citation) is told from a likeness that was only worked out
      kinds[key] = kind;
      if (kind == GraphEdgeKind.cites && w > weights[key]!) weights[key] = w;
    }
  }

  // ---- relations the notes state
  final stated = <int, List<GraphRelation>>{};
  for (final r in relations) {
    final a = index[r.from], b = index[r.to];
    if (a == null || b == null || a == b) continue;
    final key = math.min<int>(a, b) * n + math.max<int>(a, b);
    (stated[key] ??= []).add(a < b ? r.relation : r.relation.turned());
  }
  final held = {for (final e in stated.entries) e.key: joinRelations(e.value)};
  for (final e in held.entries) {
    final times = e.value.fold(0, (sum, r) => sum + r.evidence.length);
    weights[e.key] = math.min(1.0, 0.7 + 0.1 * math.max(0, times - 1));
    kinds[e.key] = GraphEdgeKind.relation;
  }

  // ---- similar: each node to its nearest few
  final k = settings.neighbours;
  final bestId = List<List<int>>.generate(n, (_) => <int>[]);
  final bestSim = List<List<double>>.generate(n, (_) => <double>[]);
  void offer(int from, int to, double s) {
    if (held.isNotEmpty && held.containsKey(math.min<int>(from, to) * n + math.max<int>(from, to))) return;
    final ids = bestId[from], sims = bestSim[from];
    var at = ids.length;
    while (at > 0 && sims[at - 1] < s) {
      at--;
    }
    if (at >= k) return;
    ids.insert(at, to);
    sims.insert(at, s);
    if (ids.length > k) {
      ids.removeLast();
      sims.removeLast();
    }
  }

  _nearest(inputs, settings.minSimilarity, offer);
  final likely = <(double, int, int)>[];
  for (var a = 0; a < n; a++) {
    for (var j = 0; j < bestId[a].length; j++) {
      final b = bestId[a][j];
      final mutual = bestId[b].contains(a);
      final w = bestSim[a][j] * (mutual ? 1.0 : 0.85) * settings.similarWeight;
      if (settings.similarCap == null) {
        join(a, b, w, GraphEdgeKind.similar);
      } else if (a < b || !mutual) {
        likely.add((w, math.min(a, b), math.max(a, b)));
      }
    }
  }
  if (settings.similarCap case final cap?) {
    // the closest first, while both ends have room
    likely.sort((x, y) => x.$1 != y.$1 ? y.$1.compareTo(x.$1) : x.$2 != y.$2 ? x.$2.compareTo(y.$2) : x.$3.compareTo(y.$3));
    final used = List<int>.filled(n, 0);
    for (final (w, a, b) in likely) {
      if (used[a] >= cap || used[b] >= cap) continue;
      used[a]++;
      used[b]++;
      join(a, b, w, GraphEdgeKind.similar);
    }
  }
  // ---- links the person made
  for (final (from, to) in links) {
    final a = index[from], b = index[to];
    if (a != null && b != null) join(a, b, 1.0, GraphEdgeKind.link);
  }

  // ---- notes that cite the same source
  for (final (from, to, count) in shared) {
    final a = index[from], b = index[to];
    if (a != null && b != null) join(a, b, math.min(1.0, 0.55 + 0.15 * count), GraphEdgeKind.cites);
  }

  // ---- facts that disagree
  for (final (from, to) in clashes) {
    final a = index[from], b = index[to];
    if (a == null || b == null || a == b) continue;
    final lo = math.min(a, b), hi = math.max(a, b);
    weights[lo * n + hi] = math.max(weights[lo * n + hi] ?? 0, 0.6);
    kinds[lo * n + hi] = GraphEdgeKind.contradicts;
  }

  // ---- topics
  final adjacency = List<List<(int, double)>>.generate(n, (_) => []);
  for (final e in weights.entries) {
    final a = e.key ~/ n, b = e.key % n;
    adjacency[a].add((b, e.value));
    adjacency[b].add((a, e.value));
  }
  final pairs = [for (final e in weights.entries) (e.key ~/ n, e.key % n, e.value)];
  final label = leiden(n, pairs);
  _foldSmall(label, adjacency, settings.minTopicSize);

  // contiguous ids, biggest first; nodes alone have none (-1)
  final members = <int, List<int>>{};
  for (var i = 0; i < n; i++) {
    members.putIfAbsent(label[i], () => []).add(i);
  }
  final order = members.entries.where((e) => e.value.length >= math.max(2, settings.minTopicSize)).toList()
    ..sort((x, y) {
      final c = y.value.length.compareTo(x.value.length);
      return c != 0 ? c : x.key.compareTo(y.key);
    });
  final clusterOf = <int, int>{for (var c = 0; c < order.length; c++) order[c].key: c};
  for (var i = 0; i < n; i++) {
    nodes[i].cluster = clusterOf[label[i]] ?? -1;
  }
  final names = _nameTopics(inputs, nodes, [for (final o in order) o.value], pairs);
  final themes = themesOf([for (var i = 0; i < n; i++) nodes[i].cluster], order.length, pairs);
  final clusters = [for (var c = 0; c < order.length; c++) GraphCluster(c, names[c], order[c].value.length, theme: themes[c])];

  // ---- sizes: the more a node is joined, the bigger
  final degree = List<int>.filled(n, 0);
  for (final key in weights.keys) {
    degree[key ~/ n]++;
    degree[key % n]++;
  }
  for (var i = 0; i < n; i++) {
    if (nodes[i].kind == GraphNodeKind.concept) {
      // how joined a concept is, and in how many notes it is
      final notes = {for (final p in nodes[i].places) p.noteId}.length;
      nodes[i].size = 1 + math.min(4, math.sqrt(degree[i].toDouble())) * 0.3 + math.min(3, math.sqrt(math.max(0, notes - 1))) * 0.5;
    } else {
      nodes[i].size = 1 + math.min(4, math.sqrt(degree[i].toDouble())) * 0.45;
    }
  }

  final edges = <GraphEdge>[
    for (final e in weights.entries) GraphEdge(e.key ~/ n, e.key % n, e.value, kinds[e.key]!, held[e.key] ?? const []),
  ]..sort((x, y) {
      final c = x.a.compareTo(y.a);
      return c != 0 ? c : x.b.compareTo(y.b);
    });

  // ---- hubs
  if (settings.topicHubs) {
    for (var c = 0; c < clusters.length; c++) {
      if (clusters[c].size < 3) continue;
      final hub = nodes.length;
      nodes.add(GraphNode(id: 'topic:$c', kind: GraphNodeKind.topic, label: clusters[c].label, cluster: c, size: 2 + math.min(3, math.log(clusters[c].size) * 0.7)));
      for (final m in order[c].value) {
        edges.add(GraphEdge(hub, m, 0.6, GraphEdgeKind.member));
      }
    }
  }
  if (settings.noteHubs) {
    final hubOf = <String, int>{};
    final firstCount = nodes.length;
    for (var i = 0; i < firstCount; i++) {
      final note = nodes[i].noteId;
      if (note == null || nodes[i].kind != GraphNodeKind.fact) continue;
      final hub = hubOf.putIfAbsent(note, () {
        nodes.add(GraphNode(id: 'note:$note', kind: GraphNodeKind.note, label: '', noteId: note, cluster: nodes[i].cluster, size: 1.8));
        return nodes.length - 1;
      });
      edges.add(GraphEdge(hub, i, 0.5, GraphEdgeKind.source));
    }
  }
  return KnowledgeGraph(mode: mode, builtAt: now ?? DateTime.now(), nodes: nodes, edges: edges, clusters: clusters, embedder: embedder);
}

/// Calls [offer] for every pair of inputs with vectors whose cosine (the dot product: vectors have length 1) is at least [minSimilarity],
/// in both directions. The same pairs as a loop over all pairs, but the vectors are copied into one array (zero-padded, which leaves a
/// dot product of vectors of different length as it was) and compared tile by tile, so that a tile stays in the cache and the inner
/// loop has no checks and runs four sums at a time.
void _nearest(List<GraphInput> inputs, double minSimilarity, void Function(int from, int to, double s) offer) {
  final n = inputs.length;
  var width = 0;
  for (final i in inputs) {
    final v = i.vector;
    if (v != null && v.length > width) width = v.length;
  }
  if (width == 0) return;
  width = (width + 3) & ~3;
  // (the nodes that have a vector, in order; `at` maps back to the input)
  final at = <int>[for (var i = 0; i < n; i++) if (inputs[i].vector != null) i];
  final m = at.length;
  final matrix = Float32List(m * width);
  for (var r = 0; r < m; r++) {
    matrix.setRange(r * width, r * width + inputs[at[r]].vector!.length, inputs[at[r]].vector!);
  }
  // a tile of rows is read for every row of another tile: both together should fit in the cache (about 256 KB)
  final tile = math.max(8, math.min(128, 131072 ~/ (width * 4)));
  // four numbers at a time (the browser build emulates these and is slower with them than without)
  final lanes = _web ? null : matrix.buffer.asFloat32x4List(matrix.offsetInBytes, m * width ~/ 4);
  final quads = width ~/ 4;
  for (var ib = 0; ib < m; ib += tile) {
    final iEnd = math.min(m, ib + tile);
    for (var jb = ib; jb < m; jb += tile) {
      final jEnd = math.min(m, jb + tile);
      for (var i = ib; i < iEnd; i++) {
        final bi = i * width;
        for (var j = math.max(jb, i + 1); j < jEnd; j++) {
          final bj = j * width;
          double s;
          if (lanes != null) {
            final qi = i * quads, qj = j * quads;
            var acc = Float32x4.zero();
            for (var d = 0; d < quads; d++) {
              acc += lanes[qi + d] * lanes[qj + d];
            }
            s = acc.x + acc.y + acc.z + acc.w;
          } else {
            var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0;
            for (var d = 0; d < width; d += 4) {
              s0 += matrix[bi + d] * matrix[bj + d];
              s1 += matrix[bi + d + 1] * matrix[bj + d + 1];
              s2 += matrix[bi + d + 2] * matrix[bj + d + 2];
              s3 += matrix[bi + d + 3] * matrix[bj + d + 3];
            }
            s = (s0 + s1) + (s2 + s3);
          }
          if (s < minSimilarity) continue;
          offer(at[i], at[j], s);
          offer(at[j], at[i], s);
        }
      }
    }
  }
}

/// Topics with fewer than [minSize] nodes join the topic their edges lead to most.
void _foldSmall(List<int> label, List<List<(int, double)>> adjacency, int minSize) {
  if (minSize <= 1) return;
  final size = <int, int>{};
  for (final l in label) {
    size[l] = (size[l] ?? 0) + 1;
  }
  for (var i = 0; i < label.length; i++) {
    if ((size[label[i]] ?? 0) >= minSize) continue;
    final votes = <int, double>{};
    for (final (j, w) in adjacency[i]) {
      if ((size[label[j]] ?? 0) >= minSize) votes[label[j]] = (votes[label[j]] ?? 0) + w;
    }
    if (votes.isEmpty) continue;
    final best = (votes.entries.toList()..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key))).first.key;
    size[label[i]] = size[label[i]]! - 1;
    label[i] = best;
    size[best] = size[best]! + 1;
  }
}

/// A name for each topic without a model, [members] being the nodes of each, biggest topic first. A topic whose facts mostly share a
/// parent concept (their titles read "Concept: mechanism") is named by it; another by the title of its most central member. No two
/// topics get the same name: the later (smaller) one goes on to its next choice, down to its telling words and its number.
List<String> _nameTopics(List<GraphInput> inputs, List<GraphNode> nodes, List<List<int>> members, List<(int, int, double)> edges) {
  // how strongly each node is joined to the others of its own topic
  final central = List<double>.filled(inputs.length, 0);
  for (final (a, b, w) in edges) {
    if (nodes[a].cluster < 0 || nodes[a].cluster != nodes[b].cluster) continue;
    central[a] += w;
    central[b] += w;
  }
  List<String>? words;
  final taken = <String>{};
  final names = <String>[];
  for (var c = 0; c < members.length; c++) {
    final byCentrality = [...members[c]]..sort((a, b) {
        final s = central[b].compareTo(central[a]);
        return s != 0 ? s : a.compareTo(b);
      });
    final parent = _sharedParent(inputs, members[c]);
    String? name;
    for (final candidate in [?parent, for (final i in byCentrality) if (!inputs[i].nameless) inputs[i].label.trim()]) {
      if (candidate.isEmpty || taken.contains(candidate.toLowerCase())) continue;
      name = candidate;
      break;
    }
    if (name == null) {
      final telling = (words ??= _tellingWords(inputs, nodes, members.length))[c];
      name = telling.isEmpty || taken.contains(telling.toLowerCase()) ? '#${c + 1}' : telling;
    }
    taken.add(name.toLowerCase());
    names.add(name);
  }
  return names;
}

/// The parent concept that at least half of the [members] (and at least two) have, as it is most often written; else null. Only
/// facts have one: a note's title with a colon in it is just a title.
String? _sharedParent(List<GraphInput> inputs, List<int> members) {
  final spellings = <String, Map<String, int>>{};
  for (final i in members) {
    if (inputs[i].kind != GraphNodeKind.fact) continue;
    final colon = inputs[i].label.indexOf(':');
    if (colon < 0) continue;
    final parent = inputs[i].label.substring(0, colon).trim();
    if (parent.isEmpty) continue;
    final written = spellings.putIfAbsent(parent.toLowerCase(), () => {});
    written[parent] = (written[parent] ?? 0) + 1;
  }
  String? best;
  var most = 1;
  for (final written in spellings.values) {
    final count = written.values.fold(0, (a, b) => a + b);
    if (count <= most || count * 2 < members.length) continue;
    most = count;
    best = written.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }
  return best;
}

/// The three most telling words of each topic (frequent in it, rare in the others), or nothing where there are none.
List<String> _tellingWords(List<GraphInput> inputs, List<GraphNode> nodes, int count) {
  final tf = List<Map<String, double>>.generate(count, (_) => {});
  for (var i = 0; i < inputs.length; i++) {
    final c = nodes[i].cluster;
    if (c < 0) continue;
    for (final w in inputs[i].keywords.expand(telltaleWords)) {
      tf[c][w] = (tf[c][w] ?? 0) + 2;
    }
    for (final w in telltaleWords(inputs[i].label)) {
      tf[c][w] = (tf[c][w] ?? 0) + 1.5;
    }
    for (final w in telltaleWords(inputs[i].detail)) {
      tf[c][w] = (tf[c][w] ?? 0) + 0.3;
    }
  }
  final df = <String, int>{};
  for (final t in tf) {
    for (final w in t.keys) {
      df[w] = (df[w] ?? 0) + 1;
    }
  }
  return [
    for (var c = 0; c < count; c++)
      (() {
        final scored = [for (final e in tf[c].entries) (e.key, e.value * math.log(1 + count / df[e.key]!))]..sort((a, b) {
            final s = b.$2.compareTo(a.$2);
            return s != 0 ? s : a.$1.compareTo(b.$1);
          });
        return scored.take(3).map((e) => e.$1).join(', ');
      })(),
  ];
}
