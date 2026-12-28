import '../data/concept_repository.dart';
import '../data/learning_repository.dart';
import 'concept_model.dart';
import 'graph_edits.dart';
import 'graph_model.dart';

/// What one editing call changed, so that it can be taken back with [GraphEditStore.undo].
class GraphChange {
  final String uid;

  /// Each row as it was before (null: there was none).
  final Map<String, LearningItem?> before;

  /// The kept answers about concept names that were written, with what was there before (null: nothing).
  final List<(ConceptAnswer, bool?)> answers;

  /// The taken-out relations that were written, with whether they were taken out before.
  final List<(ConceptWrong, bool)> wrong;

  const GraphChange(this.uid, this.before, [this.answers = const [], this.wrong = const []]);

  bool get isEmpty => before.isEmpty && answers.isEmpty && wrong.isEmpty;
}

/// Writes the edits of graphs (see graph_edits.dart). Every call takes the graph as it was made ([GraphDoc]), names nodes by their id
/// in the shown graph and topics by their key ([GraphEditResult.topicKeys]), and answers what it changed. Reading writes nothing; the
/// anchors of edits made before are brought up to date by the next edit.
class GraphEditStore {
  final LearningRepository learning;

  /// Where a merge of two concepts by hand is told, so that they are one in every graph of concepts made later, and a line taken out
  /// between two, so that what it stated stays out.
  final ConceptRepository? concepts;

  GraphEditStore(this.learning, [this.concepts]);

  Future<List<LearningItem>> rows(String uid) => learning.list(LearningRepository.graphGroup(uid));

  /// The graph of [doc] with its edits.
  Future<GraphEditResult> load(GraphDoc doc) async => applyGraphEdits(doc.raw, await rows(doc.uid));

  /// Forgets every edit of the graph [uid].
  Future<void> removeAll(String uid) => learning.removeGroup(LearningRepository.graphGroup(uid));

  // ---- nodes

  /// Adds a node of the person's own; the answer holds its id.
  Future<({String id, GraphChange change})> addNode(GraphDoc doc, {required String title, String detail = '', String? noteId, int? page, String? tag, String? topic, double? x, double? y}) async {
    final id = 'u:${LearningRepository.newId()}';
    final change = await _edit(doc, (s) async {
      await s.write(id, 'gnode', {'title': capText(title, graphEditTitleCap), 'detail': capText(detail, graphEditTextCap), 'note': ?noteId, 'page': ?page, 'tag': ?tag, 'topic': ?(topic == null ? null : s.topicRef(topic)), 'x': ?x, 'y': ?y});
    });
    return (id: id, change: change);
  }

  /// Renames a node or changes its text (a null leaves it; the made title or text again takes the change away).
  Future<GraphChange> editNode(GraphDoc doc, String nodeId, {String? title, String? detail}) => _edit(doc, (s) async {
        final made = s.madeNode(nodeId);
        final t = title == null ? null : capText(title, graphEditTitleCap), d = detail == null ? null : capText(detail, graphEditTextCap);
        await s.patch(nodeId, {
          if (t != null) 'title': made != null && t == made.label ? null : t,
          if (d != null) 'detail': made != null && d == made.detail ? null : d,
        });
      });

  /// Takes a node out of the picture (a made one is hidden, see [GraphEditResult.hidden]).
  Future<GraphChange> deleteNode(GraphDoc doc, String nodeId) => _edit(doc, (s) async {
        s.requireNode(nodeId);
        if (s.isOwn(nodeId)) {
          await s.forgetOwn(nodeId);
        } else {
          await s.patch(nodeId, {'del': true});
        }
      });

  /// Merges [fromId] into [intoId]: it goes, and its links lead to [intoId].
  Future<GraphChange> merge(GraphDoc doc, String fromId, String intoId) => _edit(doc, (s) async {
        if (fromId == intoId) throw ArgumentError.value(intoId, 'intoId', 'is the node itself');
        s.requireNode(intoId);
        await s.patch(fromId, {'into': s.anchorOf(intoId)});
        final same = s.sameConcept(fromId, intoId);
        if (same != null) await s.answer(same, true);
      });

