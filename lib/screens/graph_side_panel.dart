part of 'graph_view.dart';
// (an extension may not call setState by the analyzer's rule, though this one is a piece of the state itself)
// ignore_for_file: invalid_use_of_protected_member

/// The panel beside the picture (under it on a phone): what the chosen node says and what it is joined to, else the topics. It is part of
/// the view's state, not a widget of its own: it reads and changes what is chosen there, and would need some twenty things handed to it.
extension _GraphSidePanel on _GraphViewState {
  /// Opens a note where [statements] were taken from: the handwriting that says one of them is outlined, else it opens at the page.
  Future<void> _showInNote(String noteId, int? page, Iterable<String> statements) async {
    final show = widget.onOpenCited;
    if (show == null) return widget.onOpen(noteId, page);
    final g = _graph;
    final ink = await widget.service.inkFor(noteId, page, statements, through: g == null || page == null ? null : nextFactPage(g, noteId, page));
    if (mounted) show(noteId, ink?.page ?? page, quote: ink?.text);
  }

  /// The most places a topic lists before "Show all".
  static const _fewPlaces = 5;

  /// The places in the notes that topic [cluster] rests on, each with a way there.
  List<Widget> _citedPlaces(BuildContext context, KnowledgeGraph g, int cluster) {
    final spots = citedSpotsOf(g, cluster, _noteTitles);
    if (spots.isEmpty) return const [];
    final faint = Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return [
      Padding(padding: const EdgeInsets.only(top: 8), child: Text('Cited places', style: faint)),
      for (final s in _allPlacesOf == cluster ? spots : spots.take(_fewPlaces))
        Padding(
          key: ValueKey('graph-place-${s.noteId}-${s.page}'),
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.verbatim([_noteTitles[s.noteId] ?? tr('another note'), if (s.page != null) tr('Page {n}', {'n': s.page! + 1})].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
              if (g.kind.studied) Text.verbatim(s.nodes.map((n) => n.label).join(', '), maxLines: 2, overflow: TextOverflow.ellipsis, style: faint),
              TextButton.icon(
                key: ValueKey('graph-show-${s.noteId}-${s.page}'),
                onPressed: () => _showInNote(s.noteId, s.page, [
                  if (g.kind == GraphMode.facts) for (final n in s.nodes) n.detail,
                  // (of concepts it is the definitions and relations stated there, not the words the nodes were given)
                  if (g.kind == GraphMode.concepts) for (final said in g.statements(cluster)) if (said.noteId == s.noteId && said.page == s.page) said.sentence,
                ]),
                icon: const Icon(Symbols.open_in_new, size: 16),
                label: const Text('Show in note'),
              ),
            ],
          ),
        ),
      if (_allPlacesOf != cluster && spots.length > _fewPlaces)
        Align(alignment: AlignmentDirectional.centerStart, child: TextButton(key: const ValueKey('graph-places-all'), onPressed: () => setState(() => _allPlacesOf = cluster), child: const Text('Show all'))),
    ];
  }

  /// What is known of a topic, in the side panel: its recall and cards, where it is in the plans, and the cards due to go through.
  Widget _knowledge(BuildContext context, KnowledgeGraph g, int cluster) {
    final index = _index;
    if (index == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final today = _now();
    final places = MasteryIndex.placesOfTopic(g, cluster);
    final m = index.recallAt(places, today);
    final plan = _plan;
    final atExam = plan == null ? null : index.recallAt(places, DateUtils.dateOnly(plan.exam));
    final tp = _placesOf(g);
    final inPlans = [
      for (final p in _plans)
        if (tp.unitsOf(cluster, [for (final u in p.units) if (u.included) u]) case final units when units.isNotEmpty) (p, units),
    ];
    final due = widget.cards == null ? const <String>{} : index.dueCardIds(places, today);
    return Column(key: const ValueKey('graph-knowledge'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: recallColor(m.recall, theme.colorScheme, theme.brightness), shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Expanded(child: Text.verbatim(masteryLine(m), key: const ValueKey('graph-recall'), style: theme.textTheme.bodySmall)),
      ]),
      if (plan != null && atExam != null)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text.verbatim(
            atExam.recall == null ? tr('On the exam day of {plan}: not tested yet', {'plan': plan.name}) : tr('On the exam day of {plan}: {r} %', {'plan': plan.name, 'r': (atExam.recall! * 100).round()}),
            key: const ValueKey('graph-recall-exam'),
            style: theme.textTheme.bodySmall,
          ),
        ),
      for (final (p, units) in inPlans)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text.verbatim(tr('In plan {plan}: {part}', {'plan': p.name, 'part': units.map((u) => u.title).join(', ')}), key: ValueKey('graph-in-plan-${p.id}'), style: theme.textTheme.bodySmall),
        ),
      if (due.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: FilledButton.tonalIcon(
            key: const ValueKey('graph-review-due'),
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ReviewScreen(cards: widget.cards!, cardIds: due, clock: widget.clock))),
            icon: const Icon(Symbols.style, size: 16),
            label: Text('Review due'),
          ),
        ),
    ]);
  }

  /// The facts of a topic (or of all of the graph when [cluster] is null), as the study tools read them.
  List<StudyFact> _factsOf(KnowledgeGraph g, int? cluster) => graphStudyFacts(g, cluster);

  Widget _studyButtons(KnowledgeGraph g, int? cluster, String title) {
    if (!g.kind.studied || !widget.service.enabled()) return const SizedBox.shrink();
    final facts = _factsOf(g, cluster);
    if (facts.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (tool, icon, label) in [
          (StudyTool.cards, Symbols.style, 'Flashcards'),
          (StudyTool.quiz, Symbols.quiz, 'Quiz'),
        ])
          OutlinedButton.icon(
            key: ValueKey('graph-study-${tool.name}'),
            onPressed: () => showGraphStudy(context, service: widget.service, cards: widget.cards, mastery: widget.mastery, title: title, facts: facts, tool: tool),
            icon: Icon(icon, size: 16),
            label: Text(label),
          ),
        // (a question about the topic goes to the assistant, which answers from the notes and shows where)
        if (widget.onAsk != null)
          OutlinedButton.icon(
            key: const ValueKey('graph-study-ask'),
            onPressed: () => widget.onAsk!(title),
            icon: const Icon(Symbols.auto_awesome, size: 16),
            label: const Text('Ask the assistant'),
          ),
      ],
    );
  }

  static final _joinReasons = Expando<JoinReasons>();

  /// The nodes joined to node [i], each with the line that joins them: what was written down (a link, a shared source, a clash, the person's
  /// own link) before what was only worked out, and the strongest lines first.
  List<(int, GraphEdge)> _joinedTo(KnowledgeGraph g, int i) {
    const written = {GraphEdgeKind.link, GraphEdgeKind.cites, GraphEdgeKind.contradicts, GraphEdgeKind.user};
    final edges = [for (final e in _through(g).edges) if (e.a == i || e.b == i) e];
    final order = [for (var k = 0; k < edges.length; k++) k]..sort((x, y) {
      final a = edges[x], b = edges[y];
      var c = (written.contains(a.kind) ? 0 : 1).compareTo(written.contains(b.kind) ? 0 : 1);
      if (c == 0) c = b.weight.compareTo(a.weight);
      return c != 0 ? c : x.compareTo(y);
    });
    return [for (final k in order) (edges[k].a == i ? edges[k].b : edges[k].a, edges[k])];
  }

  /// Why two nodes are joined, in words.
  String _reasonLine(JoinReason r) => switch (r.kind) {
        JoinKind.sharedWords => tr('Both mention {words}', {'words': r.words.join(', ')}),
        JoinKind.similarMeaning => tr('Similar meaning'),
        JoinKind.linked => tr('Linked in the note'),
        JoinKind.sameSource => tr('Same source cited'),
        JoinKind.differentNumbers => tr('Different numbers'),
        JoinKind.userLink => tr('Link you added'),
        JoinKind.inTopic => tr('In this topic'),
        JoinKind.fromNote => tr('Taken from this note'),
        JoinKind.stated => lineLabel(r.relations),
      };

  Widget _side(BuildContext context, KnowledgeGraph g) {
    final scheme = Theme.of(context).colorScheme;
    final chain = _chain(g);
    if (chain != null) return _needsList(context, g, chain);
    final i = _selected;
    if (i != null && i < g.nodes.length) {
      final n = g.nodes[i];
      final concept = n.kind == GraphNodeKind.concept;
      // (the relations of a concept have a list of their own, above)
      final neighbours = [for (final x in _joinedTo(g, i)) if (!concept || x.$2.relations.isEmpty) x];
      final reasons = _joinReasons[g] ??= JoinReasons(g);
      return ListView(
        key: const ValueKey('graph-details'),
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(child: Text.verbatim(n.label, style: Theme.of(context).textTheme.titleMedium)),
              IconButton(tooltip: tr('Close'), icon: const Icon(Symbols.close, size: 18), onPressed: () => _trail.isEmpty ? setState(() => _selected = null) : _closeFocus()),
            ],
          ),
          if (n.tag != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Chip(label: Text.verbatim(concept ? conceptKindName(n.tag) : n.tag!), visualDensity: VisualDensity.compact),
            ),
          if (n.detail.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: SelectableText(n.detail)),
          if (concept && n.aliases.isNotEmpty) Text.verbatim(tr('Also called: {names}', {'names': n.aliases.join(', ')}), key: const ValueKey('graph-aliases'), style: Theme.of(context).textTheme.bodySmall),
          for (final e in g.edges)
            if (e.kind == GraphEdgeKind.contradicts && (e.a == i || e.b == i))
              Card(
                key: const ValueKey('graph-clash'),
                color: scheme.errorContainer,
                child: ListTile(
                  dense: true,
                  leading: Icon(Symbols.warning_amber_rounded, color: scheme.error),
                  title: Text(tr('Says something else in {note}', {'note': _noteTitles[g.nodes[e.a == i ? e.b : e.a].noteId] ?? tr('another note')})),
                  subtitle: Text.verbatim(g.nodes[e.a == i ? e.b : e.a].detail, maxLines: 4, overflow: TextOverflow.ellipsis),
                  onTap: () => _select(g, e.a == i ? e.b : e.a),
                ),
              ),
          if (n.cluster >= 0 && n.cluster < g.clusters.length)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text.verbatim('${tr('Topic')}: ${g.clusters[n.cluster].label}', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
            ),
          if (_editor.editing && _id != null) GraphNodeEditActions(editor: _editor, graphId: _id!, node: n, onSelect: _selectNode),
          if (n.noteId != null)
            FilledButton.tonalIcon(
              key: const ValueKey('graph-open-note'),
              onPressed: () => _showInNote(n.noteId!, n.page, [
                if (n.kind == GraphNodeKind.fact) n.detail,
                for (final p in n.places) if (p.noteId == n.noteId && p.page == n.page && p.quote.isNotEmpty) p.quote,
              ]),
              icon: const Icon(Symbols.open_in_new, size: 16),
              label: Text(n.page == null ? 'Open the note' : n.kind == GraphNodeKind.fact || concept ? 'Show in note' : 'Open the note at the page'),
            ),
          if (n.kind == GraphNodeKind.topic) FilledButton.tonal(onPressed: () => _showTopic(g, n.cluster), child: const Text('Show only this topic')),
          if (n.kind == GraphNodeKind.topic) Padding(padding: const EdgeInsets.only(top: 8), child: _knowledge(context, g, n.cluster)),
          if (n.kind == GraphNodeKind.topic) Padding(padding: const EdgeInsets.only(top: 8), child: _studyButtons(g, n.cluster, n.label)),
          if (n.kind == GraphNodeKind.topic) ..._citedPlaces(context, g, n.cluster),
          if (concept && hasPrerequisites(g.edges, i))
            Padding(
              padding: const EdgeInsets.only(top: Paper.gapM),
              child: OutlinedButton.icon(key: const ValueKey('graph-needs'), onPressed: () => _showNeeds(g, i), icon: const Icon(Symbols.stairs, size: 16), label: const Text('What do I need first?')),
            ),
          if (concept) ..._conceptRelations(context, g, i),
          if (neighbours.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(trCount(neighbours.length, 'Joined to {n} node', 'Joined to {n} nodes'), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
            // (while editing, all of them: each can be unlinked)
            for (final (j, e) in neighbours.take(_editor.editing ? 200 : 12))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(radius: 5, backgroundColor: graphClusterColor(g.nodes[j].cluster, Theme.of(context).brightness)),
                title: Text.verbatim(g.nodes[j].label, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text.verbatim(_reasonLine(reasons.of(e)), maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: _editor.editing && _id != null && n.kind != GraphNodeKind.topic && g.nodes[j].kind != GraphNodeKind.topic
                    ? IconButton(key: ValueKey('graph-unlink-${g.nodes[j].id}'), tooltip: tr('Remove this link'), icon: const Icon(Symbols.link_off, size: 18), onPressed: () => _editor.apply(context, _id!, (doc) => widget.service.edits.unlink(doc, n.id, g.nodes[j].id)))
                    : null,
                onTap: () => _select(g, j),
              ),
          ],
        ],
      );
    }
    return ListView(
      key: const ValueKey('graph-topics'),
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            Expanded(child: Text('Topics', style: Theme.of(context).textTheme.titleSmall)),
            if (_topic != null) TextButton(key: const ValueKey('graph-all-topics'), onPressed: () => setState(() => _topic = null), child: const Text('All')),
          ],
        ),
        if (_topic != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: _knowledge(context, g, _topic!)),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _studyButtons(g, _topic, _topic != null && _topic! < g.clusters.length ? g.clusters[_topic!].label : g.kind == GraphMode.concepts ? tr('All concepts') : tr('All facts')),
        ),
        for (final c in g.clusters.take(60)) ...[
          ListTile(
            key: ValueKey('graph-topic-${c.id}'),
            dense: true,
            selected: _topic == c.id,
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(radius: 6, backgroundColor: _lensOf(context, g)?.tint[c.id] ?? graphClusterColor(c.id, Theme.of(context).brightness)),
            title: Text.verbatim(c.label, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text.verbatim('${c.size}', style: TextStyle(color: scheme.onSurfaceVariant)),
              if (_editor.editing && _id != null) GraphTopicMenu(editor: _editor, graphId: _id!, cluster: c.id),
            ]),
            onTap: () => setState(() => _topic = _topic == c.id ? null : c.id),
          ),
          if (_topic == c.id) ..._citedPlaces(context, g, c.id),
        ],
      ],
    );
  }
}
