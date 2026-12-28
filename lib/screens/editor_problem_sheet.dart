part of 'fixed_page_note_editor.dart';

/// A note that is a problem sheet: the strip above its pages (see problem_strip.dart), the pages the person works a problem on, and
/// the pictures of the sheet its screens need.
extension _EditorProblemSheet on _FixedPageNoteEditorState {
  /// The most pages a sheet is offered for, and the most that are read for one marked by hand.
  static const _offerPages = 12, _readPages = 40;

  bool get _canBeSheet => !_isBlank && !_infinite && _pdfDocument != null && _on(Feature.pdf);

  /// Called once the note is shown: looks up whether it is a sheet, and offers to use it as one when it looks like it.
  void _openSheet() {
    if (!mounted || _sheet != null || !_canBeSheet) return;
    final app = AppScope.maybeOf(context);
    final sheet = SheetController(notes: widget.repository, noteId: widget.noteId, readLines: _sheetLines, courses: app?.courses, focus: app?.focus);
    _inkShows(() => _sheet = sheet);
    unawaited((_totalPages <= _offerPages ? sheet.consider() : sheet.load()).catchError((Object e) => debugPrint('looking for a problem sheet failed: $e')));
  }

  Future<List<List<SheetLine>>> _sheetLines() async {
    final doc = _pdfDocument;
    if (doc == null) return const [];
    return [for (var i = 0; i < doc.pages.length && i < _readPages; i++) await readSheetLines(doc.pages[i])];
  }

  Widget _sheetStrip(SheetController sheet) => ProblemStrip(
        controller: sheet,
        pages: () => _totalPages,
        onGo: _goToProblem,
        onShowQuestion: _showQuestion,
        onOwnPage: (p) => unawaited(_problemPage(p)),
        onMorePage: (p) => unawaited(_morePage(p)),
        onMark: (p, result) => unawaited(_markProblem(p, result)),
        onBorders: _editBorders,
        onHandIn: () => unawaited(_handIn()),
        onHelp: _canHelp ? (p) => unawaited(_helpWith(p)) : null,
      );

  /// Whether there is a model to help with a problem. Without one there is no such entry.
  bool get _canHelp => widget.ai != null && widget.ai!.provider?.state == ProviderState.ready && _on(Feature.assistant) && (AppScope.maybeOf(context)?.aiSwitch?.enabled ?? true);

  /// The words of [p] on the sheet's pages; empty for a scan.
  Future<String> _problemWords(SheetProblem p) async {
    final sheet = _sheet?.sheet;
    if (sheet == null) return '';
    final lines = await _sheetLines();
    final index = sheet.problems.indexWhere((x) => x.id == p.id);
    return problemText(lines.take(sheet.pages).toList(), sheet.cuts, index);
  }

  /// What the person wrote for [p]: on its own pages, or else where the problem stands on the sheet.
  Future<SheetAttempt> _attemptAt(SheetProblem p) async {
    final sheet = _sheet?.sheet;
    if (sheet == null) return (text: '', picture: null);
    final work = sheet.workPages(p, _totalPages);
    final parts = <(int, Rect?)>[];
    if (work.isNotEmpty) {
      parts.addAll([for (final page in work) (page, null)]);
    } else {
      final index = sheet.problems.indexWhere((x) => x.id == p.id);
      for (final a in problemAreas(sheet.cuts, index, math.min(sheet.pages, _totalPages))) {
        parts.add((a.page, Rect.fromLTRB(a.left * _paperWidth, a.top * _heightOf(a.page), a.right * _paperWidth, a.bottom * _heightOf(a.page))));
      }
    }
    final words = <String>[];
    AiImage? picture;
    for (final (page, area) in parts) {
      final strokes = [for (final s in _strokesPerPage[page] ?? const <DrawingStroke>[]) if (area == null || area.overlaps(s.bounds)) s];
      final boxes = [for (final b in _textBoxesPerPage[page] ?? const <TextBoxWidgetModel>[]) if (b.text.trim().isNotEmpty && (area == null || area.contains(b.position))) b.text.trim()];
      words.addAll(boxes);
      if (strokes.isEmpty) continue;
      for (final row in await _workRows(page, area, null)) {
        if (row.read.isNotEmpty) words.add(row.read);
      }
      // (one picture: of the first page written on)
      picture ??= await _workPicture(page, strokes.map((s) => s.bounds).reduce((a, b) => a.expandToInclude(b)).inflate(12));
    }
    return (text: words.join('\n'), picture: picture);
  }