  Future<GraphChange> link(GraphDoc doc, String a, String b) => _edit(doc, (s) async {
        if (a == b) throw ArgumentError.value(b, 'b', 'is the node itself');
        s.requireNode(a);
        s.requireNode(b);
        final off = s.edgeRows(a, b).where((r) => r.data['off'] == true).toList();
        if (off.isNotEmpty) await s.takeBack(a, b);
        for (final r in off) {
          await s.drop(r.id);
        }
        await s.reload();
        if (!s.joined(a, b)) await s.edge(a, b, false);
      });

  Future<GraphChange> unlink(GraphDoc doc, String a, String b) => _edit(doc, (s) async {
        s.requireNode(a);
        s.requireNode(b);
        for (final w in s.stated(a, b)) {
          await s.takenOut(w, true);
        }
        for (final r in s.edgeRows(a, b)) {
          await s.drop(r.id);
        }
        // (a made line, also one that came here through a merge, stays away only with a row that says so)
        await s.reload();
        if (s.joined(a, b)) await s.edge(a, b, true);
      });

  /// Moves a node to the topic [topic] (null: into none).
  Future<GraphChange> moveToTopic(GraphDoc doc, String nodeId, String? topic) => _edit(doc, (s) async {
        s.requireNode(nodeId);
        final made = s.madeNode(nodeId);
        final base = made == null || made.cluster < 0 ? null : 'r${made.cluster}';
        // (an own node is in none without a word said; a made one is back where it was made when the word is taken away)
        final ref = topic == base ? null : (topic == null ? const {'t': 'none'} : s.topicRef(topic));
        await s.patch(nodeId, {'topic': ref});
      });

  /// Puts a node, or the hub of a topic, at a place, and pins it there (so that making the picture again leaves it where it is).
  Future<GraphChange> moveNode(GraphDoc doc, String nodeId, double x, double y, {bool pin = true}) {
    double round(double v) => (v * 100).roundToDouble() / 100;
    return _place(doc, nodeId, {'x': round(x), 'y': round(y), if (pin) 'pin': true});
  }

  /// Pins a node, or the hub of a topic, where it is shown now ([x], [y]).
  Future<GraphChange> pinNode(GraphDoc doc, String nodeId, double x, double y) => moveNode(doc, nodeId, x, y);

  /// Lets a pinned node go: it stays where it was put, but making the picture again lays it out like the others.
  Future<GraphChange> unpinNode(GraphDoc doc, String nodeId) => _place(doc, nodeId, const {'pin': null});

  /// Lets a node, or the hub of a topic, go back to the place the layout gave it.
  Future<GraphChange> resetPosition(GraphDoc doc, String nodeId) => _place(doc, nodeId, const {'x': null, 'y': null, 'pin': null});

  Future<GraphChange> _place(GraphDoc doc, String nodeId, Map<String, Object?> at) => _edit(doc, (s) async {
        final hub = s.topicOfHub(nodeId);
        if (hub != null) {
          await s.patchTopic(hub, at);
        } else {
          await s.patch(nodeId, at);
        }
      });

  // ---- topics

  /// Adds a topic of the person's own; the answer holds its key.
  Future<({String key, GraphChange change})> addTopic(GraphDoc doc, String name) async {
    final key = 'u:${LearningRepository.newId()}';
    final change = await _edit(doc, (s) => s.write(key, 'gtopic', {'name': capText(name.trim(), graphEditTitleCap), 'at': DateTime.now().millisecondsSinceEpoch}));
    return (key: key, change: change);
  }

  Future<GraphChange> renameTopic(GraphDoc doc, String topic, String name) => _edit(doc, (s) async {
        final clean = capText(name.trim(), graphEditTitleCap);
        if (clean.isEmpty) return;
        s.requireTopic(topic);
        await s.patchTopic(topic, {'name': s.isOwnTopic(topic) || clean != s.madeTopic(topic).label ? clean : null});
      });

