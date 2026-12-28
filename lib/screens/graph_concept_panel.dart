// ignore_for_file: invalid_use_of_protected_member
part of 'graph_view.dart';

/// What the side panel says of a concept: its relations with the words that state them, and what to learn before it.
extension _GraphConceptPanel on _GraphViewState {
  /// The most concepts a type of relation lists before "Show all".
  static const _fewEnds = 6;

  static final _chains = Expando<Map<String, Prerequisites>>();

  /// The learning order asked for, of the graph as it is now (null: none is shown).
  Prerequisites? _chain(KnowledgeGraph g) {
    final id = _needsOf;
    if (id == null || g.kind != GraphMode.concepts) return null;
    final known = (_chains[g] ??= {})[id];
    if (known != null) return known;
    final at = g.nodes.indexWhere((n) => n.id == id);
    return at < 0 ? null : _chains[g]![id] = prerequisitesOf(g.nodes, g.edges, at);
  }

  /// Shows what concept [i] needs, in the panel and in the picture.
  void _showNeeds(KnowledgeGraph g, int i) {
    _dropFocus();
    setState(() {
      _needsOf = g.nodes[i].id;
      _selected = i;
      _topic = null;
    });
    final to = _over(g, _chain(g)!.order);
    if (to == null) return;
    setState(() {
      _opened = true;
      _openedAt = to.entry(0, 0);
    });
    _moveTo(to);
  }

