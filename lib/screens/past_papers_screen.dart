/// The past papers of a course by question (see past_papers.dart): add a paper, see which topics come up and how well they are
/// known, correct where a question belongs, and practise the questions.
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:material_symbols_icons/symbols.dart';

import '../data/card_repository.dart';
import '../data/note_repository.dart';
import '../l10n/language.dart';
import '../l10n/text.dart';
import '../pdf/question_split.dart';
import '../review/course.dart';
import '../review/mastery.dart';
import '../review/mock_exam.dart';
import '../review/mock_paper.dart';
import '../review/past_papers.dart';
import '../review/problem_sheet.dart';
import '../style/paper_tokens.dart';
import '../util/user_message.dart';
import 'mock_exam_screen.dart';
import 'place_finder.dart';

class PastPapersScreen extends StatefulWidget {
  final NoteRepository notes;
  final CardRepository cards;
  final MockExamRepository exams;
  final CourseRepository courses;
  final Course course;
  final String name;
  final List<String> noteIds;

  /// What a practice exam can use; its `papers` reads the PDFs and its `mastery` keeps what the marking shows.
  final ExamTools tools;
  final MasteryIndex Function() index;
  final PlaceFinder find;
  final DateTime Function()? clock;

  const PastPapersScreen(
      {super.key, required this.notes, required this.cards, required this.exams, required this.courses, required this.course, required this.name, required this.noteIds, required this.tools, required this.index, required this.find, this.clock});

  @override
  State<PastPapersScreen> createState() => _PastPapersScreenState();
}

class _PastPapersScreenState extends State<PastPapersScreen> {
  late final ProblemSheetRepository _repository = ProblemSheetRepository(widget.cards.learning);
  List<ProblemSheet> _papers = const [];
  Map<String, String> _titles = const {};
  bool _loaded = false;

  /// What is being done, shown while it is.
  String? _busy;
  StreamSubscription<void>? _sub;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _sub = _repository.changes.listen((_) => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final here = widget.noteIds.toSet();
    final papers = [for (final p in await _repository.papers()) if (here.contains(p.noteId)) p];
    final titles = {for (final n in await widget.notes.listNotes()) if (here.contains(n.id) && !n.locked) n.id: n.shownTitle};
    if (!mounted) return;
    setState(() {
      _papers = [for (final p in papers) if (titles.containsKey(p.noteId)) p]..sort((a, b) => titles[a.noteId]!.compareTo(titles[b.noteId]!));
      _titles = titles;
      _loaded = true;
    });
  }

  List<PaperTopic> get _topics => paperTopics(_papers, title: (id) => _titles[id], index: widget.index(), now: _now());