  /// Merges the topic [from] into [into]: its nodes are in [into] then.
  Future<GraphChange> mergeTopics(GraphDoc doc, String from, String into) => _edit(doc, (s) async {
        if (from == into) throw ArgumentError.value(into, 'into', 'is the topic itself');
        await s.patchTopic(from, {'into': s.topicRef(into)});
      });

  /// Deletes a topic; its nodes are in none then.
  Future<GraphChange> deleteTopic(GraphDoc doc, String topic) => _edit(doc, (s) async {
        s.requireTopic(topic);
        if (s.isOwnTopic(topic)) {
          await s.drop(topic);
        } else {
          await s.patchTopic(topic, {'del': true});
        }
      });

  // ---- taking back

  /// Brings back what a [HiddenEdit] names: a deleted or merged node or topic, or a link taken away.
  Future<GraphChange> restore(GraphDoc doc, String rowId) => _edit(doc, (s) async {
        final r = s.row(rowId);
        if (r == null) return;
        if (r.kind == 'gedge') {
          final a = s.result.nodeOfAnchor[anchorKey(r.data['a'])], b = s.result.nodeOfAnchor[anchorKey(r.data['b'])];
          if (a != null && b != null) await s.takeBack(s.endOf(a), s.endOf(b));
          await s.drop(rowId);
        } else {
          // (two concepts that are taken apart again are not kept as one)
          final same = s.keptAsSame(r.data['a'], r.data['into']);
          await s.writeOrDrop(r.id, r.kind, {...r.data}..removeWhere((k, _) => k == 'del' || k == 'into'));
          if (same != null) await s.answer(same, null);
        }
      });

  /// Takes a change back. The answer takes this back again (redo).
  Future<GraphChange> undo(GraphDoc doc, GraphChange change) => _edit(doc, refresh: false, (s) async {
        if (change.uid != doc.uid) throw ArgumentError.value(change.uid, 'change', 'is of another graph');
        for (final e in change.before.entries) {
          final was = e.value;
          if (was == null) {
            await s.drop(e.key);
          } else {
            await s.write(e.key, was.kind, was.data);
          }
        }
        for (final (answer, was) in change.answers) {
          await s.answer(answer, was);
        }
        for (final (relation, was) in change.wrong) {
          await s.takenOut(relation, was);
        }
      });

  // ---- edits that no longer fit

  /// Attaches the edits of a lost node to the node [nodeId].
  Future<GraphChange> attach(GraphDoc doc, UnmatchedEdit lost, String nodeId) => _edit(doc, (s) async {
        if (lost.isTopic) throw ArgumentError.value(lost.key, 'lost', 'is a topic');
        s.requireNode(nodeId);
        await s.repoint(lost, s.anchorOf(nodeId));
      });

  /// Attaches the edits of a lost topic to the topic [topic].
  Future<GraphChange> attachTopic(GraphDoc doc, UnmatchedEdit lost, String topic) => _edit(doc, (s) async {
        if (!lost.isTopic) throw ArgumentError.value(lost.key, 'lost', 'is not a topic');
        await s.repoint(lost, s.topicRef(topic));
      });

  /// Makes the lost node or topic one of the person's own, with what the edits gave it. The answer holds its id or key.
  Future<({String id, GraphChange change})> keepAsOwn(GraphDoc doc, UnmatchedEdit lost) async {
    final id = 'u:${LearningRepository.newId()}';
    final change = await _edit(doc, (s) async {
      final data = <String, Object?>{
        if (lost.isTopic) ...{
          'name': lost.newTitle ?? lost.title,
          'at': DateTime.now().millisecondsSinceEpoch,
        } else ...{
          'title': lost.newTitle ?? lost.title,
          'detail': lost.newDetail ?? lost.detail,
          if (lost.noteId?.isNotEmpty ?? false) 'note': lost.noteId,
          'page': ?lost.page,
        },
      };
      // what the changes of the lost thing itself said goes with it
      for (final r in [...s.allRows]) {
        if (r.kind == 'gedge' || s.keyOf(r.data['a'], lost.isTopic) != lost.key) continue;
        for (final k in const ['topic', 'into', 'x', 'y']) {
          if (r.data[k] != null) data[k] = r.data[k];
        }
        await s.drop(r.id);
      }
      await s.write(id, lost.isTopic ? 'gtopic' : 'gnode', data);
      await s.repoint(lost, {'t': 'own', 'id': id});
    });
    return (id: id, change: change);
  }

