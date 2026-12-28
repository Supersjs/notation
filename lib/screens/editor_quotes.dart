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
      document: _noteCitationText,
      courseName: _quoteScopeName,
      onClose: close,
      onNameColours: _quoteScope == null ? null : _nameColours,
      onGo: (q) {
        if (sheet) close();
        _goToQuote(q);
      },
      onType: (q, text) => _quoteReader.store.saveTypedText(q.anchor, text),
      onInsert: _insertQuote,
      onPutUnder: (q, heading) => _quoteReader.store.putUnder(widget.noteId, q.anchor, heading),
    );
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
    final quotes = [for (final q in found) q.noteId == widget.noteId ? Quote(noteId: q.noteId, marks: q.marks, text: q.text, pageLabel: q.pageLabel, anchor: q.anchor, fileKey: q.fileKey, fileName: q.fileName) : q];
    if (!mounted) return const QuotesData();
    final service = CitationScope.maybeOf(context);
    final sources = <String, String>{};
    for (final key in {for (final q in quotes) q.fileKey}) {
      final cited = await reader.store.sourceOf(key);
      final source = cited == null ? null : service?.sources.where((s) => s.id == cited).firstOrNull;
      if (source != null) sources[key] = quoteSourceLabel(source);
    }
    return QuotesData(
      quotes: quotes,
      names: scope == null ? const {} : await reader.store.namesOf(scope),
      under: await reader.store.headingsOfNote(widget.noteId),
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
    final kept = await _quoteReader.store.sourceOf(q.fileKey);
    if (kept != null && service.has(kept)) return kept;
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
    await _quoteReader.store.saveSource(q.fileKey, made.id);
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
    final page = pageOfAnchor(fragment.substring(quoteFragment.length), _pdfTable);
    if (page != null) _jumpToPage(page);
  }
}
