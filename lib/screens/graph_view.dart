import '../util/user_message.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'dart:async';
import 'dart:math' as math;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;

import '../ai/text_provider.dart';
import '../export/file_dialogs.dart';
import '../graph/graph_diff.dart';
import '../graph/graph_export.dart';
import '../graph/concept_extractor.dart' show noConceptWriterMessage;
import '../graph/fact_extractor.dart' show noFactWriterMessage;
import '../graph/graph_changes.dart';
import '../graph/graph_filter.dart';
import '../graph/graph_model.dart';
import '../graph/graph_overview.dart';
import '../graph/join_reason.dart';
import '../graph/graph_service.dart';
import '../graph/graph_skeleton.dart';
import '../graph/prerequisites.dart';
import 'graph_relations.dart';
import '../data/card_repository.dart';
import '../review/mastery.dart';
import '../review/mastery_repository.dart';
import '../review/mastery_service.dart';
import '../review/study_planner.dart';
import '../review/topic_places.dart';
import '../data/knowledge_repository.dart' show GraphVersion, SavedGraph;
import '../l10n/language.dart';
import '../l10n/text.dart';
import '../graph/study.dart';
import 'graph_editor.dart';
import 'graph_painter.dart';
import 'graph_study.dart';
import 'mastery_widgets.dart';
import 'review_view.dart';
import '../style/motion.dart';
import '../style/paper_tokens.dart';
import '../style/platform_dialog.dart';

export 'graph_painter.dart' show GraphSpatialGrid;

part 'graph_concept_panel.dart';
part 'graph_library.dart';
part 'graph_side_panel.dart';
part 'graph_update.dart';

/// Where the graph is asked to look: a part of a plan (set by the plans' "Show in graph"), or one topic ([GraphFocus.topic], set by the
/// hub's "Show in graph"). The graph takes it once: for a part it turns the "What I know" lens to that plan and chooses the part's weakest
/// topic; for a topic it turns the lens on (today) and chooses that topic.
class GraphFocus {
  final String planId, unitId;

  /// The graph that covers the part (null: any graph that does); for a topic, the graph it is in.
  final int? graphId;

  /// The topic (graph cluster) to choose; null: a part of a plan.
  final int? cluster;

  const GraphFocus(this.planId, this.unitId, {this.graphId, this.cluster});

  /// Topic [cluster] of graph [graphId].
  const GraphFocus.topic(int this.graphId, int this.cluster) : planId = '', unitId = '';
}

/// The graphs of the notes or of the facts in them, each kept as a tab, so that one can switch between them without making them again.
/// Making one is up to the person ("Generate graph", "New graph"), because it takes a while.
class GraphView extends StatefulWidget {
  final GraphService service;

  /// Opens a note at a page (zero-based; null: where it was left).
  final void Function(String noteId, int? page) onOpen;

  /// Like [onOpen], and with [quote] (the text of a block of handwriting on [page]) that writing is outlined; null: [onOpen] is used.
  final void Function(String noteId, int? page, {String? quote})? onOpenCited;

  /// Keeps study cards for spaced repetition; null: not offered.
  final CardRepository? cards;

  /// Where graded quiz answers are kept as evidence of what is known (null: not kept).
  final MasteryRepository? mastery;

  /// A view that shows one graph of its own (a tab of the work area): [graphId] is the kept graph it holds (null: it has none yet and
  /// offers to make one), and what would bring another graph to the front is handed to [onOpenGraph] instead, which gives it a tab.
  /// Not pinned, the view has the tabs of all kept graphs itself.
  final bool pinned;
  final int? graphId;
  final void Function(int graphId)? onOpenGraph;

  /// Asks the assistant about a topic (its name); null: no Ask button (the assistant is off).
  final void Function(String topic)? onAsk;

  /// What is known of the places in the notes: the "What I know" lens and what the topics' panel says come from it (null: not offered).
  final MasteryService? masteryService;

  /// The plans for exams: the lens can show a plan's exam day, and a topic says which plan parts it is in (null: no plans).
  final StudyPlanner? planner;

  /// A part of a plan to show (see [GraphFocus]); the graph clears it once it has taken it.
  final ValueNotifier<GraphFocus?>? focus;

  /// Tells what time it is (tests move it); null: the clock.
  final DateTime Function()? clock;

  const GraphView({super.key, required this.service, required this.onOpen, this.onOpenCited, this.cards, this.mastery, this.pinned = false, this.graphId, this.onOpenGraph, this.onAsk, this.masteryService, this.planner, this.focus, this.clock});

  @override
  State<GraphView> createState() => _GraphViewState();
}

/// Asks for a new name of a graph (the controller lives as long as the dialog, which is longer than the pop that closes it).
class _RenameDialog extends StatefulWidget {
  final String name;
  const _RenameDialog(this.name);

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _field = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PlatformAlertDialog(
    title: Text(tr('Rename the graph')),
    content: TextField(
      key: const ValueKey('graph-rename-field'),
      controller: _field,
      autofocus: true,
      onSubmitted: (v) => Navigator.pop(context, v),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Cancel')),
      ),
      FilledButton(
        key: const ValueKey('graph-rename-go'),
        onPressed: () => Navigator.pop(context, _field.text),
        child: Text(tr('Rename')),
      ),
    ],
  );
}

class _GraphViewState extends State<GraphView> with SingleTickerProviderStateMixin {
  /// The pictures of the tabs that were opened (null: the kept graph could not be read), by id.
  final Map<int, KnowledgeGraph?> _graphs = {};
  bool _loading = true;
  KnowledgeGraph? _seenMade;

  int _seenFinished = 0;

  /// What changed in the notes of a graph (see `graph_update.dart`), the graph that was last asked about and how often it was asked,
  /// whether this view is in sight, and the graph being updated from here.
  (int, GraphChanges)? _changes;
  int? _askedFor, _updating;
  int _looked = 0;
  bool _seen = false;
  late final AppLifecycleListener _lifecycle;
  bool get _generating => widget.service.runningMode != null;
  String get _what => widget.service.what;
  double? get _done => widget.service.done;
  String? get _problem => widget.service.problem;

  bool _noteHubs = false;

  /// The "What I know" lens: topics coloured by recall, today or on the exam day of the plan chosen ([_lensPlan], a plan's id).
  bool _lens = false;
  String? _lensPlan;

  /// What the lens colours were worked out from (kept until one of them changes), and the colours and the dimmed topics.
  Object? _tintFor;
  ({Map<int, Color> tint, Set<int> faded, Map<int, Mastery> marks})? _tint;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  final _search = TextEditingController();
  int? _selected;
  int? _topic;

  /// Editing by hand (see graph_editor.dart).
  late final _editor = GraphEditor(widget.service, reread: _read);
  final _controller = TransformationController();
  Size? _fittedFor;
  final Map<String, TextPainter> _labelCache = {};

  /// What the graph in front is compared with (and what differs), or null. Belongs to the graph [graphId] as it was when it was set.
  ({String name, GraphDiff diff, int graphId, KnowledgeGraph now})? _compare;
  ({String name, GraphDiff diff, int graphId, KnowledgeGraph now})? get _activeCompare => _compare != null && _compare!.graphId == _id ? _compare : null;

  /// What the graph is narrowed to; starts again with another graph.
  GraphFilter _filter = const GraphFilter();
  Map<String, String> _noteTitles = {};
  KnowledgeGraph? _filteredOf;
  GraphFilter? _filteredBy;
  FilteredGraph _filtered = const FilteredGraph(null, []);

  /// The graph through the filter (kept until either changes).
  FilteredGraph _through(KnowledgeGraph g) {
    if (!identical(_filteredOf, g) || _filteredBy != _filter) {
      _filteredOf = g;
      _filteredBy = _filter;
      _filtered = _filter.apply(g);
    }
    return _filtered;
  }

  /// The picture of the nodes indexed for O(1) hit-testing (made again when the graph, its node count or drags change).
  KnowledgeGraph? _gridOf;
  int _gridNodes = -1;
  int _gridMoves = -1;
  GraphSpatialGrid? _grid;

  GraphSpatialGrid _gridFor(KnowledgeGraph g) {
    final moves = _editor.moves;
    if (!identical(_gridOf, g) || _gridNodes != g.nodes.length || _gridMoves != moves || _grid == null) {
      _gridOf = g;
      _gridNodes = g.nodes.length;
      _gridMoves = moves;
      _grid = GraphSpatialGrid(g);
    }
    return _grid!;
  }

  /// What the canvas was last laid out with, to move the picture to a node.
  Size _viewport = Size.zero;
  Offset _origin = Offset.zero;
  int? _originOf;

  // ---- the overview of a big graph (see graph_overview.dart)

  /// The overview of the picture in front (null: it opens on its nodes), what it was laid out for, and the scale that shows all of it.
  GraphOverview? _overview, _laidOut;
  Object? _laidOutFor;
  double _fitScale = 1;

  /// Whether the nodes are shown of a graph that has an overview, and the scale they were opened at.
  bool _opened = false;
  double _openedAt = 0;

  /// A topic to move to once the picture is laid out, and the graph the view state belongs to.
  int? _pendingTopic;
  int? _viewOf;

  GraphOverview? _overviewOf(KnowledgeGraph g, Size view) {
    if (_editor.editing || view.isEmpty) return null;
    final f = _through(g);
    final key = (g, f, view, _editor.moves);
    if (_laidOutFor == key) return _laidOut;
    _laidOutFor = key;
    if (!hasOverview(g, f)) return _laidOut = null;
    var left = double.infinity, top = double.infinity, right = -double.infinity, bottom = -double.infinity;
    for (var i = 0; i < g.nodes.length; i++) {
      if (!f.shows(i)) continue;
      final n = g.nodes[i];
      left = math.min(left, n.x);
      right = math.max(right, n.x);
      top = math.min(top, n.y);
      bottom = math.max(bottom, n.y);
    }
    final pixel = math.max(0.5, math.max((right - left) / view.width, (bottom - top) / view.height));
    var o = buildOverview(g, f, pixel: pixel, width: view.width, height: view.height);
    // (bubbles that had to move apart take more room than the nodes did: sized once more for what is then in view)
    final wider = math.max((o.right - o.left) / view.width, (o.bottom - o.top) / view.height);
    if (wider > pixel) o = buildOverview(g, f, pixel: wider, width: view.width, height: view.height);
    return _laidOut = o;
  }

  /// Zooming far enough into the overview shows the nodes, and far enough out brings it back (two scales, so that it does not flicker).
  void _scaled() {
    if (_setting || _overview == null || _trail.isNotEmpty) return;
    final scale = _controller.value.entry(0, 0);
    if (!_opened && scale > _fitScale * 2) {
      setState(() {
        _opened = true;
        _openedAt = _fitScale * 2;
      });
    } else if (_opened && scale < math.min(_fitScale * 1.5, _openedAt * 0.75)) {
      setState(() => _opened = false);
    }
  }

  /// The view moved to the nodes of topic [cluster], with them standing out.
  void _openTopic(KnowledgeGraph g, int cluster) {
    final f = _through(g);
    final to = _over(g, [for (var i = 0; i < g.nodes.length; i++) if (f.shows(i) && g.nodes[i].cluster == cluster) i]);
    setState(() {
      _needsOf = null;
      _topic = cluster;
      _selected = null;
      _opened = true;
      _openedAt = to?.entry(0, 0) ?? _fitScale * 2;
    });
    if (to != null) _moveTo(to);
  }