  Future<void> _helpWith(SheetProblem p) async {
    final sheet = _sheet, app = AppScope.maybeOf(context);
    if (sheet == null || !_canHelp) return;
    sheet.select(p.id);
    // (the words of a locked note do not go to a service somewhere else)
    if (!await _workMaySend() || !mounted) {
      if (mounted) _showPageMessage(tr('A locked note is not sent to an AI service.'));
      return;
    }
    final words = await _problemWords(p);
    final question = await _questionPicture(p);
    final picture = question == null ? null : await prepareAiImage(question.png, label: problemName(p));
    final role = app?.aiRoles?.roleOf(sheet.course == null ? null : sheet.folderId) ?? AiRole.youFirst;
    final mastery = app?.mastery;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => ProblemHelpDialog(
        title: problemName(p),
        question: words,
        questionPicture: picture,
        role: role,
        ai: widget.ai!,
        attempt: () => _attemptAt(p),
        helped: p.help,
        kept: _sheetHelp[p.id],
        keep: (help) => _sheetHelp[p.id] = help,
        onHelp: (help) => sheet.repository.setHelp(p, help),
        onResult: (result) async {
          if (mastery != null) await sheet.repository.record(widget.noteId, p, result, mastery);
        },
      ),
    );
  }

  void _showQuestion(SheetProblem p) => _scrollTo(p.cut.page, p.cut.y * _heightOf(p.cut.page));

  void _goToProblem(SheetProblem p) => p.ownPage != null && p.ownPage! < _pageCount ? _jumpToPage(p.ownPage!) : _showQuestion(p);

  Future<void> _markProblem(SheetProblem p, ProblemResult result) async {
    final mastery = AppScope.maybeOf(context)?.mastery;
    final sheet = _sheet;
    if (sheet != null && mastery != null) await sheet.repository.record(widget.noteId, p, result, mastery);
  }

  void _editBorders() {
    final sheet = _sheet, pages = sheet?.sheet?.pages ?? 0;
    if (sheet == null || pages == 0) return;
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ProblemBordersScreen(repository: sheet.repository, noteId: widget.noteId, pages: math.min(pages, _totalPages), picture: _sheetPicture)));
  }

  Future<SheetPicture?> _sheetPicture(int page) async {
    final doc = _pdfDocument;
    if (doc == null || page >= doc.pages.length) return null;
    final image = await renderPageImage(doc.pages[page], 900);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data == null ? null : (png: data.buffer.asUint8List(), aspect: image.height / image.width);
    } finally {
      image.dispose();
    }
  }

  /// The question of [p] as one picture: its parts of the sheet's pages, cut off after their last words. Null: it cannot be drawn.
  Future<({Uint8List png, int width, int height})?> _questionPicture(SheetProblem p) async {
    final sheet = _sheet?.sheet, doc = _pdfDocument;
    if (sheet == null || doc == null) return null;
    final index = sheet.problems.indexWhere((x) => x.id == p.id);
    final areas = problemAreas(sheet.cuts, index, math.min(sheet.pages, doc.pages.length)).take(2).toList();
    const width = 1200;
    final pieces = <({ui.Image image, Rect from})>[];
    try {
      for (final a in areas) {
        final lines = await readSheetLines(doc.pages[a.page]);
        var bottom = a.top;
        for (final l in lines) {
          if (l.top >= a.top && l.bottom <= a.bottom && l.left >= a.left - 0.02 && l.left < a.right) bottom = math.max(bottom, l.bottom + 0.012);
        }
        // (a page without text, a scan: all of the part)
        if (bottom <= a.top) bottom = a.bottom;
        final image = await renderPageImage(doc.pages[a.page], width);
        final from = Rect.fromLTRB(a.left * image.width, a.top * image.height, a.right * image.width, math.min(bottom, a.bottom) * image.height);
        pieces.add((image: image, from: from));
      }
      if (pieces.isEmpty) return null;
      final w = pieces.fold(0.0, (most, x) => math.max(most, x.from.width)).round();
      final h = pieces.fold(0.0, (sum, x) => sum + x.from.height).round();
      if (w <= 0 || h <= 0) return null;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      var y = 0.0;
      for (final x in pieces) {
        canvas.drawImageRect(x.image, x.from, Rect.fromLTWH(0, y, x.from.width, x.from.height), Paint()..filterQuality = FilterQuality.medium);
        y += x.from.height;
      }
      final picture = recorder.endRecording();
      final out = await picture.toImage(w, h);
      picture.dispose();
      try {
        final data = await out.toByteData(format: ui.ImageByteFormat.png);
        return data == null ? null : (png: data.buffer.asUint8List(), width: w, height: h);
      } finally {
        out.dispose();
      }
    } catch (e) {
      debugPrint('drawing the question of a problem failed: $e');
      return null;
    } finally {
      for (final x in pieces) {
        x.image.dispose();
      }
    }
  }

  /// Goes to the page of [p], made after the last page when it has none yet, with the question at its top.
  Future<void> _problemPage(SheetProblem p) async {
    final sheet = _sheet;
    if (sheet == null) return;
    if (p.ownPage != null && p.ownPage! < _pageCount) return _jumpToPage(p.ownPage!);
    if (!_canShapePages) return _showPageMessage(tr('This PDF cannot be given more pages here.'));
    final question = await _questionPicture(p);
    if (!mounted) return;
    final at = _totalPages;
    await _insertPage(at);
    if (!mounted || _totalPages <= at) return;
    if (question != null) await _pinQuestion(at, question);
    await sheet.repository.setOwnPage(widget.noteId, p, at);
    if (mounted) WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToPage(at));
  }

  Future<void> _morePage(SheetProblem p) async {
    final work = _sheet?.sheet?.workPages(p, _totalPages) ?? const [];
    if (work.isEmpty) return;
    if (!_canShapePages) return _showPageMessage(tr('This PDF cannot be given more pages here.'));
    await _insertPage(work.last + 1);
  }

  /// Whether anything of the person's is on [page] (within [area]).
  bool _written(int page, [Rect? area]) =>
      (_strokesPerPage[page] ?? const <DrawingStroke>[]).any((s) => area == null || area.overlaps(s.bounds)) ||
      (_textBoxesPerPage[page] ?? const <TextBoxWidgetModel>[]).any((b) => b.text.trim().isNotEmpty && (area == null || area.contains(b.position)));

  /// The pages [p] was worked on: its own with something on them, else the sheet's pages where something is written at the problem.
  List<int> _pagesWorked(ProblemSheet sheet, SheetProblem p) {
    final own = [
      for (final page in sheet.workPages(p, _totalPages))
        // (the pinned question alone is no work)
        if (_written(page)) page,
    ];
    if (own.isNotEmpty) return own;
    final index = sheet.problems.indexWhere((x) => x.id == p.id);
    return [
      for (final a in problemAreas(sheet.cuts, index, math.min(sheet.pages, _totalPages)))
        if (_written(a.page, Rect.fromLTRB(a.left * _paperWidth, a.top * _heightOf(a.page), a.right * _paperWidth, a.bottom * _heightOf(a.page)))) a.page,
    ];
  }

  Future<void> _handIn() async {
    final controller = _sheet, sheet = _sheet?.sheet;
    if (controller == null || sheet == null) return;
    final l = MaterialLocalizations.of(context);
    final part = controller.part, course = controller.course;
    final name = _titleController.text.trim().isEmpty ? tr('Problem sheet') : _titleController.text.trim();
    final total = course?.parts.where((x) => x.counts).fold<double>(0, (sum, x) => sum + x.weight) ?? 0;
    final subtitle = [
      if (part?.due case final due?) tr('Due {day}', {'day': l.formatMediumDate(due)}),
      if (controller.courseName.isNotEmpty && course != null) controller.courseName,
      if (part != null && part.counts && total > 0) tr('{n} %', {'n': (part.weight / total * 100).round()}),
    ].join(' · ');
    String status(SheetProblem x) {
      final worked = _pagesWorked(sheet, x);
      if (worked.isEmpty && x.state != ProblemState.done) return tr('Nothing written yet');
      final where = worked.isEmpty
          ? ''
          : (worked.length == 1 ? tr('page {n}', {'n': worked.single + 1}) : tr('pages {a} to {b}', {'a': worked.first + 1, 'b': worked.last + 1}));
      return [tr(x.state.title), if (where.isNotEmpty) where].join(' · ');
    }

    final on = math.min(sheet.pages, _totalPages);
    final choice = await showDialog<HandInChoice>(
      context: context,
      builder: (_) => HandInDialog(
        title: tr('Hand in {sheet}', {'sheet': name}),
        subtitle: subtitle,
        name: name,
        canMark: part != null && controller.courses != null,
        problems: [for (final x in sheet.problems) (id: x.id, label: x.label, status: status(x), open: x.state != ProblemState.done)],
        pages: [
          (title: on == 1 ? tr('Page 1, with the questions') : tr('Pages 1 to {n}, with the questions', {'n': on}), pages: [for (var i = 0; i < on; i++) i], chosen: true),
          for (var i = on; i < _totalPages; i++) (title: tr('Page {n}', {'n': i + 1}), pages: [i], chosen: _written(i)),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice.goTo != null) {
      final target = sheet.problems.where((x) => x.id == choice.goTo).firstOrNull;
      if (target != null) {
        controller.select(target.id);
        _goToProblem(target);
      }
      return;
    }
    final failed = await _exportPdf(onlyPages: choice.pages.length == _totalPages ? null : choice.pages, name: name);
    if (failed == null && choice.mark && part != null && course != null) await controller.courses?.markHandedIn(course.folderId, part.id);
  }

  /// Puts the question as a picture at the top of [page]: the person's to move, and part of what is handed in.
  Future<void> _pinQuestion(int page, ({Uint8List png, int width, int height}) question) async {
    final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'images'));
    await dir.create(recursive: true);
    final id = NoteRepository.newId();
    final file = p.join(dir.path, '${widget.noteId}-$id.png');
    await File(file).writeAsBytes(question.png);
    if (!mounted) return;
    var width = _paperWidth - 48, height = width * question.height / question.width;
    final most = _heightOf(page) * 0.5;
    if (height > most) {
      width *= most / height;
      height = most;
    }
    _inkShows(() {
      _imagesPerPage.putIfAbsent(page, () => []).add(ImageItem(id: id, path: file, position: const Offset(24, 24), size: Size(width, height), author: _authorship.current, layer: _placeLayer));
    });
    _scheduleSave();
  }
}