  Future<void> _while(String what, Future<void> Function() work) async {
    if (_busy != null) return;
    setState(() => _busy = what);
    try {
      await work();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text.verbatim(userMessage(e))));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _add() async {
    final reader = widget.tools.papers!;
    final have = {for (final p in _papers) p.noteId};
    final choices = [for (final p in await reader.pdfNotes(widget.noteIds)) if (!have.contains(p.id)) p];
    if (!mounted) return;
    final chosen = await showDialog<PaperNote>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Add a paper'),
        children: [
          if (choices.isEmpty) const Padding(padding: EdgeInsets.symmetric(horizontal: Paper.gapXL), child: Text('There is no PDF note in this course that is not added already.')),
          for (final p in choices) SimpleDialogOption(key: ValueKey('paper-add-${p.id}'), onPressed: () => Navigator.pop(context, p), child: Text.verbatim(p.title.trim().isEmpty ? tr('Untitled') : p.title)),
        ],
      ),
    );
    if (chosen == null) return;
    await _while(tr('Reading the paper...'), () async {
      final lines = await reader.lines(chosen.id);
      if (lines.isEmpty) throw StateError(tr('The pages of this PDF could not be drawn.'));
      await _repository.readPaper(chosen.id, SheetSplit(PaperReader.questionsOf(lines)), lines.length);
      final sheet = await _repository.of(chosen.id);
      if (sheet == null) return;
      final papers = {chosen.id, for (final p in _papers) p.noteId};
      // (the notes a question can be about: no paper and no problem sheet)
      final sheets = {for (final s in await _repository.all()) s.noteId};
      final lectures = {for (final id in widget.noteIds) if (!papers.contains(id) && !sheets.contains(id)) id};
      for (var i = 0; i < sheet.problems.length; i++) {
        final q = sheet.problems[i];
        if (q.places.isNotEmpty || q.placesByHand) continue;
        final places = await widget.find(problemText(lines, sheet.cuts, i), lectures);
        if (places.isNotEmpty) await _repository.setPlaces(chosen.id, q, places);
      }
    });
    await _load();
  }

  /// A practice exam of [questions]: each a card with its picture, as the pages of a past paper are.
  Future<void> _practise(List<PaperQuestion> questions) => _while(tr('Drawing the pages of the paper...'), () async {
        final wanted = <String, Set<String>>{};
        for (final q in questions) {
          (wanted[q.noteId] ??= {}).add(q.question.id);
        }
        final (:ids, :made) = await questionCards(widget.tools.papers!, widget.cards, wanted);
        if (ids.isEmpty) throw StateError(tr('The pages of this PDF could not be drawn.'));
        final exam = await saveMockExam(widget.cards, widget.exams, courseId: widget.course.folderId, title: tr('Practice exam: {name}', {'name': widget.name}), minutes: (ids.length * 15).clamp(1, 180), ids: ids, made: made, startedAt: _now());
        if (!mounted) return;
        await openMockExam(context, exam: exam, cards: widget.cards, exams: widget.exams, courses: widget.courses, tools: widget.tools, clock: widget.clock);
      });

  @override
  Widget build(BuildContext context) {
    final topics = _topics;
    final questions = [for (final t in topics) ...t.questions];
    return Scaffold(
      appBar: AppBar(title: Text.verbatim(tr('Past exams of {course}', {'course': widget.name}))),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator.adaptive())
          : ListView(padding: const EdgeInsets.all(Paper.gapL), children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(key: const ValueKey('paper-add'), onPressed: _busy != null ? null : () => unawaited(_add()), icon: const Icon(Symbols.add), label: const Text('Add a paper')),
              ),
              if (_busy case final what?) Padding(padding: const EdgeInsets.only(top: Paper.gapM), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text.verbatim(what), const LinearProgressIndicator()])),
              const SizedBox(height: Paper.gapM),
              if (_papers.isEmpty)
                const Text('Add a past paper to see which topics come up.')
              else
                Text.verbatim(tr('Papers: {p}, questions: {q}. Sorted by how often a topic came up and how little of it you know.', {'p': _papers.length, 'q': questions.length})),
              for (final t in topics) _topic(context, t),
              if (questions.isNotEmpty) ...[
                const SizedBox(height: Paper.gapL),
                Wrap(spacing: Paper.gapM, runSpacing: Paper.gapM, children: [
                  if (topics.length > 2)
                    FilledButton(key: const ValueKey('paper-practise-first'), onPressed: _busy != null ? null : () => unawaited(_practise([...topics[0].questions, ...topics[1].questions])), child: const Text('Practise the first two')),
                  OutlinedButton(key: const ValueKey('paper-exam'), onPressed: _busy != null ? null : () => unawaited(_practise(questions.take(30).toList())), child: const Text('Make a practice exam from these questions')),
                ]),
              ],
            ]),
    );
  }

  String _topicName(PaperTopic t) => t.name.isEmpty ? tr('Nothing found') : t.name;

  String _placeText(Place p) => p.page == null ? _titles[p.noteId]! : '${_titles[p.noteId]!}, ${tr('page {n}', {'n': p.page! + 1})}';

  Widget _topic(BuildContext context, PaperTopic t) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final recall = t.recall;
    return Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: scheme.outlineVariant))),
      child: InkWell(
        key: ValueKey('paper-topic-${t.name}'),
        onTap: () => unawaited(_questions(t)),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Paper.gapM),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.verbatim(_topicName(t), style: Theme.of(context).textTheme.titleSmall),
            Text.verbatim(tr('Came up in {n} of {m} papers', {'n': t.papers, 'm': _papers.length}), style: quiet),
            const SizedBox(height: Paper.gapS),
            Wrap(spacing: Paper.gapM, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (recall != null) SizedBox(width: 140, child: LinearProgressIndicator(value: recall, minHeight: 8, color: recall < weakRecall ? scheme.error : scheme.onSurface)),
              Text.verbatim(recall == null ? tr('Not tested yet') : tr('You remember {r} %', {'r': (recall * 100).round()}), style: quiet),
              TextButton(key: ValueKey('paper-practise-${t.name}'), onPressed: _busy != null ? null : () => unawaited(_practise(t.questions.take(30).toList())), child: const Text('Practise')),
            ]),
            if (t.places.isNotEmpty) Text.verbatim(t.places.take(4).map(_placeText).join(' · '), style: quiet),
          ]),
        ),
      ),
    );
  }

  /// The questions of a topic, each to be moved to another or to another place of the notes.
  Future<void> _questions(PaperTopic topic) async {
    final names = [for (final t in _topics) if (t.name.isNotEmpty) t.name];
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text.verbatim(_topicName(topic)),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final q in topic.questions) ...[
              Text.verbatim('${_titles[q.noteId]!} · ${tr('Question {n}', {'n': q.question.label})}'),
              Wrap(spacing: Paper.gapM, children: [
                TextButton(
                    key: ValueKey('paper-move-${q.question.id}'),
                    onPressed: () async {
                      final name = await _askTopic(context, names);
                      if (name != null) await _repository.setTopic(q.question, name);
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Move to a topic')),
                TextButton(
                    key: ValueKey('paper-place-${q.question.id}'),
                    onPressed: () async {
                      final papers = {for (final p in _papers) p.noteId};
                      final place = await askPlace(context, {for (final e in _titles.entries) if (!papers.contains(e.key)) e.key: e.value});
                      if (place != null) await _repository.setPlaces(q.noteId, q.question, [place], byHand: true);
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Where it is in your notes')),
              ]),
            ],
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
      ),
    );
  }

  Future<String?> _askTopic(BuildContext context, List<String> names) async {
    var typed = '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Move to a topic'),
        scrollable: true,
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final name in names) SimpleDialogOption(onPressed: () => Navigator.pop(context, name), child: Text.verbatim(name)),
          TextField(key: const ValueKey('paper-topic-name'), decoration: InputDecoration(labelText: tr('A new topic')), onChanged: (v) => typed = v, onSubmitted: (v) => Navigator.pop(context, v)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('paper-topic-save'), onPressed: () => Navigator.pop(context, typed), child: const Text('Save')),
        ],
      ),
    );
  }
}