  /// "Show only this topic", in the panel of a topic's node.
  void _showTopic(KnowledgeGraph g, int cluster) {
    _dropFocus();
    if (_overview == null) {
      setState(() {
        _needsOf = null;
        _topic = cluster;
      });
    } else {
      _openTopic(g, cluster);
    }
  }

  // ---- moving the picture

  /// Set while the view itself moves the picture, so that it is not taken for a zoom of the person.
  bool _setting = false;
  late final AnimationController _glide;
  Matrix4Tween? _path;

  void _jump(Matrix4 to) {
    _setting = true;
    _controller.value = to;
    _setting = false;
  }

  void _moveTo(Matrix4 to) {
    final length = Motion.of(context, Motion.medium);
    _glide.stop();
    if (length == Duration.zero) return _jump(to);
    _path = Matrix4Tween(begin: _controller.value.clone(), end: to);
    _glide.duration = length;
    _glide.forward(from: 0);
  }

  void _glideStep() {
    final path = _path;
    if (path != null) _jump(path.transform(Motion.curveIn.transform(_glide.value)));
  }

  /// The picture moved so that the nodes [which] are in view, with room for their names, below [top] pixels.
  Matrix4? _over(KnowledgeGraph g, Iterable<int> which, {double top = 0}) {
    if (_viewport.isEmpty || which.isEmpty) return null;
    var left = double.infinity, up = double.infinity, right = -double.infinity, down = -double.infinity;
    for (final i in which) {
      final n = g.nodes[i];
      left = math.min(left, n.x);
      right = math.max(right, n.x);
      up = math.min(up, n.y);
      down = math.max(down, n.y);
    }
    final room = Size(math.max(40, _viewport.width - 180), math.max(40, _viewport.height - top - 64));
    final w = math.max(1.0, right - left), h = math.max(1.0, down - up);
    final scale = math.min(room.width / w, room.height / h).clamp(0.05, 1.5);
    return Matrix4.identity()
      ..translateByDouble(40 + (room.width - (right - left) * scale) / 2 - scale * (left - _origin.dx), top + 32 + (room.height - (down - up) * scale) / 2 - scale * (up - _origin.dy), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  // ---- looking at one node and what is around it

  /// The ids of the nodes visited, the one looked at last (empty: the whole graph shows), how far around it is shown, and the view to
  /// come back to.
  final List<String> _trail = [];
  static const _trailLength = 5;
  int _steps = 1;
  ({Matrix4 at, bool opened, double openedAt})? _before;

  /// Has the keyboard while a node is looked at, for Escape.
  final _keys = FocusNode(debugLabel: 'graph', skipTraversal: true);

  Object? _aroundFor;
  FilteredGraph? _around;

  /// What is in the picture: what the filter lets through, and around a node only its neighbourhood, with all its lines.
  FilteredGraph _viewed(KnowledgeGraph g) {
    final f = _through(g);
    if (_trail.isEmpty) return f;
    final key = (f, _trail.last, _steps);
    if (_aroundFor == key) return _around!;
    _aroundFor = key;
    final at = g.nodes.indexWhere((n) => n.id == _trail.last);
    if (at < 0 || !f.shows(at)) return _around = f;
    final shown = neighbourhood(g, f.edges, at, _steps);
    return _around = FilteredGraph(shown, [for (final e in f.edges) if (shown.contains(e.a) && shown.contains(e.b)) e]);
  }

  static final _skeletons = Expando<List<GraphEdge>>();
  Object? _drawnFor;
  List<GraphEdge> _drawnEdges = const [];

  /// The lines drawn: around a node, or when asked for, all of them; else the skeleton, and every line of the chosen node.
  List<GraphEdge> _drawn(KnowledgeGraph g) {
    final drawn = _drawnOf(g);
    final chain = _chain(g);
    if (chain == null) return drawn;
    final key = (drawn, chain);
    if (_chainDrawnFor != key) {
      _chainDrawnFor = key;
      final have = {for (final e in drawn) (e.a, e.b)};
      _chainDrawn = [...drawn, for (final why in chain.neededBy.values) for (final n in why) if (have.add((n.edge.a, n.edge.b))) n.edge];
    }
    return _chainDrawn;
  }

  Object? _chainDrawnFor;
  List<GraphEdge> _chainDrawn = const [];

  List<GraphEdge> _drawnOf(KnowledgeGraph g) {
    final f = _viewed(g);
    if (_trail.isNotEmpty || _filter.showAllLinks) return f.edges;
    final bare = _skeletons[f] ??= skeletonOf(g.nodes.length, f.edges);
    final i = _selected;
    if (i == null) return bare;
    final key = (bare, i);
    if (_drawnFor != key) {
      _drawnFor = key;
      final have = bare.toSet();
      _drawnEdges = [...bare, for (final e in f.edges) if ((e.a == i || e.b == i) && !have.contains(e)) e];
    }
    return _drawnEdges;
  }

  /// The lines of the learning order shown, by their two ends, so that they stand out.
  Set<(int, int)>? _chainLines(KnowledgeGraph g) {
    final chain = _chain(g);
    return chain == null ? null : _chainSets[chain] ??= {for (final why in chain.neededBy.values) for (final n in why) (n.edge.a, n.edge.b)};
  }

  static final _chainSets = Expando<Set<(int, int)>>();

  Object? _chainTintFor;
  Map<int, Color>? _chainColours;

  /// The concepts of the learning order shown, coloured by what is known of each (the colours of the "What I know" lens).
  Map<int, Color>? _chainTint(BuildContext context, KnowledgeGraph g) {
    final chain = _chain(g), index = _index;
    if (chain == null || index == null) return null;
    final scheme = Theme.of(context).colorScheme, brightness = Theme.of(context).brightness;
    final when = _lens ? _when : DateUtils.dateOnly(_now());
    final key = (chain, index, when, brightness);
    if (_chainTintFor == key) return _chainColours;
    _chainTintFor = key;
    return _chainColours = {for (final i in chain.order) i: recallColor(index.recallAt(placesOfConcept(g, i), when).recall, scheme, brightness)};
  }

  bool get _canFocus => !_editor.editing && !_editor.linking && _activeCompare == null;

  /// Shows node [i] with what is around it.
  void _focusOn(KnowledgeGraph g, int i) {
    final id = g.nodes[i].id;
    if (_trail.isEmpty) _before = (at: _controller.value.clone(), opened: _opened, openedAt: _openedAt);
    setState(() {
      _needsOf = null;
      _selected = i;
      if (_trail.isEmpty || _trail.last != id) _trail.add(id);
      if (_trail.length > _trailLength) _trail.removeAt(0);
    });
    _keys.requestFocus();
    _fitAround(g);
  }

  void _fitAround(KnowledgeGraph g) {
    final to = _over(g, _viewed(g).nodes ?? const <int>{}, top: Paper.rowHeight);
    if (to != null) _moveTo(to);
  }

  /// Back to the node at place [k] of the trail.
  void _focusTo(int k) {
    final g = _graph;
    if (g == null) return;
    setState(() {
      _trail.removeRange(k + 1, _trail.length);
      final at = g.nodes.indexWhere((n) => n.id == _trail.last);
      _selected = at < 0 ? null : at;
    });
    _fitAround(g);
  }

  void _focusBack() {
    if (_trail.length > 1) {
      _focusTo(_trail.length - 2);
    } else {
      _closeFocus();
    }
  }

  /// The view as it was before a node was looked at.
  void _closeFocus() {
    final before = _before;
    setState(() {
      _trail.clear();
      _selected = null;
      _before = null;
      if (before != null) {
        _opened = before.opened;
        _openedAt = before.openedAt;
      }
    });
    if (before != null) _moveTo(before.at);
  }

  /// Ends looking at one node, leaving the picture where it is and what is chosen chosen.
  void _dropFocus() {
    if (_trail.isEmpty) return;
    _trail.clear();
    _before = null;
    _opened = true;
    _openedAt = _controller.value.entry(0, 0);
  }

  /// Another picture comes: nothing of what was chosen, filtered or looked at carries over.
  void _clearView() {
    _compare = null;
    _selected = null;
    _topic = null;
    _filter = const GraphFilter();
    _fittedFor = null;
    _trail.clear();
    _before = null;
    _steps = 1;
    _opened = false;
    _pendingTopic = null;
    _needsOf = null;
    _allShown.clear();
    _glide.stop();
  }

  int? get _id => widget.pinned ? widget.graphId : widget.service.selectedId;

  /// A run that this view started ended: if it made a graph of its own, that graph gets the tab.
  bool _startedHere = false;
  SavedGraph? get _saved =>
      widget.service.graphs.where((g) => g.id == _id).firstOrNull;

  /// What the tab in front is of (the facts, when there is none yet).
  String get _mode => _saved?.mode ?? 'facts';

  KnowledgeGraph? get _graph => _graphs[_id];

  @override
  void initState() {
    super.initState();
    _seenFinished = widget.service.finished;
    _seenMade = widget.service.lastMade;
    _glide = AnimationController(vsync: this)..addListener(_glideStep);
    _controller.addListener(_scaled);
    widget.service.addListener(_changed);
    _editor.addListener(_knowledgeChanged);
    SemanticsBinding.instance.addSemanticsEnabledListener(_semanticsChanged);
    widget.masteryService?.addListener(_knowledgeChanged);
    widget.planner?.addListener(_knowledgeChanged);
    widget.focus?.addListener(_applyFocus);
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_look()));
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final seen = TickerMode.valuesOf(context).enabled;
    if (seen == _seen) return;
    _seen = seen;
    if (seen) unawaited(_look());
  }

  /// What is known (or a plan) changed: the colours and the panel are worked out again.
  void _knowledgeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(GraphView old) {
    super.didUpdateWidget(old);
    if (old.graphId != widget.graphId) {
      _clearView();
      unawaited(_look());
    }
    if (!identical(old.masteryService, widget.masteryService)) {
      old.masteryService?.removeListener(_knowledgeChanged);
      widget.masteryService?.addListener(_knowledgeChanged);
    }
    if (!identical(old.planner, widget.planner)) {
      old.planner?.removeListener(_knowledgeChanged);
      widget.planner?.addListener(_knowledgeChanged);
    }
    if (!identical(old.focus, widget.focus)) {
      old.focus?.removeListener(_applyFocus);
      widget.focus?.addListener(_applyFocus);
    }
  }