  /// Lets the edits of a lost node or topic go.
  Future<GraphChange> discard(GraphDoc doc, UnmatchedEdit lost) => _edit(doc, (s) async {
        bool isLost(Object? v) => s.keyOf(v, lost.isTopic) == lost.key;
        for (final r in [...s.allRows]) {
          if (r.kind == 'gedge') {
            if (isLost(r.data['a']) || isLost(r.data['b'])) await s.drop(r.id);
          } else if (isLost(r.data['a'])) {
            await s.drop(r.id);
          } else {
            final left = {...r.data}..removeWhere((k, v) => isLost(v));
            if (left.length != r.data.length) await s.writeOrDrop(r.id, r.kind, left);
          }
        }
      });

  // ----

  Future<void> _last = Future.value();

  /// Runs one editing call after the one before, first bringing the anchors of the other edits up to date.
  Future<GraphChange> _edit(GraphDoc doc, Future<void> Function(_Edit s) body, {bool refresh = true}) {
    final run = _last.then((_) async {
      final s = _Edit(learning, doc, concepts);
      await s.reload();
      if (refresh) await s.refreshAnchors();
      await body(s);
      return GraphChange(doc.uid, s.before, s.answers, s.wrong);
    });
    _last = run.then((_) {}, onError: (_) {});
    return run;
  }
}

/// The state of one editing call: the rows as they are and the graph they make.
class _Edit {
  final LearningRepository learning;
  final GraphDoc doc;
  final before = <String, LearningItem?>{};
  List<LearningItem> allRows = const [];
  late GraphEditResult result;
  final ConceptRepository? concepts;
  final answers = <(ConceptAnswer, bool?)>[];
  final wrong = <(ConceptWrong, bool)>[];

  _Edit(this.learning, this.doc, this.concepts);

  /// The answer that says the concepts of two made nodes are one; null when they are not both concepts.
  ConceptAnswer? sameConcept(String a, String b) {
    final x = madeNode(a), y = madeNode(b);
    if (x == null || y == null || x.id == y.id || x.kind != GraphNodeKind.concept || y.kind != GraphNodeKind.concept) return null;
    return ConceptAnswer(conceptNorm(x.label), x.scope, conceptNorm(y.label), y.scope, true);
  }

  /// The answer a merge of the two anchored concepts left, going by the names they had then (they may be one node by now).
  ConceptAnswer? keptAsSame(Object? a, Object? into) {
    if (a is! Map || into is! Map || a['t'] != 'concept' || into['t'] != 'concept') return null;
    final x = a['title'], y = into['title'];
    if (x is! String || y is! String) return null;
    String scope(Object? anchor) => madeNode(result.nodeOfAnchor[anchorKey(anchor)] ?? '')?.scope ?? '';
    return ConceptAnswer(conceptNorm(x), scope(a), conceptNorm(y), scope(into), true);
  }

  Future<void> answer(ConceptAnswer a, bool? same) async {
    final store = concepts;
    if (store == null) return;
    final was = await store.answerFor(a);
    if (was == same) return;
    await store.setAnswer(a, same);
    answers.add((a, was));
  }

  // ---- relations that were taken out

  /// Which node each node that was merged went into.
  Map<String, String> _merges() {
    final into = <String, String>{};
    for (final r in allRows) {
      if ((r.kind != 'gnode' && r.kind != 'gpatch') || r.data['into'] == null) continue;
      final from = r.kind == 'gnode' ? r.id : result.nodeOfAnchor[anchorKey(r.data['a'])], to = result.nodeOfAnchor[anchorKey(r.data['into'])];
      if (from != null && to != null && from != to) into[from] = to;
    }
    return into;
  }

