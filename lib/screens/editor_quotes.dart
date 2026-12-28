part of 'fixed_page_note_editor.dart';

/// The quotes of the note and of its course: the panel beside the note (a sheet on a narrow screen), going to a place, and putting a
/// quote into the written document.
extension _EditorQuotes on _FixedPageNoteEditorState {
  bool get _quotesOn => _on(Feature.citations);

  Widget? _quotesButton() {
    if (!_quotesOn) return null;
    return IconButton(
      key: const ValueKey('quotes-button'),
      tooltip: tr('Quotes from your reading'),
      icon: Icon(Symbols.format_ink_highlighter, size: 20, color: _quotesOpen ? Theme.of(context).colorScheme.primary : null),
      onPressed: _openQuotes,
    );
  }

  Future<void> _openQuotes() async {
    if (_roomForSidePanel) {
      if (!_quotesOpen) await _readQuoteScope();
      if (mounted) _toggleSidePanel(SidePanel.quotes);
      return;
    }
    await _readQuoteScope();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: SizedBox(height: MediaQuery.sizeOf(sheet).height * 0.75, child: _quotesPanel(close: () => Navigator.pop(sheet))),
      ),
    );
  }

  /// The course (or else the folder) the note is in: its quotes can be shown too, and its colours have their meanings.
  Future<void> _readQuoteScope() async {
    final rows = await widget.repository.database.query('notes', columns: ['folder_id'], where: 'id = ?', whereArgs: [widget.noteId]);
    final folder = rows.firstOrNull?['folder_id'] as String?;
    final folders = await widget.repository.listFolders();
    if (!mounted) return;
    final courses = AppScope.maybeOf(context)?.courses?.courses.keys.toSet() ?? const <String>{};
    final scope = courseFolderOf(folder, {for (final f in folders) f.id: f.parentId}, courses) ?? folder;
    _quoteScope = scope;
    _quoteScopeName = folders.where((f) => f.id == scope).firstOrNull?.name;
  }

  /// What a colour of the highlighter's menu is called: what it means in this course, else its own [name].
  String _highlightName(String name, Color color) => _colourNames[quoteColor(color.toARGB32())] ?? tr(name);

  Future<void> _readColourNames() async {
    await _ready.future;
    // (only in an app with courses is there anything to read)
    if (!mounted || !_quotesOn || (AppScope.maybeOf(context)?.courses?.courses.isEmpty ?? true)) return;
    await _readQuoteScope();
    final scope = _quoteScope;
    if (scope == null) return;
    final names = await _quoteReader.store.namesOf(scope);
    if (mounted) setState(() => _colourNames = names);
  }

  /// Asks what the colours mean in the course; [used] are the quotes there are, for colours the highlighter does not have.
  Future<void> _nameColours(List<Quote> used) async {
    final scope = _quoteScope;
    if (scope == null) return;
    final names = await _quoteReader.store.namesOf(scope);
    if (!mounted) return;
    final colours = {for (final (_, c) in highlightColors) quoteColor(c.toARGB32()), for (final q in used) q.color};
    final changed = await showColourNames(context, colours.toList(), names);
    if (changed == null) return;
    await _quoteReader.store.saveNames(scope, changed);
    if (mounted) setState(() => _colourNames = changed);
  }

  Widget _quotesPanel({required VoidCallback close}) {
    // (a narrow screen's sheet is shut before the note is shown)
    final sheet = !_roomForSidePanel;
    return QuotesPanel(
      key: const ValueKey('quotes-panel'),
      load: _loadQuotes,
      changes: _documentController,
      revision: Object.hashAll([for (final marks in _highlightsPerPage.values) for (final h in marks) Object.hash(h.id, h.color)]),
      document: _noteCitationText,
      courseName: _quoteScopeName,
      onClose: close,
      onNameColours: _quoteScope == null ? null : _nameColours,
      onGo: (q) {
        if (sheet) close();
        _goToQuote(q);
      },
      onType: (q, text) => _quoteReader.store.saveTypedText(q.noteId, q.anchor, text),
      onInsert: _insertQuote,
      onMakeCard: widget.cards == null || !_on(Feature.flashcards) ? null : _cardFromQuote,
      onPutUnder: (q, heading) => _quoteReader.store.putUnder(widget.noteId, q.markIds, heading),
      onGoHeading: (title) {
        final at = offsetOfFragment(_documentController.text, title);
        if (at == null) return;
        if (sheet) close();
        _jumpToText(at);
      },
      below: _canLookOver ? (context, data) => EssayLookBox(look: (cancel) => _lookOver(data, cancel), onAccept: _acceptOutline) : null,
    );
  }

  bool get _canLookOver {
    final provider = widget.ai?.provider;
    return provider != null && provider.state == ProviderState.ready && _on(Feature.assistant) && (AppScope.maybeOf(context)?.aiSwitch?.enabled ?? true);
  }

  /// Asks the model to look over the written document against the quotes of [data]; null: nothing was sent.
  Future<({String look, String? proposal})?> _lookOver(QuotesData data, AiCancel cancel) async {
    final provider = widget.ai?.provider;
    if (provider == null) return null;
    if (provider is OffDevice && (provider as OffDevice).sendsOffDevice) {
      final send = await showDialog<bool>(
        context: context,
        builder: (context) => PlatformAlertDialog(
          content: Text.verbatim(tr('Looking it over sends your text and the highlighted passages to {destination}.', {'destination': (provider as OffDevice).destination})),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(key: const ValueKey('essay-send'), onPressed: () => Navigator.pop(context, true), child: const Text('Send it')),
          ],
        ),
      );
      if (send != true) return null;
    }
    // how the assistant helps in the course of this note
    final folders = await widget.repository.listFolders();
    if (!mounted) return null;
    final courses = AppScope.maybeOf(context)?.courses?.courses.keys.toSet() ?? const <String>{};
    // (the app's own, which knows what was chosen a moment ago; read from the settings where there is none)
    final shared = AppScope.maybeOf(context)?.aiRoles;
    final roles = shared ?? AiRoleRepository(widget.repository.settings);
    if (shared == null) await roles.load();
    final role = roles.roleIn(_quoteScope, {for (final f in folders) f.id: f.parentId}, courses);
    if (shared == null) roles.dispose();
    final draft = withoutDataPlots(_noteCitationText()); // (the source of a chart is no part of the argument)
    final room = provider is ContextSized ? (provider as ContextSized).contextChars : 24000;
    if (draft.length > room) throw StateError('the draft is too long for the model');
    final prompt = essayLookPrompt(draft, data.quotes, role: role, names: data.names, room: room);
    final answer = await AiService.completeWhole(provider, prompt, maxTokens: 900, cancel: cancel);
    // what a quoted passage of the answer may be from: the draft, the passages, and the pages of the PDFs they are in
    final sources = [draft, for (final q in data.quotes) q.text];
    for (final id in {for (final q in data.quotes) q.noteId}) {
      sources.addAll((await widget.repository.text.pdfPages(id)) ?? const <String>[]);
    }
    return essayLookAnswer(answer, sources, role: role, leftOut: tr('[a quote that is not in your sources was left out]'));
  }

  /// The accepted outline goes to the end of the written document.
  void _acceptOutline(String outline) {
    _flushMeta();
    final all = insertParagraph(_documentController.text, outline);
    setState(() => _documentController.value = TextEditingValue(text: all, selection: TextSelection.collapsed(offset: all.length)));
    _recordMeta();
  }

  QuoteReader get _quoteReader => _quoteReaderKept ??= QuoteReader(widget.repository, scan: widget.ocr == null ? null : scanWith(widget.ocr!));

  /// What is on this note now, as the reader of quotes takes it.
  NoteData _quoteNote() => NoteData(
        id: widget.noteId,
        title: _titleController.text,
        pdfPath: _pdfFilePath,
        pdfSha256: _pdfSha256,
        pdfName: _importedPdfName,
        pdfs: _pdfTable,
        nativePages: _nativePages,
        highlights: _highlightsPerPage,
        strokes: _strokesPerPage,
        textBoxes: _textBoxesPerPage,
      );

  /// The notes of the course [scope] that may have quotes and can be read: not locked, not thrown away, with a PDF.
  Future<List<String>> _quoteNotesOf(String scope) async {
    final folders = await widget.repository.listFolders();
    final ids = {scope};
    for (var grown = true; grown;) {
      grown = false;
      for (final f in folders) {
        if (ids.contains(f.parentId) && ids.add(f.id)) grown = true;
      }
    }
    final rows = await widget.repository.database.query('notes',
        columns: ['id'], where: 'folder_id IN (${List.filled(ids.length, '?').join(',')}) AND lock_mode = 0 AND deleted_at IS NULL AND pdf_path IS NOT NULL', whereArgs: ids.toList(), orderBy: 'title');
    return [for (final r in rows) r['id'] as String];
  }

  Future<QuotesData> _loadQuotes(bool course) async {
    await _ready.future;
    final scope = _quoteScope;
    final ids = {widget.noteId, if (course && scope != null) ...await _quoteNotesOf(scope)};
    final reader = _quoteReader;
    final found = await reader.of(ids, open: _quoteNote());
    // (this note's own title says nothing in its own list)
    final quotes = [for (final q in found) q.noteId == widget.noteId ? q.withTitle('') : q];
    if (!mounted) return const QuotesData();
    final service = CitationScope.maybeOf(context);
    final sources = <String, String>{};
    for (final key in {for (final q in quotes) q.fileKey}) {
      final of = [for (final q in quotes) if (q.fileKey == key) q];
      final cited = await reader.store.sourceFor(of.first.noteId, key, marks: {for (final q in of) ...q.markIds}, onlyFile: of.first.onlyFile);
      final source = cited == null ? null : service?.sources.where((s) => s.id == cited).firstOrNull;
      if (source != null) sources[key] = quoteSourceLabel(source);
    }
    final stored = await reader.store.headingsOfNote(widget.noteId);
    return QuotesData(
      quotes: quotes,
      names: scope == null ? const {} : await reader.store.namesOf(scope),
      under: {for (final q in quotes) q.anchor: ?q.markIds.map((m) => stored[m]).nonNulls.firstOrNull},
      sources: sources,
    );
  }

  /// Puts [q] into the written document as a block quote with its source: under [heading], else after the paragraph at [at] (the
  /// cursor while the document is written), else at the end.
  Future<void> _insertQuote(Quote q, String? heading, {int? at}) async {
    final key = await _sourceForQuote(q);
    if (!mounted || (key != null && key.isEmpty)) return; // (the person gave no source after all)
    _flushMeta();
    final mark = _undoStack.mark;
    if (!_isBlank && !await _documentPageAfterPdf()) return;
    if (!mounted) return;
    final now = _documentController.text;
    final cursor = _documentController.selection;
    var place = heading == null ? null : sectionEnd(now, heading);
    place ??= at != null ? paragraphEnd(now, at) : (_mode == CanvasInteractionMode.document && cursor.isValid ? paragraphEnd(now, cursor.end) : null);
    final all = insertParagraph(now, quoteBlock(q, key: key), at: place);
    setState(() => _documentController.value = TextEditingValue(text: all, selection: TextSelection.collapsed(offset: all.length)));
    _recordMeta();
    _undoStack.joinSince(mark);
  }

  /// The key [q]'s file is cited as: asked for once for each PDF and remembered. Null: citations have no library here (the file's name
  /// stands in the text); empty: the person shut the form.
  Future<String?> _sourceForQuote(Quote q) async {
    final service = CitationScope.maybeOf(context);
    if (service == null) return null;
    // (the marks of the file find its source again after the file was written anew)
    final ofFile = await _quoteReader.of([q.noteId], open: q.noteId == widget.noteId ? _quoteNote() : null);
    final marks = {...q.markIds, for (final other in ofFile) if (other.fileKey == q.fileKey) ...other.markIds};
    final kept = await _quoteReader.store.sourceFor(q.noteId, q.fileKey, marks: marks, onlyFile: q.onlyFile);
    if (kept != null && service.has(kept)) {
      await _quoteReader.store.saveSource(q.noteId, q.fileKey, kept, marks: marks);
      return kept;
    }
    final doi = CitationLookup.doiIn(await widget.repository.text.pdfStartText(q.noteId));
    CitationSource? found;
    if (doi != null) {
      try {
        found = await CitationLookup().fromDoi(doi);
      } catch (_) {} // offline: the form opens without it
    }
    if (!mounted) return '';
    final name = q.fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '').replaceAll(RegExp(r'[_]+'), ' ');
    final made = await addSourceByHand(context, service, initial: found ?? CitationSource(id: '', title: name, doi: doi ?? ''));
    if (made == null) return '';
    await _quoteReader.store.saveSource(q.noteId, q.fileKey, made.id, marks: marks);
    return made.id;
  }

  /// The written document takes a quote that is dragged onto it.
  Widget _quoteTarget(Widget sheet) => !_quotesOn
      ? sheet
      : DragTarget<Quote>(
          onAcceptWithDetails: (d) {
            final writing = _documentEditor.currentState;
            final box = _documentEditor.currentContext?.findRenderObject() as RenderBox?;
            final at = writing == null || box == null ? null : writing.offsetAtHeight(box.globalToLocal(d.offset).dy);
            unawaited(_insertQuote(d.data, null, at: at));
          },
          builder: (context, _, _) => sheet,
        );

  /// A card about [q], written in the card maker and kept with the note the quote is from.
  Future<void> _cardFromQuote(Quote q) async {
    final cards = widget.cards;
    if (cards == null) return;
    final written = await writeQuestion(context, cards, draft: quoteCardDraft(q, q.fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '')));
    if (written == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final added = await cards.addAll(q.noteId, [for (final c in written) quoteCard(c, q)]);
    messenger.showSnackBar(SnackBar(content: Text.verbatim(added == 0 ? tr('These cards are kept for review already.') : trCount(added, '{n} card kept for review', '{n} cards kept for review'))));
  }

  /// Shows where [q] was marked.
  void _goToQuote(Quote q) {
    if (q.noteId == widget.noteId) {
      _jumpToPage(q.page);
    } else if (widget.onOpenNoteAt != null) {
      widget.onOpenNoteAt!(q.noteId, q.page);
    } else {
      widget.onOpenNote?.call(q.noteId);
    }
  }

  /// A link from a quote in a document: to the page its place is on now.
  Future<void> _takeQuoteFragment() async {
    final nav = widget.navigation;
    await _ready.future;
    final fragment = nav?.fragmentFor(widget.noteId);
    if (!mounted || fragment == null || !fragment.startsWith(quoteFragment)) return;
    nav!.fragmentDone(widget.noteId);
    final moves = await PageMoveStore(widget.repository.database).of(widget.noteId);
    if (!mounted) return;
    final page = pageOfAnchor(fragment.substring(quoteFragment.length), _quoteNote(), moves);
    if (page != null) _jumpToPage(page);
  }
}
