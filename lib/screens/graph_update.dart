// ignore_for_file: invalid_use_of_protected_member
part of 'graph_view.dart';

/// The line above a kept graph whose notes changed since it was made, and bringing it up to date.
///
/// What changed is asked for when a graph is shown, its tab is chosen, a run ended or the app comes back, never because the service
/// notifies: it does at every step of a run, and reading it all again each time once ran out of memory.
extension _GraphUpdate on _GraphViewState {
  /// The answers put away, by graph: a line stays away until there is another answer, which is when the notes changed again.
  static final _putAway = Expando<Map<int, GraphChanges>>();

  Future<void> _look() async {
    final id = _id;
    if (id == null || !_seen || !mounted) return;
    _askedFor = id;
    final turn = ++_looked;
    if (widget.service.runningMode != null) return; // (asked again when the run ends)
    GraphChanges? found;
    try {
      found = await widget.service.changesOf(id);
    } catch (_) {
      found = null; // (nothing to offer: making the graph again is still there)
    }
    // (an answer for a graph that is no longer in front, or that was asked for again since)
    if (!mounted || turn != _looked || id != _id) return;
    setState(() => _changes = found == null ? null : (id, found));
  }

  Widget _updateLine(BuildContext context) {
    final saved = _saved, known = _changes;
    if (saved == null || known == null || known.$1 != saved.id || _generating || !widget.service.enabled()) return const SizedBox.shrink();
    final changes = known.$2;
    if (changes.byHand || changes.upToDate || identical(_putAway[widget.service]?[saved.id], changes)) return const SizedBox.shrink();
    return ListenableBuilder(
      // (whether a model is ready is asked again when that changes, what changed in the notes is not)
      listenable: widget.service.ai ?? widget.service,
      builder: (context, _) {
        final theme = Theme.of(context);
        final needsModel = changes.requests > 0 && !widget.service.canWrite;
        final said = changes.unknown ? tr('It is not known what changed since this graph was made. Notes already read are not read again.') : trCount(changes.notes, '{n} note changed', '{n} notes changed');
        return Padding(
          key: const ValueKey('graph-update-line'),
          padding: const EdgeInsetsDirectional.fromSTEB(Paper.gapL, Paper.gapS, Paper.gapS, 0),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text.verbatim(said, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                if (needsModel)
                  Text.verbatim(saved.mode == GraphMode.concepts.name ? noConceptWriterMessage : noFactWriterMessage, key: const ValueKey('graph-update-model'), style: theme.textTheme.bodySmall),
              ]),
            ),
            if (!needsModel) TextButton(key: const ValueKey('graph-update'), onPressed: () => _update(saved, changes), child: Text(tr('Update'))),
            IconButton(
              key: const ValueKey('graph-update-later'),
              tooltip: tr('Hide until the notes change again'),
              icon: const Icon(Symbols.close, size: 18),
              onPressed: () => setState(() => (_putAway[widget.service] ??= {})[saved.id] = changes),
            ),
          ]),
        );
      },
    );
  }

  /// Makes [saved] again from its notes. A run that sends anything to the AI model is confirmed first.
  Future<void> _update(SavedGraph saved, GraphChanges changes) async {
    final service = widget.service;
    final notes = saved.mode == GraphMode.notes.name;
    // (not knowing what changed, any request may be one)
    final sends = changes.requests > 0 || (changes.unknown && service.canWrite && (!notes || service.nameTopics));
    if (sends) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => PlatformAlertDialog(
          key: const ValueKey('graph-update-dialog'),
          title: Text(tr('Update the graph')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (!changes.unknown) Text.verbatim(trCount(changes.requests, 'About {n} request to the AI model.', 'About {n} requests to the AI model.')),
              const SizedBox(height: Paper.gapM),
              Text.verbatim(saved.mode == GraphMode.concepts.name
                  ? tr('Concepts are found by: {model}', {'model': service.writerName})
                  : notes
                      ? tr('The topics are named by: {model}', {'model': service.writerName})
                      : tr('Facts are written by: {model}', {'model': service.writerName})),
              const SizedBox(height: Paper.gapM),
              Text.verbatim(notes
                  ? tr('Words and titles from your notes are sent to it to name the topics.')
                  : changes.unknown
                      ? tr('The text of notes not read before is sent to it (locked notes are left out).')
                      : tr('The text of the changed notes is sent to it (locked notes are left out).')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancel'))),
            FilledButton(key: const ValueKey('graph-update-go'), onPressed: () => Navigator.pop(context, true), child: Text(tr('Update'))),
          ],
        ),
      );
      if (go != true) return;
    }
    if (!mounted || _id != saved.id || service.runningMode != null) return;
    _updating = saved.id;
    _startedHere = true;
    await service.update(saved.id);
    // (the end of the run was seen by then; nothing may be left over when there was none)
    _updating = null;
    _startedHere = false;
  }
}