  static String _end(Map<String, String> into, String id) {
    var at = id;
    final seen = {id};
    while (into[at] != null && seen.add(into[at]!)) {
      at = into[at]!;
    }
    return at;
  }

  /// The node of the shown graph that [id] is part of: itself, or what it was merged into.
  String endOf(String id) => _end(_merges(), id);

  /// The made concept nodes that the shown node [id] stands for.
  List<GraphNode> _partsOf(String id) {
    final into = _merges();
    return [for (final n in raw.nodes) if (n.kind == GraphNodeKind.concept && _end(into, n.id) == id) n];
  }

  /// The names a concept node goes by, as [ConceptWrong] has them.
  static Set<String> _names(GraphNode n) => {conceptNorm(splitAcronym(n.label).base), for (final p in n.places) conceptNorm(splitAcronym(p.name).base)}..remove('');

  /// What the made graph states on the line between the shown nodes [a] and [b], once for each pair of their names.
  Set<ConceptWrong> stated(String a, String b) {
    final x = {for (final n in _partsOf(a)) n.id}, y = {for (final n in _partsOf(b)) n.id};
    final out = <ConceptWrong>{};
    for (final e in raw.edges) {
      if (e.relations.isEmpty) continue;
      final one = raw.nodes[e.a], two = raw.nodes[e.b];
      if (!(x.contains(one.id) && y.contains(two.id)) && !(y.contains(one.id) && x.contains(two.id))) continue;
      for (final r in e.relations) {
        final from = r.reversed ? two : one, to = r.reversed ? one : two;
        for (final m in _names(from)) {
          for (final n in _names(to)) {
            out.add((from: m, fromScope: from.scope, kind: r.kind, to: n, toScope: to.scope));
          }
        }
      }
    }
    return out;
  }

  /// Forgets all that was taken out between the shown nodes [a] and [b], either way round. By their names and not by what the graph
  /// states: one made since the line was taken out states it no more.
  Future<void> takeBack(String a, String b) async {
    final store = concepts;
    if (store == null) return;
    Set<(String, String)> ids(String id) => {for (final n in _partsOf(id)) for (final name in _names(n)) (name, n.scope)};
    final x = ids(a), y = ids(b);
    for (final w in await store.wrong()) {
      final from = (w.from, w.fromScope), to = (w.to, w.toScope);
      if ((x.contains(from) && y.contains(to)) || (y.contains(from) && x.contains(to))) await takenOut(w, false);
    }
  }

  Future<void> takenOut(ConceptWrong w, bool out) async {
    final store = concepts;
    if (store == null) return;
    final was = await store.isWrong(w);
    if (was == out) return;
    await store.setWrong(w, out);
    wrong.add((w, was));
  }

  String get group => LearningRepository.graphGroup(doc.uid);
  KnowledgeGraph get raw => doc.raw;

  Future<void> reload() async {
    allRows = await learning.list(group);
    result = applyGraphEdits(raw, allRows);
  }

  LearningItem? row(String id) => allRows.where((r) => r.id == id).firstOrNull;

  Future<void> _remember(String id) async {
    if (!before.containsKey(id)) before[id] = await learning.get(id);
  }

  Future<void> write(String id, String kind, Map<String, Object?> data) async {
    await _remember(id);
    final made = await learning.put(group, kind, data, id: id);
    allRows = [for (final r in allRows) if (r.id != id) r, made];
  }

  Future<void> drop(String id) async {
    await _remember(id);
    await learning.remove(id);
    allRows = [for (final r in allRows) if (r.id != id) r];
  }

  /// Writes [data], or drops the row when nothing but its anchor is left of a change.
  Future<void> writeOrDrop(String id, String kind, Map<String, Object?> data) => data['a'] != null && data.length == 1 ? drop(id) : write(id, kind, data);

  // ---- nodes

  GraphNode? madeNode(String id) => raw.nodes.where((n) => n.id == id && n.kind != GraphNodeKind.topic).firstOrNull;
  bool isOwn(String id) => row(id)?.kind == 'gnode';