  /// A screen reader was switched on or off: the nodes are items of its list only while one is on.
  void _semanticsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    SemanticsBinding.instance.removeSemanticsEnabledListener(_semanticsChanged);
    widget.service.removeListener(_changed);
    widget.masteryService?.removeListener(_knowledgeChanged);
    widget.planner?.removeListener(_knowledgeChanged);
    widget.focus?.removeListener(_applyFocus);
    _lifecycle.dispose();
    _editor.dispose();
    _search.dispose();
    _glide.dispose();
    _keys.dispose();
    _controller.dispose();
    for (final tp in _labelCache.values) {
      tp.dispose();
    }
    _labelCache.clear();
    super.dispose();
  }

  Future<void> _load() async {
    await widget.service.refresh (
      force: true,
    ); // (a graph may have come from another device since the list was read)
final made = widget.service.lastMade, madeId = widget.service.lastMadeId;
    if(made != null && madeId != null) _graphs[madeId] = made;
    await _open(_id);
    if (mounted) setState(() => _loading = false);
    _applyFocus();
    if (_askedFor != _id) unawaited(_look());
    // (only the filter by note needs them: the graph is not held up for them)
    final titles = await widget.service.noteTitles();
    if (mounted) setState(() => _noteTitles = titles);
  }

  /// Reads the picture of tab [id] when it has not been read yet.
  Future<void> _open(int? id) async {
    if (id == null || (_graphs.containsKey(id) && _editor.results.containsKey(id))) return;
    await _read(id);
    _applyFocus();
  }

  /// Reads the picture of graph [id] with the person's edits; what is chosen stays chosen.
  Future<void> _read(int id) async {
    if (!mounted) return;
    final uid = widget.service.graphs.where((g) => g.id == id).firstOrNull?.uid;
    if (uid != null) _revisions[id] = widget.service.editRevision(uid);
    final result = await widget.service.loadEdited(id);
    if (!mounted) return;
    setState(() {
      final old = _graphs[id], g = result?.graph;
      if (id == _id) {
        final chosen = _selected != null && old != null && _selected! < old.nodes.length ? old.nodes[_selected!].id : null;
        final at = chosen == null || g == null ? -1 : g.nodes.indexWhere((n) => n.id == chosen);
        _selected = at < 0 ? null : at;
        final there = {if (g != null) for (final n in g.nodes) n.id};
        _trail.removeWhere((n) => !there.contains(n));
        // (topics are numbered again at every edit: the chosen one is found by what it goes by)
        final before = _editor.results[id]?.topicKeys;
        if (_topic != null) {
          final key = before == null || _topic! >= before.length ? null : before[_topic!];
          final now = key == null ? _topic! : result?.topicKeys.indexOf(key) ?? -1;
          _topic = g == null || now < 0 || now >= g.clusters.length ? null : now;
        }
      }
      _editor.results[id] = result;
      _graphs[id] = g;
    });
  }

  /// Chooses the node with the id [nodeId] (null: none).
  void _selectNode(String? nodeId) {
    if (!mounted) return;
    final at = nodeId == null ? -1 : _graph?.nodes.indexWhere((n) => n.id == nodeId) ?? -1;
    setState(() => _selected = at < 0 ? null : at);
  }

  Future<void> _addNode({Offset? at}) async {
    final id = _id;
    if (id == null) return;
    final topic = _topic == null ? null : _editor.results[id]?.topicKeys.elementAtOrNull(_topic!);
    final made = await addGraphNode(context, _editor, id, at: at ?? (_viewport.isEmpty ? null : _controller.toScene(_viewport.center(Offset.zero)) + _origin), topic: topic);
    if (made != null) _selectNode(made);
  }

  /// A new graph with nothing in it, to be filled by hand.
  Future<void> _blank() async {
    final id = await widget.service.createBlank();
    if (!mounted) return;
    if (widget.pinned) {
      widget.onOpenGraph?.call(id);
      return;
    }
    setState(() {
      _clearView();
    });
    await _open(id);
  }

  /// The topic whose places are all listed.
  int? _allPlacesOf;

  /// The concept (its node's id) whose learning order is shown instead of its details, and the lists that are shown in full.
  String? _needsOf;
  final _allShown = <String>{};

  static final _topicPlaces = Expando<TopicPlaces>();

  /// Which topic of [g] has what in it (worked out once per graph).
  TopicPlaces _placesOf(KnowledgeGraph g) => _topicPlaces[g] ??= TopicPlaces(g);

  MasteryIndex? get _index => widget.masteryService?.index;

  /// The plans the lens can show: those whose exam is not over (and the one chosen, whatever its day).
  List<StudyPlanEntry> get _plans {
    final today = DateUtils.dateOnly(_now());
    return [
      for (final p in widget.planner?.plans ?? const <StudyPlanEntry>[])
        if (p.id == _lensPlan || (!DateUtils.dateOnly(p.exam).isBefore(today) && p.units.any((u) => u.included))) p,
    ];
  }

  StudyPlanEntry? get _plan => _lensPlan == null ? null : widget.planner?.plans.where((p) => p.id == _lensPlan).firstOrNull;

  /// The day the lens shows the recall of: the exam day of the plan chosen, else today.
  DateTime get _when {
    final now = _now();
    final plan = _plan;
    if (plan == null) return now;
    final day = DateUtils.dateOnly(plan.exam);
    return day.isBefore(now) ? now : day;
  }

  /// A part of a plan was asked for ([GraphFocus]): when this graph covers it, the lens turns to the plan and its weakest topic is chosen.
  void _applyFocus() {
    final f = widget.focus?.value, g = _graph, index = _index;
    if (f == null || g == null || index == null || _loading || !mounted) return;
    if (f.graphId != null && f.graphId != _id) return;
    if (f.cluster != null) {
      widget.focus!.value = null;
      if (!g.clusters.any((c) => c.id == f.cluster)) return;
      setState(() {
        _dropFocus();
        _lens = true;
        _lensPlan = null;
        _topic = f.cluster;
        _pendingTopic = f.cluster;
        _selected = null;
      });
      return;
    }
    final unit = widget.planner?.plans.where((p) => p.id == f.planId).firstOrNull?.unit(f.unitId);
    final topics = unit == null ? const <int>[] : _placesOf(g).topicsIn(unit);
    if (unit == null || topics.isEmpty) {
      if (f.graphId != null || unit == null) widget.focus!.value = null; // (nothing here: another graph may cover it when none was named)
      return;
    }
    final plan = widget.planner!.plans.firstWhere((p) => p.id == f.planId);
    final day = DateUtils.dateOnly(plan.exam);
    // the weakest topic of the part (those nothing is known of come after those that are known), the biggest when none is known
    final byId = {for (final c in g.clusters) c.id: c};
    double rank(int c) => index.forTopic(g, c, day).recall ?? 2.0;
    final best = ([...topics]..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : (byId[b]?.size ?? 0).compareTo(byId[a]?.size ?? 0);
    })).first;
    widget.focus!.value = null;
    setState(() {
      _dropFocus();
      _lens = true;
      _lensPlan = plan.id;
      _topic = best;
      _pendingTopic = best;
      _selected = null;
    });
  }

  /// What the lens colours are made of for [g]: a colour for each topic, the topics that are not in the plan chosen (dimmed), and what is
  /// known of each. Kept until the graph, what is known, the plan or the day changes.
  ({Map<int, Color> tint, Set<int> faded, Map<int, Mastery> marks})? _lensOf(BuildContext context, KnowledgeGraph g) {
    final index = _index;
    if (!_lens || index == null) return null;
    final scheme = Theme.of(context).colorScheme, brightness = Theme.of(context).brightness;
    final plan = _plan, when = _when;
    final key = (g, index, plan, when, brightness);
    if (_tintFor == key && _tint != null) return _tint;
    final places = _placesOf(g);
    final units = plan == null ? null : [for (final u in plan.units) if (u.included) u];
    final tint = <int, Color>{}, marks = <int, Mastery>{}, faded = <int>{};
    for (final c in g.clusters) {
      final m = index.forTopic(g, c.id, when);
      marks[c.id] = m;
      tint[c.id] = recallColor(m.recall, scheme, brightness);
      if (units != null && !units.any((u) => places.has(c.id, u))) faded.add(c.id);
    }
    _tintFor = key;
    return _tint = (tint: tint, faded: faded, marks: marks);
  }

  /// Under the toolbar while the lens is on: which day it shows (today, or the exam day of a plan) and what the colours mean.
  Widget _lensBar(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget legend(Color c, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
          const SizedBox(width: 4),
          Text.verbatim(label, style: theme.textTheme.labelSmall),
        ]);
    final plans = _plans;
    return Padding(
      key: const ValueKey('graph-lens-bar'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (plans.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: DropdownButton<String?>(
              key: const ValueKey('graph-lens-plan'),
              isExpanded: true,
              isDense: true,
              value: plans.any((p) => p.id == _lensPlan) ? _lensPlan : null,
              items: [
                DropdownMenuItem(value: null, child: Text('Today')),
                for (final p in plans) DropdownMenuItem(value: p.id, child: Text.verbatim(tr('Exam day: {plan}', {'plan': p.name}), maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _lensPlan = v),
            ),
          )
        else
          Text('Today', style: theme.textTheme.labelMedium),
        legend(recallColor(0.3, scheme, theme.brightness), tr('Weak')),
        legend(recallColor(0.7, scheme, theme.brightness), tr('Getting there')),
        legend(recallColor(0.95, scheme, theme.brightness), tr('Strong')),
        legend(recallColor(null, scheme, theme.brightness), tr('Not tested yet')),
        if (_lensPlan != null) Text('Faded: not in the plan', style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
      ]),
    );
  }

  /// Another tab in front: what was chosen or filtered in the other graph does not carry over.
  void _selectTab(int id) {
    if (id == _id) return;
    if (widget.pinned) {
      widget.onOpenGraph?.call(id);
      return;
    }
    widget.service.selectedId = id;
    setState(() {
      _clearView();
    });
    _open(id);
  }

  /// Asks what to make the graph of and how strictly to join things (sliders like the thresholds of OpenKnowledgeBase), then makes it:
  /// a new tab, or, with [again], the same tab made over.
  Future<void> _generate({SavedGraph? again}) async {
    final service = widget.service;
    final folders = await service.folders();
    if (!mounted) return;
    var mode = again?.mode ?? _mode;
    if (again != null) service.folderId = again.folderId;
    if (service.folderId != null && !folders.any((f) => f.id == service.folderId)) service.folderId = null;
    var tuning = false; // (how links are made: for people who know what to change, shown on request)
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, setLocal) {
        Widget slider(String label, String hint, double value, double min, double max, int? divisions, String shown, ValueChanged<double> on) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [Expanded(child: Text(label)), Text(shown)]),
                Slider.adaptive(value: value.clamp(min, max), min: min, max: max, divisions: divisions, onChanged: (v) => setLocal(() => on(v))),
                Text(hint, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 12),
              ],
            );
        final sim = service.similarity ?? service.defaultSimilarity(mode);
        return PlatformAlertDialog(
          key: const ValueKey('graph-create-dialog'),
          title: Text.verbatim(
              again == null
                  ?tr('Make the graph')
                  : tr('Make "{name}" again', {'name': again.name}),),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (again == null) ...[
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: [
                        ButtonSegment(
                          value: 'facts',
                          label: Text(
                            'Facts',
                            key: const ValueKey('graph-mode-facts'),
                          ),
                        ),
                        ButtonSegment(
                          value: 'concepts',
                          label: Text(
                            'Concepts',
                            key: const ValueKey('graph-mode-concepts'),
                          ),
                        ),
                        ButtonSegment(
                          value: 'notes',
                          label: Text(
                            'Notes',
                            key: const ValueKey('graph-mode-notes'),
                          ),
                        ),
                      ],
                      selected: {mode},
                      onSelectionChanged: (v) => setLocal(() => mode = v.first),
                    ),
                    const SizedBox(height: 16),
                  ],
              if (mode == 'concepts') ...[
                Text(tr('An AI model finds the concepts and how they hang together. The text of your notes is sent to it (locked notes are left out).'), key: const ValueKey('graph-create-concepts'), style: Theme.of(context).textTheme.bodySmall),
                if (service.ai case final ai? when ai.providers.length > 1)
                  DropdownButton<String>(
                    key: const ValueKey('graph-create-provider'),
                    isExpanded: true,
                    value: ai.provider?.id,
                    items: [for (final p in ai.providers) DropdownMenuItem(value: p.id, enabled: p.state != ProviderState.unavailable, child: Text.verbatim(p.label))],
                    onChanged: (v) {
                      if (v == null) return;
                      ai.chooseProvider(v);
                      setLocal(() {});
                    },
                  ),
                Text.verbatim(
                  service.canWrite ? tr('Concepts are found by: {model}', {'model': service.writerName}) : tr('No AI model is ready to find the concepts.'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
              ],
              Text(tr('Notes to use')),
              DropdownButton<String?>(
                key: const ValueKey('graph-scope'),
                isExpanded: true,
                value: service.folderId,
                items: [
                  DropdownMenuItem(value: null, child: Text(tr('All notes'))),
                  for (final f in folders) DropdownMenuItem(value: f.id, child: Text(f.name)),
                ],
                onChanged: (v) => setLocal(() => service.folderId = v),
              ),
              if (!service.hasSentenceModel)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(tr('No sentence model is installed: topics will follow shared words, not meaning (Settings, AI and models).'), key: const ValueKey('graph-create-lexical'), style: Theme.of(context).textTheme.bodySmall),
                ),
              if (service.canWrite)
                CheckboxListTile.adaptive(
                  key: const ValueKey('graph-name-topics'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: service.nameTopics,
                  onChanged: (v) => setLocal(() => service.nameTopics = v ?? false),
                  title: Text(tr('Name the topics with the AI model')),
                  subtitle: Text(tr('One short request for every 20 topics. A topic that stays about the same keeps its name when the graph is made again.')),
                ),
              if (mode == 'facts')
                CheckboxListTile.adaptive(
                  key: const ValueKey('graph-note-hubs'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _noteHubs,
                  onChanged: (v) => setLocal(() => _noteHubs = v ?? false),
                  title: Text(tr('Show the notes as nodes')),
                  subtitle: Text(tr('Each note becomes a square node joined to the facts taken from it.')),
                ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('graph-tuning'),
                  onPressed: () => setLocal(() => tuning = !tuning),
                  icon: Icon(tuning ? Symbols.expand_less : Symbols.expand_more, size: 18),
                  label: Text(tr('Advanced')),
                ),
              ),
              if (tuning) ...[
              slider(tr('Similarity threshold'), tr('Higher: fewer, more certain links.'), sim, 0.2, 0.95, 75, sim.toStringAsFixed(2), (v) => service.similarity = (v * 100).round() / 100),
              slider(tr('Links per node'), tr('The most links one node gets to similar ones.'), service.neighbours.toDouble(), 1, 10, 9, '${service.neighbours}', (v) => service.neighbours = v.round()),
              slider(tr('Smallest topic'), tr('Smaller topics are folded into the nearest bigger one.'), service.minTopicSize.toDouble(), 2, 8, 6, '${service.minTopicSize}', (v) => service.minTopicSize = v.round()),
              ],
            ]),
          ),
          actions: [
            if (tuning) TextButton(onPressed: () => setLocal(service.resetTuning), child: Text(tr('Reset'))),
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancel'))),
            FilledButton(key: const ValueKey('graph-create-go'), onPressed: () => Navigator.pop(context, true), child: Text(tr('Generate'))),
          ],
        );
      }),
    );
    if (go == true) {
      _startedHere = true;
      await service.start(mode, noteHubs: _noteHubs && GraphMode.of(mode).noteHubs, replace: again?.id);
    }
  }


  /// Narrows the graph (what is shown, not what is made); changes show at once behind the dialog.
  Future<void> _filterDialog(KnowledgeGraph g) {
    void change(GraphFilter f) {
      setState(() {
        _filter = f;
        final sel = _selected;
        if (sel != null && !_through(g).shows(sel)) _selected = null;
      });
    }

    final tags = ({for (final n in g.nodes) if (n.tag != null) n.tag!}.toList()..sort());
    final edgeKinds = [for (final k in const [GraphEdgeKind.similar, GraphEdgeKind.link, GraphEdgeKind.cites, GraphEdgeKind.contradicts, GraphEdgeKind.user, GraphEdgeKind.relation]) if (g.edges.any((e) => e.kind == k)) k];
    final noteIds = ({for (final n in g.nodes) if (n.noteId != null) n.noteId!}.toList()..sort((a, b) => (_noteTitles[a] ?? a).toLowerCase().compareTo((_noteTitles[b] ?? b).toLowerCase())));
    String edgeName(GraphEdgeKind k) => switch (k) {
          GraphEdgeKind.similar => tr('Similar meaning'),
          GraphEdgeKind.link => tr('Links written in notes'),
          GraphEdgeKind.cites => tr('Same source cited'),
          GraphEdgeKind.contradicts => tr('Possible contradictions'),
          GraphEdgeKind.user => tr('Links you added'),
          GraphEdgeKind.relation => tr('Relations'),
          _ => '',
        };
    final concepts = g.kind == GraphMode.concepts;
    final relationKinds = {for (final e in g.edges) for (final r in e.relations) r.kind}.toList()..sort((a, b) => a.index.compareTo(b.index));
    Set<T> toggled<T>(Set<T> set, T v) => set.contains(v) ? ({...set}..remove(v)) : {...set, v};

    return showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, setLocal) {
        void update(GraphFilter f) {
          change(f);
          setLocal(() {});
        }

        final f = _filter;
        final hasSimilar = edgeKinds.contains(GraphEdgeKind.similar);
        final hubs = g.nodes.any((n) => n.kind == GraphNodeKind.topic || (n.kind == GraphNodeKind.note && g.kind.noteHubs));
        return PlatformAlertDialog(
          key: const ValueKey('graph-filter-dialog'),
          title: Text(tr('Filter the graph')),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (tags.isNotEmpty) ...[
                  Text(concepts ? tr('Kinds of concept') : tr('Kinds of fact')),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    for (final t in tags)
                      FilterChip(
                        key: ValueKey('graph-filter-tag-$t'),
                        label: Text.verbatim(concepts ? conceptKindName(t) : t),
                        selected: f.tags.contains(t),
                        onSelected: (_) => update(f.copyWith(tags: toggled(f.tags, t))),
                      ),
                  ]),
                  const SizedBox(height: 12),
                ],
                if (edgeKinds.length > 1) ...[
                  Text(tr('Show lines for')),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    for (final k in edgeKinds)
                      FilterChip(
                        key: ValueKey('graph-filter-edge-${k.name}'),
                        label: Text.verbatim(edgeName(k)),
                        selected: !f.hiddenEdges.contains(k),
                        onSelected: (_) => update(f.copyWith(hiddenEdges: toggled(f.hiddenEdges, k))),
                      ),
                  ]),
                  const SizedBox(height: 12),
                ],
                if (relationKinds.isNotEmpty && !f.hiddenEdges.contains(GraphEdgeKind.relation)) ...[
                  Text(tr('Kinds of relation')),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    for (final k in relationKinds)
                      FilterChip(
                        key: ValueKey('graph-filter-relation-${k.name}'),
                        label: Text.verbatim(relationWords(k)),
                        selected: !f.hiddenRelations.contains(k),
                        onSelected: (_) => update(f.copyWith(hiddenRelations: toggled(f.hiddenRelations, k))),
                      ),
                  ]),
                  const SizedBox(height: 12),
                ],
                if (hasSimilar && !f.hiddenEdges.contains(GraphEdgeKind.similar)) ...[
                  Row(children: [Expanded(child: Text(tr('Weakest similarity shown'))), Text.verbatim(f.minWeight == 0 ? tr('all') : f.minWeight.toStringAsFixed(2))]),
                  Slider.adaptive(
                    key: const ValueKey('graph-filter-weight'),
                    value: f.minWeight,
                    min: 0,
                    max: 1,
                    divisions: 20,
                    onChanged: (v) => update(f.copyWith(minWeight: (v * 20).round() / 20)),
                  ),
                ],
                if (hubs)
                  SwitchListTile.adaptive(
                    key: const ValueKey('graph-filter-hubs'),
                    contentPadding: EdgeInsets.zero,
                    value: f.hideHubs,
                    onChanged: (v) => update(f.copyWith(hideHubs: v)),
                    title: Text(tr('Hide topics and notes as nodes')),
                    subtitle: Text(concepts ? tr('Only the concepts remain.') : tr('Only the facts remain.')),
                  ),
                SwitchListTile.adaptive(
                  key: const ValueKey('graph-filter-loose'),
                  contentPadding: EdgeInsets.zero,
                  value: f.hideLoose,
                  onChanged: (v) => update(f.copyWith(hideLoose: v)),
                  title: Text(tr('Hide nodes without lines')),
                ),
                if (hasSimilar)
                  SwitchListTile.adaptive(
                    key: const ValueKey('graph-filter-all-links'),
                    contentPadding: EdgeInsets.zero,
                    value: f.showAllLinks,
                    onChanged: (v) => update(f.copyWith(showAllLinks: v)),
                    title: Text(tr('Show all links')),
                    subtitle: Text(tr('Else only the strongest lines of likeness are drawn.')),
                  ),
                if (noteIds.length > 1)
                  ExpansionTile(
                    key: const ValueKey('graph-filter-notes'),
                    tilePadding: EdgeInsets.zero,
                    initiallyExpanded: f.notes.isNotEmpty,
                    title: Text(f.notes.isEmpty ? tr('Notes: all') : trCount(f.notes.length, 'Notes: {n} chosen', 'Notes: {n} chosen')),
                    children: [
                      for (final id in noteIds)
                        CheckboxListTile.adaptive(
                          key: ValueKey('graph-filter-note-$id'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: f.notes.contains(id),
                          onChanged: (_) => update(f.copyWith(notes: toggled(f.notes, id))),
                          title: Text.verbatim(_noteTitles[id] ?? id, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                  ),
              ]),
            ),
          ),
          actions: [
            TextButton(key: const ValueKey('graph-filter-reset'), onPressed: f.active ? () => update(const GraphFilter()) : null, child: Text(tr('Reset'))),
            FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Done'))),
          ],
        );
      }),
    );
  }

  /// The pairs of facts that give different numbers for the same thing, to look at and to open.
  Future<void> _clashDialog(KnowledgeGraph g) {
    final pairs = [for (final e in g.edges) if (e.kind == GraphEdgeKind.contradicts) e];
    Widget side(int i) {
      final n = g.nodes[i];
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text.verbatim(n.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text.verbatim('${n.detail}\n${_noteTitles[n.noteId] ?? ''}', maxLines: 4, overflow: TextOverflow.ellipsis),
        isThreeLine: true,
        onTap: () {
          Navigator.pop(context);
          _select(g, i);
        },
      );
    }

    return showDialog<void>(
      context: context,
      builder: (context) => PlatformAlertDialog(
        key: const ValueKey('graph-clash-dialog'),
        title: Text(tr('Facts that disagree')),
        content: SizedBox(
          width: 520,
          child: ListView(shrinkWrap: true, children: [
            Text(tr('These facts come from different notes, are about the same thing and give different numbers. One of them may be out of date, or both may be right in their own place.'),
                style: Theme.of(context).textTheme.bodySmall),
            for (final e in pairs) ...[
              const Divider(height: 24),
              side(e.a),
              Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: Icon(Symbols.compare_arrows, size: 18, color: Theme.of(context).colorScheme.error)),
              side(e.b),
            ],
          ]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Close')))],
      ),
    );
  }

  /// The run is the service's; when one ends the graph it made is shown.
  void _changed() {
    if (!mounted) return;
    unawaited(_reloadEdited());
    setState(() {
      if (widget.service.finished != _seenFinished) {
        _seenFinished = widget.service.finished;
        _askedFor = null; // (what changed is another thing after a run)
        _changes = null;
        final made =widget.service.lastMade,
            madeId = widget.service.lastMadeId;
        final here = _startedHere;
        _startedHere = false;
        if (made != null && madeId != null && madeId == _updating && madeId == _viewOf && !identical(made, _seenMade)) {
          // (updated in front of the person: what is chosen, filtered and looked at stays where its node still is)
          _seenMade = made;
          _compare = null;
          final replaced = widget.service.lastReplaced == madeId;
          unawaited(_read(madeId).then((_) async {
            if (replaced && mounted) await _compareWithLatestVersion(madeId, keepFocus: true);
          }));
        } else if (widget.pinned && made != null && madeId != null && madeId != _id) {
          // (another graph was made: of this tab only if it was started here, then that graph gets the tab)
          if (here && !identical(made, _seenMade)) {
            _seenMade = made;
            _graphs[madeId] = made;
            unawaited(_read(madeId));
            WidgetsBinding.instance.addPostFrameCallback((_) => widget.onOpenGraph?.call(madeId));
          }
        } else if (made != null && madeId != null && !identical(made, _seenMade)) {
          // (a graph was made: its tab is in front)
          _seenMade = made;
          _graphs[madeId] = made;
          unawaited(_read(madeId));
        _clearView();
        // made over: say what is new since the picture before
        if (widget.service.lastReplaced == madeId) Future.microtask(() => _compareWithLatestVersion(madeId));
      }
    }
    });
    // (the tab in front is changed through the service: nothing else it says makes it look at the notes again)
    if (_id != _askedFor) unawaited(_look());
  }

  /// Shows what differs between [before] and the graph in front, under the name [name].
  /// Both are the graphs as they were made, so that the person's edits are not told as differences.
  Future<void> _showCompare(String name, KnowledgeGraph before, {bool keepFocus = false}) async {
    final id = _id;
    if (id == null) return;
    final now = await widget.service.loadRaw(id);
    if (now == null || !mounted || _id != id) return;
    setState(() {
      if (!keepFocus) _dropFocus();
      _compare = (name: name, diff: diffGraphs(before, now), graphId: id, now: now);
    });
  }

  /// The places in the shown graph [g] of the nodes [list] of the compared one [now].
  Set<int> _shownOf(KnowledgeGraph g, KnowledgeGraph now, List<int> list) {
    final ids = {for (final i in list) now.nodes[i].id};
    return {for (var i = 0; i < g.nodes.length; i++) if (ids.contains(g.nodes[i].id)) i};
  }

  /// How often each graph was edited when it was read (see [GraphService.editRevision]).
  final Map<int, int> _revisions = {};

  /// Reads the graphs again whose edits changed.
  Future<void> _reloadEdited() async {
    for (final saved in [...widget.service.graphs]) {
      if (!_graphs.containsKey(saved.id) || (_revisions[saved.id] ?? 0) == widget.service.editRevision(saved.uid)) continue;
      await _read(saved.id);
      if (!mounted) return;
    }
  }

  /// Compares graph [graphId] (in front) with the picture it had before it was made again last.
  Future<void> _compareWithLatestVersion(int graphId, {bool keepFocus = false}) async {
    final g = widget.service.graphs.where((g) => g.id == graphId).firstOrNull;
    if (g == null) return;
    final versions = await widget.service.versionsOf(g.uid);
    if (versions.isEmpty || !mounted) return;
    final before = await widget.service.loadVersion(versions.first.id);
    if (before == null || !mounted || _id != graphId || _graph == null) return;
    _showCompare(tr('the picture before ({when})', {'when': agoText(versions.first.builtAt)}), before, keepFocus: keepFocus);
  }

  /// Offers what the graph in front can be compared with: its earlier pictures and the other graphs of the same kind.
  Future<void> _pickCompare(SavedGraph g) async {
    final versions = await widget.service.versionsOf(g.uid);
    final others = [for (final o in widget.service.graphs) if (o.id != g.id && o.mode == g.mode) o];
    if (!mounted) return;
    if (versions.isEmpty && others.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Nothing to compare with yet: make this graph again, or make a second graph of the same kind.'))));
      return;
    }
    final pick = await showDialog<Object>(
      context: context,
      builder: (context) => SimpleDialog(
        key: const ValueKey('graph-compare-dialog'),
        title: Text(tr('Compare with')),
        children: [
          for (final v in versions)
            SimpleDialogOption(
              key: ValueKey('graph-compare-version-${v.id}'),
              onPressed: () => Navigator.pop(context, v),
              child: Text.verbatim(tr('Earlier picture: {when} ({n} nodes)', {'when': agoText(v.builtAt), 'n': v.nodes})),
            ),
          for (final o in others)
            SimpleDialogOption(
              key: ValueKey('graph-compare-graph-${o.id}'),
              onPressed: () => Navigator.pop(context, o),
              child: Text.verbatim(o.name),
            ),
        ],
      ),
    );
    if (pick is GraphVersion) {
      final before = await widget.service.loadVersion(pick.id);
      if (before != null && mounted) _showCompare(tr('the picture of {when}', {'when': agoText(pick.builtAt)}), before);
    } else if (pick is SavedGraph) {
      final before = await widget.service.loadRaw(pick.id);
      if (before != null && mounted) _showCompare(pick.name, before);
    }
  }

  /// The library: all graphs and their earlier pictures. What it hands back (open, compare) is done here; what it changed itself (renames,
  /// deletions, a picture brought back) is read again.
  Future<void> _openLibrary() async {
    final result = await Navigator.of(context).push<GraphLibraryResult>(MaterialPageRoute(builder: (_) => GraphLibrary(service: widget.service, frontId: _id)));
    if (!mounted) return;
    await widget.service.refresh(force: true);
    _editor.results.clear();
    _graphs.clear(); // (a picture may have been brought back, a graph renamed or removed: the front one is read again below, the others when opened)
    if (result != null && result.action == GraphLibraryAction.open) {
      if (widget.pinned) {
        if (result.graphId != _id) widget.onOpenGraph?.call(result.graphId);
      } else {
        widget.service.selectedId = result.graphId;
      }
    }
    setState(() {
      _clearView();
    });
    await _open(_id);
    if (!mounted || result == null) return;
    switch (result.action) {
      case GraphLibraryAction.open:
        break;
      case GraphLibraryAction.compareGraph:
        final other = widget.service.graphs.where((g) => g.id == result.graphId).firstOrNull;
        final before = other == null ? null : await widget.service.loadRaw(other.id);
        if (before != null && other != null && mounted) _showCompare(other.name, before);
      case GraphLibraryAction.compareVersion:
        // (the picture belongs to a graph that is not in front: bring that graph to the front first)
        if (_id != result.graphId) _selectTab(result.graphId);
        await _open(result.graphId);
        final version = result.versionId == null ? null : await widget.service.loadVersion(result.versionId!);
        final when = (await widget.service.allVersions()).where((v) => v.id == result.versionId).firstOrNull;
        if (version != null && mounted && _id == result.graphId) _showCompare(tr('the picture of {when}', {'when': when == null ? '' : agoText(when.builtAt)}), version);
    }
  }

  Widget _compareBanner(BuildContext context, KnowledgeGraph graph, ({String name, GraphDiff diff, int graphId, KnowledgeGraph now}) c) {
    final scheme = Theme.of(context).colorScheme;
    final d = c.diff;
    return Container(
      key: const ValueKey('graph-compare-banner'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      padding: const EdgeInsetsDirectional.only(start: 12),
      decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(8)),
      child: Row(children: [
        Icon(Symbols.compare_arrows, size: 18, color: scheme.onSecondaryContainer),
        const SizedBox(width: 8),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text.verbatim(
              d.isEmpty
                  ? tr('Compared with {name}: nothing differs.', {'name': c.name})
                  : tr('Compared with {name}: {added} new, {removed} gone, {changed} changed.', {'name': c.name, 'added': d.added.length, 'removed': d.removed.length, 'changed': d.changed.length}),
              key: const ValueKey('graph-compare-summary'),
              style: TextStyle(fontSize: 12, color: scheme.onSecondaryContainer),
            ),
          ),
        ),
        if (!d.isEmpty) TextButton(key: const ValueKey('graph-compare-changes'), onPressed: () => _changesSheet(graph, c), child: Text(tr('Changes'))),
        IconButton(key: const ValueKey('graph-compare-close'), tooltip: tr('Close'), icon: const Icon(Symbols.close, size: 18), onPressed: () => setState(() => _compare = null)),
      ]),
    );
  }

  /// The list of what differs: new, changed and gone nodes (a new or changed one can be tapped to go to it), and topics that came or went.
  Future<void> _changesSheet(KnowledgeGraph graph, ({String name, GraphDiff diff, int graphId, KnowledgeGraph now}) c) {
    final d = c.diff;
    const shown = 200;
    Widget heading(String text) => Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 4), child: Text.verbatim(text, style: Theme.of(context).textTheme.titleSmall));
    List<Widget> nodes(List<int> list) => [
          for (final i in list.take(shown))
            ListTile(
              dense: true,
              title: Text.verbatim(c.now.nodes[i].label.isEmpty ? c.now.nodes[i].detail : c.now.nodes[i].label, maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () {
                Navigator.pop(context);
                final at = graph.nodes.indexWhere((n) => n.id == c.now.nodes[i].id);
                if (at >= 0) _select(graph, at);
              },
            ),
          if (list.length > shown) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(trCount(list.length - shown, '...and {n} more', '...and {n} more'))),
        ];
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (context, scroll) => ListView(
          key: const ValueKey('graph-changes'),
          controller: scroll,
          children: [
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text.verbatim(tr('Compared with {name}', {'name': c.name}), style: Theme.of(context).textTheme.titleMedium)),
            if (d.linesAdded > 0 || d.linesRemoved > 0)
              Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: Text.verbatim(tr('{added} new links, {removed} links gone between nodes that are in both.', {'added': d.linesAdded, 'removed': d.linesRemoved}))),
            if (d.added.isNotEmpty) ...[heading(tr('New ({n})', {'n': d.added.length})), ...nodes(d.added)],
            if (d.changed.isNotEmpty) ...[heading(tr('Changed ({n})', {'n': d.changed.length})), ...nodes(d.changed)],
            if (d.removed.isNotEmpty) ...[
              heading(tr('Gone ({n})', {'n': d.removed.length})),
              for (final n in d.removed.take(shown))
                ListTile(
                  dense: true,
                  title: Text.verbatim(n.label.isEmpty ? n.detail : n.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: n.detail.isEmpty || n.label.isEmpty ? null : Text.verbatim(n.detail, maxLines: 3, overflow: TextOverflow.ellipsis),
                ),
              if (d.removed.length > shown) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(trCount(d.removed.length - shown, '...and {n} more', '...and {n} more'))),
            ],
            if (d.topicsNew.isNotEmpty) ...[heading(tr('New topics')), for (final t in d.topicsNew.take(shown)) ListTile(dense: true, title: Text.verbatim(t))],
            if (d.topicsGone.isNotEmpty) ...[heading(tr('Topics that are gone')), for (final t in d.topicsGone.take(shown)) ListTile(dense: true, title: Text.verbatim(t))],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Future<void> _rename(SavedGraph g) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _RenameDialog(g.name),
    );
    if (name != null) await widget.service.rename(g.id, name);
  }

  /// Saves the graph of tab [g] as a file: its structure as JSON, or the picture as SVG (the whole graph, not what the filter shows).
  Future<void> _export(SavedGraph g, {required bool svg}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final graph = _graphs[g.id] ?? await widget.service.load(g.id);
      if (graph == null) return;
      final text = svg
          ? graphToSvg(graph, name: g.name)
          : graphToJson(
              graph,
              name: g.name,
              noteTitles: await widget.service.noteTitles(),
            );
      final base = g.name
          .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '-')
          .trim();
      final path = await saveWithDialog(
        dialogTitle: svg ? tr('Export as SVG') : tr('Export as JSON'),
        fileName: '${base.isEmpty ? 'Graph' : base}.${svg ? 'svg' : 'json'}',
        extension: svg ? 'svg' : 'json',
        bytes: Uint8List.fromList(utf8.encode(text)),
      );
      if (path != null) {
        messenger.showSnackBar(
          SnackBar(
            content: Text.verbatim(tr('Exported to {path}', {'path': path})),
          ),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text.verbatim(
            tr('Could not export the graph: {error}', {'error': userMessage(e)}),
          ),
          duration: const Duration(seconds: 8),
        ),
      );
    }
  }

  Future<void> _delete(SavedGraph g) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => PlatformAlertDialog(
        title: Text(tr('Delete the graph?')),
        content: Text.verbatim(
          tr(
            '"{name}" is removed. The notes and their facts stay; the graph can be made again.',
            {'name': g.name},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            key: const ValueKey('graph-delete-go'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Delete')),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await widget.service.remove(g.id);
    if (!mounted) return;
    _graphs.remove(g.id);
    setState(() {
      _clearView();
    });
    _open(_id);
  }

  /// The menu of a kept graph: rename, make again, compare, export, delete.
  Widget _graphMenu(SavedGraph g) =>
PopupMenuButton<String>(
                              key: const ValueKey('graph-tab-menu'),
                              tooltip: tr('This graph'),
                              padding: EdgeInsets.zero,
                              iconSize: 18,
                              icon: const Icon(Symbols.more_vert),
                              onSelected: (v) {
                                switch (v) {
                                  case 'rename':
                                    _rename(g);
                                  case 'again':
                                    _generate(again: g);
                                  case 'compare':
                                    _pickCompare(g);
                                  case 'json':
                                    _export(g, svg: false);
                                  case 'svg':
                                    _export(g, svg: true);
                                  case 'delete':
                                    _delete(g);
                                }
                              },
                              itemBuilder: (context) => [
                                PopupMenuItem(
                                  key: const ValueKey('graph-tab-rename'),
                                  value: 'rename',
                                  child: Text(tr('Rename')),
                                ),
                                // (a graph made by hand has no notes to be made from)
                                if (_graphs[g.id]?.embedder != manualEmbedder && widget.service.enabled()) PopupMenuItem(
                                  key: const ValueKey('graph-tab-again'),
                                  value: 'again',
                                  enabled: !_generating,
                                  child: Text(tr('Generate again')),
                                ),
                                PopupMenuItem(
                                  key: const ValueKey('graph-tab-compare'),
                                  value: 'compare',
                                  child: Text(tr('Compare with...')),
                                ),
                                PopupMenuItem(
                                  key: const ValueKey('graph-tab-json'),
                                  value: 'json',
                                  child: Text(tr('Export as JSON')),
                                ),
                                PopupMenuItem(
                                  key: const ValueKey('graph-tab-svg'),
                                  value: 'svg',
                                  child: Text(tr('Export as SVG')),
                                ),
                                PopupMenuItem(
                                  key: const ValueKey('graph-tab-delete'),
                                  value: 'delete',
                                  child: Text(tr('Delete')),
                                ),
                              ],
                            );

  /// The tabs: one per kept graph (the one in front has a menu to rename, make again and delete it) and a button for a new one.
  Widget _tabs(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final saved = widget.service.graphs;
    return SizedBox(
      height: 48,
      child: ListView(
        key: const ValueKey('graph-tabs'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          for (final g in saved)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: Semantics(
                selected: g.id == _id,
                button: true,
                child: Material(
                  color: g.id == _id
                      ? scheme.secondaryContainer
                      : Colors.transparent,
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: g.id == _id
                          ? Colors.transparent
                          : scheme.outlineVariant,
                    ),
                  ),
                  child: InkWell(
                    key: ValueKey('graph-tab-${g.id}'),
                    customBorder: const StadiumBorder(),
                    onTap: () => _selectTab(g.id),
                    child: Padding(
                      padding: EdgeInsetsDirectional.only(
                        start: 12,
                        end: g.id == _id ? 2 : 12,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(graphModeIcon(g.mode), size: 16),
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 220),
                            child: Text.verbatim(
                              g.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (g.id == _id)
_graphMenu(g),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (widget.service.enabled())
            IconButton(
              key: const ValueKey('graph-new'),
              tooltip: tr('Make a new graph'),
              icon: const Icon(Symbols.add),
              visualDensity: VisualDensity.compact,
              onPressed: _generating ? null : _generate,
            )
          else
            IconButton(key: const ValueKey('graph-new-blank'), tooltip: tr('New blank graph'), icon: const Icon(Symbols.add), visualDensity: VisualDensity.compact, onPressed: _blank),
        ],
      ),);
  }

  /// The nodes that match the search or the chosen topic; null when everything shows.
  Set<int>? _lit(KnowledgeGraph g) {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty && _topic == null) return null;
    final f = _through(g);
    return {
      for (var i = 0; i < g.nodes.length; i++)
        if (f.shows(i) && (q.isEmpty || '${g.nodes[i].label} ${g.nodes[i].detail}'.toLowerCase().contains(q)) && (_topic == null || g.nodes[i].cluster == _topic)) i,
    };
  }

  /// What stands out: the matches of the search or the topic, else the chosen node with the nodes joined to it (null: everything).
  Set<int>? _standOut(KnowledgeGraph g) {
    if (_trail.isNotEmpty) return null; // (only the neighbourhood is there, all of it)
    if (_chain(g) case final chain?) return chain.order.toSet();
    final lit = _lit(g);
    final i = _selected;
    if (lit != null || i == null || i >= g.nodes.length) return lit;
    return {
      i,
      for (final e in _through(g).edges)
        if (e.a == i) e.b else if (e.b == i) e.a,
    };
  }

  /// Chooses node [i] and moves the picture to it when it is out of sight (zoomed in enough to read it).
  void _select(KnowledgeGraph g, int i) {
    if (_trail.isNotEmpty) return _focusOn(g, i);
    setState(() {
      _needsOf = null;
      _selected = i;
    });
    if (_viewport.isEmpty) return;
    final n = g.nodes[i];
    final scale = math.max(_controller.value.getMaxScaleOnAxis(), 0.7);
    if (_overview != null && !_opened) {
      setState(() {
        _opened = true;
        _openedAt = scale;
      });
    }
    _glide.stop();
    _controller.value = Matrix4.identity()
      ..translateByDouble(_viewport.width / 2 - scale * (n.x - _origin.dx), _viewport.height / 2 - scale * (n.y - _origin.dy), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  /// Enter in the search: goes to the first match.
  void _goToFirstMatch(KnowledgeGraph g) {
    final lit = _lit(g);
    if (lit == null || lit.isEmpty) return;
    _select(g, (lit.toList()..sort()).first);
  }

  @override
  Widget build(BuildContext context) {
    // Escape and the back gesture go back a step from a node that is looked at (not while this view is kept out of sight)
    final seen = TickerMode.valuesOf(context).enabled;
    return PopScope(
      canPop: _trail.isEmpty || !seen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && seen && _trail.isNotEmpty) _focusBack();
      },
      child: CallbackShortcuts(
        bindings: {if (_trail.isNotEmpty) const SingleActivator(LogicalKeyboardKey.escape): _focusBack},
        child: Focus(focusNode: _keys, includeSemantics: false, child: _screen(context)),
      ),
    );
  }

  Widget _screen(BuildContext context) {
    final graph = _graph;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Graph'),
        actions: [
          // (in front of any graph: the one to be made next may need a model, and says "with the arrows above" when there is none)
          if (widget.service.enabled() && widget.service.ai != null && widget.service.ai!.providers.length > 1)
            PopupMenuButton<String>(
              key: const ValueKey('graph-provider'),
              tooltip: switch (_mode) {
                'concepts' => tr('Who reads the notes for concepts (the model is chosen in the Settings)'),
                'facts' => tr('Who writes the facts (the model is chosen in the Settings)'),
                _ => tr('Which AI model is used (the model is chosen in the Settings)'),
              },
              icon: const Icon(Symbols.swap_horiz),
              enabled: !_generating,
              onSelected: widget.service.ai!.chooseProvider,
              itemBuilder: (context) => [
                for (final p in widget.service.ai!.providers)
                  CheckedPopupMenuItem(value: p.id, checked: p.id == widget.service.ai!.provider?.id, enabled: p.state != ProviderState.unavailable, child: Text(p.label)),
              ],
            ),
          if (widget.pinned && _saved != null) _graphMenu(_saved!),
          // (a graph tab has no strip of graphs with its "+": the new graph gets a tab of its own)
          if (widget.pinned && widget.service.graphs.isNotEmpty)
            widget.service.enabled()
                ? IconButton(key: const ValueKey('graph-new'), tooltip: tr('Make a new graph'), icon: const Icon(Symbols.add), onPressed: _generating ? null : _generate)
                : IconButton(key: const ValueKey('graph-new-blank'), tooltip: tr('New blank graph'), icon: const Icon(Symbols.add), onPressed: _blank),
          if (widget.service.graphs.isNotEmpty)
            IconButton(key: const ValueKey('graph-library'), tooltip: tr('Graph library'), icon: const Icon(Symbols.collections_bookmark), onPressed: _openLibrary),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator.adaptive())
          : Appear(rise: 0, child: Column(
              children: [
                if (!widget.pinned && widget.service.graphs.isNotEmpty) _tabs(context),
                if (_generating || widget.service.graphs.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  // (a row that wraps: the buttons do not fit side by side on a phone, or with big text)
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (_generating)
                          TextButton.icon(key: const ValueKey('graph-stop'), onPressed: widget.service.stop, icon: const Icon(Symbols.stop), label: const Text('Stop'))
                        else if (widget.service.graphs.isEmpty) ...[
                          if (widget.service.enabled())
                            FilledButton.icon(
                              key: const ValueKey('graph-generate'),
                              onPressed: _generate,
                              icon: const Icon(Symbols.hub, size: 18),
                              label: const Text( 'Generate graph'),
                            ),
                          OutlinedButton.icon(key: const ValueKey('graph-blank'), onPressed: _blank, icon: const Icon(Symbols.edit, size: 18), label: const Text('New blank graph')),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_generating)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinearProgressIndicator(value: _done),
                        const SizedBox(height: 4),
                        Text.verbatim(
                          _what,
                          key: const ValueKey('graph-progress'),
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                if (_mode != 'notes' && widget.service.enabled() && graph?.embedder != manualEmbedder)
                  ListenableBuilder(
                    listenable: widget.service.ai ?? widget.service,
                    builder: (context, _) => Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text.verbatim(
                          _mode == 'concepts'
                              ? widget.service.canWrite ? tr('Concepts are found by: {model}', {'model': widget.service.writerName}) : tr('No AI model is ready to find the concepts.')
                              : widget.service.canWrite ? tr('Facts are written by: {model}', {'model': widget.service.writerName}) : tr('No AI model is ready to write the facts.'),
                          key: const ValueKey('graph-writer'),
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ),
                  ),
                if (!_generating && widget.service.notice != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: Text.verbatim(
                      widget.service.notice!,
                      key: const ValueKey('graph-notice'),
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ),
                _updateLine(context),
                if (_problem != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text.verbatim(
                      _problem!,
                      key: const ValueKey('graph-problem'),
                      style: TextStyle(color: scheme.error),
                    ),
                  ),
                Expanded(child: _id != null && !_graphs.containsKey(_id)
                      ? const Center(
                          child: CircularProgressIndicator.adaptive(),
                        )
                      // (faded in when another picture comes, not at every edit)
                      : FadeOnChange(token: (_id, graph?.builtAt), child: graph == null || !_shows(graph) ? _empty(context) : _body(context, graph))),
              ],
            )),
    );
  }

  /// Whether there is a picture to show, or something to do with it.
  bool _shows(KnowledgeGraph g) {
    final r = _editor.results[_id];
    return !g.isEmpty || _editor.editing || (r != null && (r.unmatched.isNotEmpty || r.hidden.isNotEmpty));
  }

  Widget _empty(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.hub, size: 28, color: scheme.onSurfaceVariant),
              const SizedBox(height: 12),
              Text.verbatim(
                tr(
                    _graph?.embedder == manualEmbedder
                        ? 'This graph is empty.'
                        : !widget.service.enabled() && widget.service.graphs.isEmpty
                        ? 'No graphs yet. You can make a blank one and fill it by hand.'
                        : widget.service.graphs.isEmpty
                        ? 'A graph shows what your notes say, grouped by topic (facts), the ideas in them and how they hang together (concepts), or which notes belong together (notes). Making one reads all notes, so it is not made on its own; each one is kept as a tab.'
                        :
                  _mode == 'concepts'
                      ? 'The graph of concepts shows the ideas in your notes and how they hang together. An AI model reads the notes to make it, so it is not made on its own.'
                      : _mode == 'facts'
                      ? 'The graph of facts shows what your notes say, grouped by topic. Making it reads all notes, so it is not made on its own.'
                      : 'The graph of notes shows which notes belong together and which link to each other. It is not made on its own.',
                ),
                textAlign: TextAlign.center,
                key: const ValueKey('graph-empty'),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              if (_graph != null && _id != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: FilledButton.icon(
                    key: const ValueKey('graph-empty-add'),
                    onPressed: () {
                      _editor.setEditing(true);
                      unawaited(_addNode());
                    },
                    icon: const Icon(Symbols.add_circle, size: 18),
                    label: const Text('Add a node'),
                  ),
                ),
            ],
          ),
        )),
      ),
    );
  }

  Widget _body(BuildContext context, KnowledgeGraph graph) {
    final scheme = Theme.of(context).colorScheme;
    // (the filter or an edit took away the node that was looked at)
    if (_trail.isNotEmpty && !graph.nodes.indexed.any((n) => n.$2.id == _trail.last && _through(graph).shows(n.$1))) {
      _trail.clear();
      _before = null;
      _fittedFor = null;
    }
    final lit = _standOut(graph);
    final matches = _lit(graph);
    final phone = MediaQuery.sizeOf(context).width < 700;
    final main = Expanded(
          flex: 3,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        key: const ValueKey('graph-search'),
                        controller: _search,
                        onChanged: (_) {
                          if (_trail.isNotEmpty) _closeFocus();
                          setState(() => _needsOf = null);
                        },
                        onSubmitted: (_) => _goToFirstMatch(graph),
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Symbols.search, size: 18),
                          suffixText: _search.text.trim().isEmpty ? null : trCount(matches?.length ?? 0, '{n} match', '{n} matches'),
                          hintText: tr('Find in the graph'),
                          isDense: true,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // (it gives way on a phone, where the buttons need the room)
                    Flexible(
                      child: Text.verbatim(
                        '${trCount(_through(graph).count(graph), '{n} node', '{n} nodes')}${_filter.narrows ? ' / ${graph.nodes.length}' : ''}  -  ${trCount(graph.clusters.length, '{n} topic', '{n} topics')}  -  ${agoText(graph.builtAt)}',
                        maxLines: phone ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('graph-edit'),
                      tooltip: tr('Edit the graph'),
                      isSelected: _editor.editing,
                      icon: const Icon(Symbols.edit),
                      onPressed: () {
                        _dropFocus();
                        _editor.setEditing(!_editor.editing);
                      },
                    ),
                    if (graph.edges.any((e) => e.kind == GraphEdgeKind.contradicts))
                      IconButton(
                        key: const ValueKey('graph-clashes'),
                        tooltip: tr('Facts that disagree'),
                        icon: Badge(label: Text.verbatim('${graph.edges.where((e) => e.kind == GraphEdgeKind.contradicts).length}'), child: Icon(Symbols.warning_amber_rounded, color: scheme.error)),
                        onPressed: () => _clashDialog(graph),
                      ),
                    IconButton(
                      key: const ValueKey('graph-filter'),
                      tooltip: tr('Filter the graph'),
                      icon: Badge(isLabelVisible: _filter.active, label: Text.verbatim('${_filter.count}'), child: const Icon(Symbols.filter_list)),
                      onPressed: () => _filterDialog(graph),
                    ),
                    if (widget.masteryService != null)
                      IconButton(
                        key: const ValueKey('graph-lens'),
                        tooltip: tr('What I know'),
                        isSelected: _lens,
                        icon: const Icon(Symbols.school),
                        onPressed: () => setState(() => _lens = !_lens),
                      ),
                    IconButton(
                      tooltip: tr('Show everything'),
                      icon: const Icon(Symbols.fit_screen),
                      onPressed: () => setState(() {
                        if (_trail.isNotEmpty) _selected = null;
                        _needsOf = null;
                        _trail.clear();
                        _before = null;
                        _opened = false;
                        _fittedFor = null;
                        _glide.stop();
                      }),
                    ),
                  ],
                ),
              ),
              if (_editor.editing && _id != null) GraphEditBar(editor: _editor, graphId: _id!, onAddNode: () => _addNode()),
              if (_id != null) GraphUnmatchedBanner(editor: _editor, graphId: _id!),
              if (_lens && widget.masteryService != null) _lensBar(context),
              if (_activeCompare != null) _compareBanner(context, graph, _activeCompare!),
              if (graph.embedder == 'lexical')
                // (the picture says how it was made; whether the model is there now is asked again when the model's state changes)
                ListenableBuilder(
                  listenable: (widget.service.embedder is Listenable ? widget.service.embedder as Listenable : null) ?? widget.service,
                  builder: (context, _) {
                    final now = widget.service.hasSentenceModel;
                    return Container(
                      key: ValueKey(now ? 'graph-lexical-stale' : 'graph-lexical'),
                      margin: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                      padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 4, 4),
                      decoration: BoxDecoration(color: scheme.tertiaryContainer, borderRadius: BorderRadius.circular(8)),
                      child: Row(children: [
                        Icon(Symbols.info, size: 16, color: scheme.onTertiaryContainer),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr(now
                                ? 'This graph was made before the sentence model was installed, so its topics follow shared words. Make it again to use the model.'
                                : 'Made from the words alone, so topics follow shared words, not meaning. Install the sentence model (Settings, AI and models) and make the graph again for better topics.'),
                            style: TextStyle(fontSize: 12, color: scheme.onTertiaryContainer),
                          ),
                        ),
                        if (now && _saved != null && widget.service.enabled())
                          TextButton(key: const ValueKey('graph-lexical-again'), onPressed: _generating ? null : () => _generate(again: _saved), child: Text(tr('Generate again'))),
                      ]),
                    );
                  },
                ),
              Expanded(child: _canvas(context, graph, lit)),
            ],
          ),
        );
    // a phone has no room beside the picture: what is known about the chosen note goes under it
    if (phone) return Column(children: [main, const Divider(height: 1), Expanded(flex: 2, child: _side(context, graph))]);
    return Row(children: [main, const VerticalDivider(width: 1), SizedBox(width: 300, child: _side(context, graph))]);
  }

  Widget _canvas(BuildContext context, KnowledgeGraph g, Set<int>? lit) {
    return LayoutBuilder(
      builder: (context, box) {
        _viewport = box.biggest;
        if (_viewOf != _id) {
          // (another graph came to the front from outside: what was looked at in the last one is not in it)
          if (_viewOf != null) {
            _trail.clear();
            _before = null;
            _opened = false;
            _fittedFor = null;
          }
          _viewOf = _id;
        }
        final overview = _overview = _overviewOf(g, box.biggest);
        final none = g.nodes.isEmpty;
        var minX = none ? -320.0 : g.nodes.map((n) => n.x).reduce(math.min) - 80, maxX = none ? 320.0 : g.nodes.map((n) => n.x).reduce(math.max) + 80;
        var minY = none ? -240.0 : g.nodes.map((n) => n.y).reduce(math.min) - 80, maxY = none ? 240.0 : g.nodes.map((n) => n.y).reduce(math.max) + 80;
        if (overview != null) {
          // (the bubbles belong to the picture too, or a tap on one outside the nodes would not arrive)
          minX = math.min(minX, overview.left);
          maxX = math.max(maxX, overview.right);
          minY = math.min(minY, overview.top);
          maxY = math.max(maxY, overview.bottom);
          _fitScale = math.min(box.maxWidth / (overview.right - overview.left), box.maxHeight / (overview.bottom - overview.top)).clamp(0.05, 2.0);
        }
        final size = Size(maxX - minX, maxY - minY);
        final origin = Offset(minX, minY);
        // (an edit can move the corner of the picture: what is on screen stays where it is)
        final shift = _originOf == _id && _fittedFor != null ? origin - _origin : Offset.zero;
        _origin = origin;
        _originOf = _id;
        // (not fitted anew for the bar of the editing tools, or what is being placed would jump)
        if (_fittedFor == null || (_fittedFor != box.biggest && !_editor.editing)) {
          final around = _trail.isEmpty ? null : _over(g, _viewed(g).nodes ?? const <int>{}, top: Paper.rowHeight);
          if (around != null) {
            _glide.stop();
            _jump(around);
          } else if (overview != null && !_opened) {
            final middle = Offset((overview.left + overview.right) / 2, (overview.top + overview.bottom) / 2) - origin;
            _jump(Matrix4.identity()
              ..translateByDouble(box.maxWidth / 2 - middle.dx * _fitScale, box.maxHeight / 2 - middle.dy * _fitScale, 0, 1)
              ..scaleByDouble(_fitScale, _fitScale, 1, 1));
          } else if (_fittedFor == null || overview == null) {
            // (nodes that were opened from an overview are not thrown back when the room changes)
            final scale = math.min(box.maxWidth / size.width, box.maxHeight / size.height).clamp(0.05, 2.0);
            _jump(Matrix4.identity()
              ..translateByDouble((box.maxWidth - size.width * scale) / 2, (box.maxHeight - size.height * scale) / 2, 0, 1)
              ..scaleByDouble(scale, scale, 1, 1));
          }
          _fittedFor = box.biggest;
        } else if (shift != Offset.zero) {
          _jump(_controller.value.clone()..translateByDouble(shift.dx, shift.dy, 0, 1));
        }
        if (_pendingTopic case final topic?) {
          _pendingTopic = null;
          if (overview != null) {
            final f = _through(g);
            final to = _over(g, [for (var i = 0; i < g.nodes.length; i++) if (f.shows(i) && g.nodes[i].cluster == topic) i]);
            _opened = true;
            _openedAt = to?.entry(0, 0) ?? _fitScale * 2;
            if (to != null) _jump(to);
          }
        }
        final far = overview != null && !_opened && _trail.isEmpty;
        final view = InteractiveViewer(
            key: const ValueKey('graph-canvas'),
            transformationController: _controller,
            constrained: false,
            minScale: 0.05,
            maxScale: 8,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            onInteractionStart: (_) => _glide.stop(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) {
                final p = d.localPosition + origin;
                if (far) return _tapOverview(g, overview, p);
                final at = _hit(g, p);
                final id = _id;
                if (_editor.linking && at != null && id != null) unawaited(_editor.tapLink(context, id, g.nodes[at]));
                if (at != null && _canFocus) return _focusOn(g, at);
                if (_trail.isEmpty) {
                  setState(() {
                    _needsOf = null;
                    _selected = at;
                  });
                }
              },
              // (the nodes are the items of a list for a screen reader: see [_nodeItems])
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                role: SemanticsRole.list,
                label: far ? trCount(overview.bubbles.length, 'Graph, {n} topic', 'Graph, {n} topics') : trCount(_viewed(g).count(g), 'Graph, {n} node', 'Graph, {n} nodes'),
                child: _draggable(g, origin, Stack(
                  clipBehavior: Clip.none,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        size: size,
                        painter: far ? _overviewPainter(context, g, overview, origin) : GraphPainter(chain: _chainLines(g), nodeTint: _chainTint(context, g), g, _viewed(g), origin, _controller, _selected, lit, Theme.of(context).colorScheme, Theme.of(context).brightness, viewport: box.biggest, labels: _labelCache, tint: _lensOf(context, g)?.tint, faded: _lensOf(context, g)?.faded, added: _activeCompare == null ? null : _shownOf(g, _activeCompare!.now, _activeCompare!.diff.added), changed: _activeCompare == null ? null : _shownOf(g, _activeCompare!.now, _activeCompare!.diff.changed), moves: _editor.moves, line: _editor.line, linkFrom: _editor.linkFrom, edges: _drawn(g), around: _trail.isNotEmpty, trueScale: _trail.isNotEmpty || overview != null),
                      ),
                    ),
                    ...far ? _bubbleItems(g, overview, origin) : _nodeItems(g, origin),
                  ],
                )),
              ),
            ),
        );
        // (the same tree with and without the bar, so that the picture keeps its state)
        return Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: !_editor.editing
                  ? view
                  : GraphAddGestures(
                      isEmpty: (local) => !_editor.linking && _hit(g, _controller.toScene(local) + _origin) == null,
                      onAdd: (local) => unawaited(_addNode(at: _controller.toScene(local) + _origin)),
                      child: view,
                    ),
            ),
            if (_trail.isNotEmpty) Positioned(left: Paper.gapM, right: Paper.gapM, top: Paper.gapS, child: _focusBar(context, g)),
          ],
        );
      },
    );
  }

  /// A tap on the overview: a bubble opens its topic, a loose dot is looked at.
  void _tapOverview(KnowledgeGraph g, GraphOverview overview, Offset p) {
    for (final b in overview.bubbles) {
      if ((Offset(b.x, b.y) - p).distance <= b.radius) return _openTopic(g, b.topic);
    }
    final reach = 12 / _controller.value.entry(0, 0);
    for (final i in overview.loose) {
      if ((Offset(g.nodes[i].x, g.nodes[i].y) - p).distance <= reach) return _canFocus ? _focusOn(g, i) : setState(() => _selected = i);
    }
    setState(() => _selected = null);
  }

  CustomPainter _overviewPainter(BuildContext context, KnowledgeGraph g, GraphOverview overview, Offset origin) {
    final theme = Theme.of(context);
    final matches = _lit(g);
    final searching = _search.text.trim().isNotEmpty;
    final compare = _activeCompare;
    final added = compare == null ? const <int>{} : _shownOf(g, compare.now, compare.diff.added);
    final changed = compare == null ? const <int>{} : _shownOf(g, compare.now, compare.diff.changed);
    final dark = theme.brightness == Brightness.dark;
    final notes = <String>[], rings = <int, Color>{};
    for (final b in overview.bubbles) {
      final found = searching ? b.members.where(matches!.contains).length : 0;
      final fresh = b.members.where(added.contains).length, other = b.members.where(changed.contains).length;
      notes.add([
        searching ? trCount(found, '{n} match', '{n} matches') : trCount(b.members.length, '{n} node', '{n} nodes'),
        if (fresh > 0) tr('{n} added', {'n': fresh}),
        if (other > 0) tr('{n} changed', {'n': other}),
      ].join(' · '));
      if (fresh > 0) {
        rings[b.topic] = dark ? const Color(0xFF5BD68A) : const Color(0xFF1E8E4E);
      } else if (other > 0) {
        rings[b.topic] = dark ? const Color(0xFFFFC53D) : const Color(0xFFC47F00);
      }
    }
    final lens = _lensOf(context, g);
    return GraphOverviewPainter(g, overview, origin, _controller, theme.colorScheme, theme.brightness,
        style: theme.textTheme.labelMedium ?? const TextStyle(),
        labels: _labelCache,
        notes: notes,
        tint: lens?.tint,
        faded: lens?.faded,
        litTopics: matches == null ? null : {for (final i in matches) g.nodes[i].cluster},
        litNodes: matches,
        rings: rings);
  }

  /// The topics as the items of a list for a screen reader, over their bubbles.
  List<Widget> _bubbleItems(KnowledgeGraph g, GraphOverview overview, Offset origin) {
    if (!SemanticsBinding.instance.semanticsEnabled) return const [];
    return [
      for (final b in overview.bubbles)
        Positioned.fromRect(
          key: ValueKey('graph-bubble-${b.topic}'),
          rect: Rect.fromCircle(center: Offset(b.x, b.y) - origin, radius: b.radius),
          child: Semantics(
            role: SemanticsRole.listItem,
            container: true,
            button: true,
            selected: _topic == b.topic,
            label: '${g.clusters[b.topic].label}, ${trCount(b.members.length, '{n} node', '{n} nodes')}',
            onTap: () => _openTopic(g, b.topic),
            child: const SizedBox.expand(),
          ),
        ),
    ];
  }

  /// Over the picture while a node is looked at: back, the way that led here, how far around is shown, and close.
  Widget _focusBar(BuildContext context, KnowledgeGraph g) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final byId = {for (final n in g.nodes) n.id: n};
    String name(String id) {
      final n = byId[id];
      if (n == null) return '';
      return n.label.isNotEmpty ? n.label : (_noteTitles[n.noteId] ?? tr('another note'));
    }

    final corners = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Paper.radius));
    return Material(
      key: const ValueKey('graph-focus-bar'),
      color: scheme.surface,
      shape: corners.copyWith(side: BorderSide(color: scheme.outlineVariant)),
      child: Row(children: [
        IconButton(key: const ValueKey('graph-focus-back'), tooltip: tr('Back'), icon: const Icon(Symbols.arrow_back, size: 18), onPressed: _focusBack),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true, // (the end of the way stays in view)
            child: Row(children: [
              for (var k = 0; k < _trail.length; k++) ...[
                if (k > 0) Icon(Symbols.chevron_right, size: 14, color: scheme.onSurfaceVariant),
                TextButton(
                  key: ValueKey('graph-focus-trail-$k'),
                  onPressed: k == _trail.length - 1 ? null : () => _focusTo(k),
                  child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 140), child: Text.verbatim(name(_trail[k]), maxLines: 1, overflow: TextOverflow.ellipsis)),
                ),
              ],
            ]),
          ),
        ),
        SegmentedButton<int>(
          key: const ValueKey('graph-focus-steps'),
          showSelectedIcon: false,
          style: ButtonStyle(visualDensity: VisualDensity.compact, shape: WidgetStatePropertyAll(corners)),
          segments: [
            ButtonSegment(value: 1, label: Text.verbatim('1'), tooltip: tr('1 step')),
            ButtonSegment(value: 2, label: Text.verbatim('2'), tooltip: tr('2 steps')),
          ],
          selected: {_steps},
          onSelectionChanged: (v) {
            setState(() => _steps = v.first);
            _fitAround(g);
          },
        ),
        IconButton(key: const ValueKey('graph-focus-close'), tooltip: tr('Close'), icon: const Icon(Symbols.close, size: 18), onPressed: _closeFocus),
      ]),
    );
  }

  /// The picture [child] with its nodes to be dragged, while editing.
  Widget _draggable(KnowledgeGraph g, Offset origin, Widget child) {
    final id = _id;
    if (!_editor.editing || id == null) return child;
    var from = Offset.zero;
    return GraphNodeDrag(
      onNode: (local) => _hit(g, local + origin) != null,
      onStart: (local) {
        from = local + origin;
        final at = _hit(g, from);
        if (at != null) _editor.dragStart(g.nodes[at], from);
      },
      onUpdate: _editor.dragBy,
      onEnd: () => unawaited(_editor.dragEnd(context, id, (p) {
        final at = _hit(g, p);
        return at == null ? null : g.nodes[at];
      })),
      child: child,
    );
  }

  /// The most nodes a screen reader is told of (the biggest first): a graph of thousands would make a list nobody can use.
  static const _readableNodes = 400;

  /// The nodes as the items of a list for a screen reader, each over its place on the picture: its label and how many links it has;
  /// a tap by the reader is a tap on the node.
  List<Widget> _nodeItems(KnowledgeGraph g, Offset origin) {
    if (!SemanticsBinding.instance.semanticsEnabled) return const []; // (nothing to build when no screen reader is on)
    final f = _viewed(g);
    final links = List<int>.filled(g.nodes.length, 0), relations = List<int>.filled(g.nodes.length, 0);
    for (final e in f.edges) {
      links[e.a]++;
      links[e.b]++;
      relations[e.a] += e.relations.length;
      relations[e.b] += e.relations.length;
    }
    final shown = [for (var i = 0; i < g.nodes.length; i++) if (f.shows(i)) i]..sort((a, b) => g.nodes[b].size.compareTo(g.nodes[a].size));
    return [
      for (final i in shown.take(_readableNodes))
        Positioned.fromRect(
          key: ValueKey('graph-node-${g.nodes[i].id}'),
          rect: Rect.fromCircle(center: Offset(g.nodes[i].x, g.nodes[i].y) - origin, radius: 5.0 * g.nodes[i].size + 8),
          child: Semantics(
            role: SemanticsRole.listItem,
            container: true,
            button: true,
            selected: _selected == i,
            label: g.nodes[i].kind == GraphNodeKind.concept
                ? '${g.nodes[i].label}, ${conceptKindName(g.nodes[i].tag)}, ${trCount(relations[i], '{n} relation', '{n} relations')}'
                : '${g.nodes[i].label}, ${trCount(links[i], '{n} link', '{n} links')}',
            onTap: () => _canFocus
                ? _focusOn(g, i)
                : setState(() {
                    _needsOf = null;
                    _selected = i;
                  }),
            child: const SizedBox.expand(),
          ),
        ),
    ];
  }

  int? _hit(KnowledgeGraph g, Offset p) {
    final scale = _controller.value.getMaxScaleOnAxis();
    final grid = _gridFor(g);
    final pad = 8 / scale;
    final candidates = grid.query(p.dx, p.dy, grid.maxNodeRadius + pad);
    int? best;
    var bestDistance = double.infinity;
    final f = _viewed(g);
    for (final i in candidates) {
      if (!f.shows(i)) continue;
      final n = g.nodes[i];
      final d = (Offset(n.x, n.y) - p).distance;
      final reach = 5.0 * n.size + pad;
      if (d <= reach && (d < bestDistance || (d == bestDistance && (best == null || i < best)))) {
        best = i;
        bestDistance = d;
      }
    }
    return best;
  }

}