  /// Takes the line between [a] and [b] out of the graph (the edit that hides a line), with a way back.
  Future<void> _removeLine(KnowledgeGraph g, int a, int b) async {
    final id = _id;
    if (id == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final from = g.nodes[a].id, to = g.nodes[b].id;
    // (the line goes with everything on it: say so when that is more than the one the person was looking at)
    var relations = 0;
    for (final e in g.edges) {
      if ((e.a == a && e.b == b) || (e.a == b && e.b == a)) relations += e.relations.length;
    }
    await _editor.apply(context, id, (doc) => widget.service.edits.unlink(doc, from, to));
    if (!mounted || !_editor.canUndo(id)) return;
    messenger?.showSnackBar(SnackBar(
      content: Text.verbatim(trCount(relations, 'Link removed', 'Link removed, with all {n} relations')),
      persist: false,
      action: SnackBarAction(label: tr('Undo'), onPressed: () {
        if (mounted) unawaited(_editor.undo(context, id));
      }),
    ));
  }

  /// The words of a note that state something, where they are, and the way there.
  Widget _evidence(BuildContext context, GraphEvidence s, String id) {
    final theme = Theme.of(context);
    final faint = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.only(top: Paper.gapS),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (s.quote.isNotEmpty) Text.verbatim('"${s.quote}"', style: theme.textTheme.bodySmall),
          Text.verbatim([_noteTitles[s.noteId] ?? tr('another note'), if (s.page != null) tr('Page {n}', {'n': s.page! + 1})].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis, style: faint),
          TextButton.icon(
            key: ValueKey('graph-evidence-$id'),
            onPressed: () => _showInNote(s.noteId, s.page, [if (s.quote.isNotEmpty) s.quote]),
            icon: const Icon(Symbols.open_in_new, size: 16),
            label: const Text('Show in note'),
          ),
        ],
      ),
    );
  }

  /// The relations of concept [i], grouped by type and worded from its side.
  List<Widget> _conceptRelations(BuildContext context, KnowledgeGraph g, int i) {
    final theme = Theme.of(context);
    final n = g.nodes[i];
    final out = <Widget>[];
    for (final group in relationGroups(g, i, _through(g).edges)) {
      final key = '${n.id}-${group.kind.name}-${group.from ? 'from' : 'to'}';
      final all = _allShown.contains(key);
      out.add(Padding(
        padding: const EdgeInsets.only(top: Paper.gapL),
        child: Text.verbatim(group.heading, key: ValueKey('graph-relation-${group.kind.name}-${group.from ? 'from' : 'to'}'), style: theme.textTheme.titleSmall),
      ));
      for (final end in all ? group.ends : group.ends.take(_fewEnds)) {
        final other = g.nodes[end.other];
        final row = '$key-${other.id}';
        final every = _allShown.contains(row);
        out.add(ListTile(
          key: ValueKey('graph-end-$row'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(radius: 5, backgroundColor: graphClusterColor(other.cluster, theme.brightness)),
          title: Text.verbatim(other.label, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: _editor.editing && _id != null
              ? IconButton(key: ValueKey('graph-unlink-$row'), tooltip: tr('Remove this link'), icon: const Icon(Symbols.link_off, size: 18), onPressed: () => _removeLine(g, i, end.other))
              : null,
          onTap: () => _select(g, end.other),
        ));
        for (var k = 0; k < end.evidence.length && (every || k < 1); k++) {
          out.add(_evidence(context, end.evidence[k], '$row-$k'));
        }
        if (!every && end.evidence.length > 1) {
          out.add(Align(alignment: AlignmentDirectional.centerStart, child: TextButton(key: ValueKey('graph-more-$row'), onPressed: () => setState(() => _allShown.add(row)), child: Text.verbatim(tr('Show all {n} places', {'n': end.evidence.length})))));
        }
      }
      if (!all && group.ends.length > _fewEnds) {
        out.add(Align(alignment: AlignmentDirectional.centerStart, child: TextButton(key: ValueKey('graph-more-$key'), onPressed: () => setState(() => _allShown.add(key)), child: const Text('Show all'))));
      }
    }
    return out;
  }

  /// What concept [chain] rests on, first things first. It does not sound certain: a model read these links from the notes, so each
  /// step shows the words it rests on and can be taken out.
  Widget _needsList(BuildContext context, KnowledgeGraph g, Prerequisites chain) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final small = theme.textTheme.bodySmall;
    final faint = small?.copyWith(color: scheme.onSurfaceVariant);
    final index = _index;
    final when = _lens ? _when : _now();
    final name = g.nodes[chain.of].label;

    List<Widget> said(Need n, String id, String words) => [
          Padding(
            padding: const EdgeInsets.only(top: Paper.gapS),
            child: Row(children: [
              Expanded(child: Text.verbatim(words, style: faint)),
              IconButton(key: ValueKey('graph-needs-remove-$id'), tooltip: tr('Remove this link'), icon: const Icon(Symbols.link_off, size: 18), onPressed: () => _removeLine(g, n.from, n.to)),
            ]),
          ),
          for (var k = 0; k < n.evidence.length && (_allShown.contains(id) || k < 1); k++) _evidence(context, n.evidence[k], '$id-$k'),
          if (!_allShown.contains(id) && n.evidence.length > 1)
            Align(alignment: AlignmentDirectional.centerStart, child: TextButton(key: ValueKey('graph-more-$id'), onPressed: () => setState(() => _allShown.add(id)), child: Text.verbatim(tr('Show all {n} places', {'n': n.evidence.length})))),
        ];

    Widget step(BuildContext context, int k) {
      final i = chain.order[k];
      final node = g.nodes[i];
      final why = chain.neededBy[i] ?? const <Need>[];
      final m = index?.recallAt(placesOfConcept(g, i), when);
      return Padding(
        key: ValueKey('graph-needs-step-${node.id}'),
        padding: const EdgeInsets.only(top: Paper.gapL),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          InkWell(
            onTap: () {
              _closeNeeds();
              _select(g, i);
            },
            child: Row(children: [
              SizedBox(width: 28, child: Text.verbatim('${k + 1}.', style: theme.textTheme.titleSmall)),
              if (m != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: Paper.gapM),
                  child: Container(width: 10, height: 10, decoration: BoxDecoration(color: recallColor(m.recall, scheme, theme.brightness), shape: BoxShape.circle)),
                ),
              Expanded(child: Text.verbatim(node.label, style: theme.textTheme.titleSmall)),
            ]),
          ),
          if (m != null) Text.verbatim(masteryLine(m), style: faint),
          // (why it is in the list: what says it is needed; all of them for the few, the strongest few for a concept much rests on)
          for (final n in _allShown.contains('needs-${node.id}') ? why : why.take(2))
            ...said(n, 'needs-${g.nodes[n.from].id}-${node.id}', tr('{a} requires {b}', {'a': g.nodes[n.from].label, 'b': node.label})),
          if (!_allShown.contains('needs-${node.id}') && why.length > 2)
            Align(alignment: AlignmentDirectional.centerStart, child: TextButton(key: ValueKey('graph-more-needs-${node.id}'), onPressed: () => setState(() => _allShown.add('needs-${node.id}')), child: const Text('Show all'))),
        ]),
      );
    }

    final head = <Widget>[
      Row(children: [
        Expanded(child: Text.verbatim(tr('What you need first for {name}', {'name': name}), style: theme.textTheme.titleMedium)),
        IconButton(key: const ValueKey('graph-needs-close'), tooltip: tr('Close'), icon: const Icon(Symbols.close, size: 18), onPressed: _closeNeeds),
      ]),
      const SizedBox(height: Paper.gapS),
      Text(tr('An AI model read these links from your notes. They can be wrong: check each against its words.'), style: faint),
      if (chain.order.length < 2) Padding(padding: const EdgeInsets.only(top: Paper.gapL), child: Text(tr('Nothing is left that it requires.'), style: small)),
    ];
    final tail = <Widget>[
      if (chain.cuts.isNotEmpty) ...[
        const Divider(height: Paper.gapXL),
        Text(tr('Not used for the order, because they go in a circle'), key: const ValueKey('graph-needs-cuts'), style: theme.textTheme.titleSmall),
        Text(tr('Where links go in a circle, one of them does not count for the order.'), style: faint),
        for (final n in chain.cuts) ...said(n, 'cut-${g.nodes[n.from].id}-${g.nodes[n.to].id}', tr('{a} requires {b}', {'a': g.nodes[n.from].label, 'b': g.nodes[n.to].label})),
      ],
    ];
    final steps = chain.order.length < 2 ? 0 : chain.order.length;
    // (built as they scroll into view: a chain can be thousands long)
    return ListView.builder(
      key: const ValueKey('graph-needs-list'),
      padding: const EdgeInsets.all(Paper.gapL),
      itemCount: head.length + steps + tail.length,
      itemBuilder: (context, k) => k < head.length
          ? head[k]
          : k < head.length + steps
              ? step(context, k - head.length)
              : tail[k - head.length - steps],
    );
  }

  void _closeNeeds() => setState(() => _needsOf = null);
}