  void requireNode(String id) {
    if (madeNode(id) == null && !isOwn(id)) throw ArgumentError.value(id, 'nodeId', 'is not a node of the graph');
  }

  Map<String, Object?> anchorOf(String id) => isOwn(id) ? {'t': 'own', 'id': id} : anchorOfNode(madeNode(id)!);

  /// Changes some keys of a node (null takes one away).
  Future<void> patch(String nodeId, Map<String, Object?> set) async {
    requireNode(nodeId);
    if (set.isEmpty) return;
    Map<String, Object?> changed(Map<String, Object?> data) => {...data, ...set}..removeWhere((k, v) => v == null && set.containsKey(k));
    if (isOwn(nodeId)) {
      await write(nodeId, 'gnode', changed(row(nodeId)!.data));
      return;
    }
    await reload();
    // (a row whose anchor only shares the node comes after the node's own)
    int borrowed(LearningItem r) => result.sharedAnchors.contains(anchorKey(r.data['a'])) ? 1 : 0;
    final there = [for (final r in allRows) if (r.kind == 'gpatch' && result.nodeOfAnchor[anchorKey(r.data['a'])] == nodeId) r]..sort((a, b) => borrowed(a) != borrowed(b) ? borrowed(a) - borrowed(b) : b.hlc.compareTo(a.hlc));
    // (a key to change is taken from the other rows of the node, so that an older one does not show through)
    for (final r in there.skip(1)) {
      final left = {...r.data}..removeWhere((k, _) => set.containsKey(k));
      if (left.length != r.data.length) await writeOrDrop(r.id, r.kind, left);
    }
    final anchor = anchorOfNode(madeNode(nodeId)!);
    if (there.isNotEmpty) {
      await writeOrDrop(there.first.id, 'gpatch', changed(there.first.data));
    } else {
      final data = changed({'a': anchor});
      if (data.length > 1) await write(_freeId('${doc.uid}:p:${graphHash(anchorKey(anchor)!)}'), 'gpatch', data);
    }
  }

  /// [wanted], unless a row that means something else has it.
  String _freeId(String wanted) => row(wanted) == null ? wanted : '$wanted:${LearningRepository.newId()}';

  /// Takes a node of the person's own away, with what names it.
  Future<void> forgetOwn(String id) async {
    for (final r in [...allRows]) {
      if (r.id == id) continue;
      if (r.kind == 'gedge' && (anchorKey(r.data['a']) == id || anchorKey(r.data['b']) == id)) {
        await drop(r.id);
      } else if (anchorKey(r.data['into']) == id) {
        await writeOrDrop(r.id, r.kind, {...r.data}..remove('into'));
      }
    }
    await drop(id);
  }

  // ---- links

  /// The rows about the line between two nodes.
  List<LearningItem> edgeRows(String a, String b) => [
        for (final r in allRows)
          if (r.kind == 'gedge')
            if ((result.nodeOfAnchor[anchorKey(r.data['a'])], result.nodeOfAnchor[anchorKey(r.data['b'])]) case final ends when ends == (a, b) || ends == (b, a)) r,
      ];

  /// Whether the shown graph joins [a] and [b].
  bool joined(String a, String b) {
    final g = result.graph;
    return g.edges.any((e) => (g.nodes[e.a].id == a && g.nodes[e.b].id == b) || (g.nodes[e.a].id == b && g.nodes[e.b].id == a));
  }

  Future<void> edge(String a, String b, bool off) async {
    final from = anchorOf(a), to = anchorOf(b);
    final keys = [anchorKey(from)!, anchorKey(to)!]..sort();
    await write(_freeId('${doc.uid}:e:${graphHash(keys.join('\n'))}'), 'gedge', {'a': from, 'b': to, 'off': off});
  }

  // ---- topics

  bool isOwnTopic(String key) => row(key)?.kind == 'gtopic' && row(key)!.data['a'] == null;

  void requireTopic(String key) {
    if (!result.topicKeys.contains(key) && !isOwnTopic(key)) throw ArgumentError.value(key, 'topic', 'is not a topic of the graph');
  }

  GraphCluster madeTopic(String key) => raw.clusters[int.parse(key.substring(1))];

  Map<String, Object?> topicRef(String key) {
    requireTopic(key);
    return isOwnTopic(key) ? {'t': 'own', 'id': key} : topicRefOf(raw, int.parse(key.substring(1)));
  }

  /// The topic whose hub the node [id] is.
  String? topicOfHub(String id) {
    final hub = result.graph.nodes.where((n) => n.id == id && n.kind == GraphNodeKind.topic).firstOrNull;
    return hub == null || hub.cluster < 0 ? null : result.topicKeys[hub.cluster];
  }

  Future<void> patchTopic(String key, Map<String, Object?> set) async {
    requireTopic(key);
    Map<String, Object?> changed(Map<String, Object?> data) => {...data, ...set}..removeWhere((k, v) => v == null && set.containsKey(k));
    if (isOwnTopic(key)) {
      await write(key, 'gtopic', changed(row(key)!.data));
      return;
    }
    await reload();
    final there = [for (final r in allRows) if (r.kind == 'gtopic' && r.data['a'] != null && result.topicOfRef[topicRefKey(r.data['a'])] == key) r]..sort((a, b) => b.hlc.compareTo(a.hlc));
    if (there.isNotEmpty) {
      await writeOrDrop(there.first.id, 'gtopic', changed(there.first.data));
    } else {
      final ref = topicRef(key);
      final data = changed({'a': ref});
      if (data.length > 1) await write(_freeId('${doc.uid}:t:${graphHash('${topicRefKey(ref)}|${ref['label']}')}'), 'gtopic', data);
    }
  }

  // ---- anchors

  /// What [value] (an anchor or topic reference) is told apart by, to find the lost one.
  String? keyOf(Object? value, bool topic) {
    if (!topic) return anchorKey(value);
    final ref = topicRefKey(value);
    return ref == null ? null : 't|$ref';
  }

  /// Puts [to] wherever the lost anchor or reference is named.
  Future<void> repoint(UnmatchedEdit lost, Map<String, Object?> to) async {
    for (final r in [...allRows]) {
      if (!r.data.values.any((v) => keyOf(v, lost.isTopic) == lost.key)) continue;
      final data = {for (final e in r.data.entries) e.key: keyOf(e.value, lost.isTopic) == lost.key ? to : e.value};
      if (r.kind == 'gedge' && anchorKey(data['a']) == anchorKey(data['b'])) {
        await drop(r.id);
      } else {
        await write(r.id, r.kind, data);
      }
    }
    await reload();
  }

  /// Brings anchors and references that were matched up to the graph as it is now (made again, ids and words may have changed).
  Future<void> refreshAnchors() async {
    final made = {for (final n in raw.nodes) if (n.kind != GraphNodeKind.topic) n.id: n};
    final refs = <String, Map<String, Object?>>{};
    Object? fresh(Object? v) {
      if (v is! Map) return v;
      if (v['t'] == 'topic') {
        final key = result.topicOfRef[topicRefKey(v)];
        if (key == null) return v;
        final now = refs[key] ??= topicRefOf(raw, int.parse(key.substring(1)));
        return topicRefKey(now) == topicRefKey(v) ? v : now;
      }
      final n = made[result.nodeOfAnchor[anchorKey(v)]];
      // (an anchor that shares a node keeps saying what it said, or a merge would turn into a merge with itself)
      if (n == null || result.sharedAnchors.contains(anchorKey(v))) return v;
      final now = anchorOfNode(n);
      // (the words of a node are what finds it again, the id is a hint: both are kept fresh)
      return anchorKey(now) == anchorKey(v) && now['id'] == v['id'] ? v : now;
    }

    var any = false;
    for (final r in [...allRows]) {
      final data = {for (final e in r.data.entries) e.key: const {'a', 'b', 'into', 'topic'}.contains(e.key) ? fresh(e.value) : e.value};
      if (r.data.keys.every((k) => identical(r.data[k], data[k]))) continue;
      await write(r.id, r.kind, data);
      any = true;
    }
    if (any) await reload();
  }
}
