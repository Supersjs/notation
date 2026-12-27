/// Opens what a maker made ([Made]): a quiz, a practice exam, cards, a summary or guide, the weak places, a proposal of study sessions.
/// Whether it may be shown is asked afresh at the tap; what was deleted or is locked now is said so, never shown.
library;

import 'package:flutter/material.dart' hide Text;

import '../ai/note_ai.dart';
import '../ai/student_context.dart';
import '../ai/study_makers.dart';
import '../ai/text_provider.dart';
import '../ai/ai_service.dart';
import '../data/learning_repository.dart';
import '../l10n/language.dart';
import '../l10n/text.dart';
import '../util/user_message.dart';
import '../widgets/chat_text.dart';
import 'job_desk.dart';
import 'mastery_widgets.dart' show recallPercent;
import 'mock_exam_screen.dart';
import 'note_ai_sheet.dart';
import 'quiz_launch.dart';
import 'review_view.dart';
import 'study_plan_screen.dart';

/// Opens [made]. [jobId] and [step]: the step of a job it belongs to, which is done once its proposed sessions are approved.
/// Gives back whether proposed sessions were approved.
/// [openNote] is used in place of the desk's way to a note (a dialog that has to close first).
Future<bool> openMade(BuildContext context, JobDesk desk, Made made, {String? jobId, int? step, void Function(String noteId, int? page)? openNote}) async {
  var approved = false;
  try {
    final why = await _open(context, desk, made, jobId: jobId, step: step, openNote: openNote ?? desk.openNote, onApproved: () => approved = true);
    if (why != null && context.mounted) await _say(context, why);
  } catch (e) {
    if (context.mounted) await _say(context, userMessage(e));
  }
  return approved;
}

Future<void> _say(BuildContext context, String text) => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('made-open-problem'),
        content: Text.verbatim(text),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ),
    );

/// Null when it was opened; else why it was not.
Future<String?> _open(BuildContext context, JobDesk desk, Made made, {String? jobId, int? step, void Function(String noteId, int? page)? openNote, required VoidCallback onApproved}) async {
  final locked = tr('A note it is about is locked or was deleted.');
  final deleted = tr('It was deleted.');
  if ((await desk.makers.readable(made.noteIds)).length != made.noteIds.length) return locked;
  if (!context.mounted) return null;
  switch (made.kind) {
    case MadeKind.quiz:
      final quizzes = desk.quizzes;
      if (made.id == null || await quizzes.load(made.id!) == null) return deleted;
      final titles = await desk.titles(made.noteIds);
      final provider = desk.ai.provider;
      if (!context.mounted) return null;
      await pushQuizRunner(context,
          quizzes: quizzes,
          quizId: made.id!,
          cards: desk.cards,
          mastery: desk.mastery,
          noteTitles: titles,
          clock: desk.now,
          marker: quizMarker(provider == null || provider.state != ProviderState.ready ? null : (p, {maxTokens = 900, cancel}) => AiService.completeWhole(provider, p, maxTokens: maxTokens, cancel: cancel)));
    case MadeKind.exam:
      final exam = made.id == null ? null : await desk.exams.load(made.id!);
      final courses = desk.courses;
      if (exam == null || courses == null) return deleted;
      if (!context.mounted) return null;
      await openMockExam(context, exam: exam, cards: desk.cards, exams: desk.exams, courses: courses, tools: ExamTools(papers: desk.papers, maker: desk.planner?.maker, mastery: desk.mastery), clock: desk.now);
    case MadeKind.cards:
      // (all of them, else those of the notes it was made from: it made no new ones)
      final ids = made.madeIds.toSet();
      if (ids.isNotEmpty && (await desk.cards.byIds(ids)).isEmpty) return deleted;
      if (!context.mounted) return null;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => ReviewScreen(cards: desk.cards, cardIds: ids.isEmpty ? null : ids, sources: ids.isEmpty ? made.noteIds : null, repository: desk.notes, clock: desk.now)),
      );
    case MadeKind.text:
      return _openText(context, desk, made, deleted);
    case MadeKind.weak:
      await _openWeak(context, desk, made, openNote);
    case MadeKind.sessions:
      final planner = desk.planner;
      final proposal = planner == null ? null : await desk.makers.proposalOf(made);
      if (planner == null || proposal == null) return tr('The study plan or its notes are not there any more.');
      if (!context.mounted) return null;
      final approved = await Navigator.push<bool>(context, MaterialPageRoute<bool>(builder: (_) => StudyProposalPage(planner: planner, proposal: proposal, unsaved: made.id == null, clock: desk.now)));
      // (only the approval screen's own button writes, and only then is the step done)
      if (approved == true) onApproved();
      if (approved == true && jobId != null && step != null) await desk.runner.approved(jobId, step);
  }
  return null;
}

Future<String?> _openText(BuildContext context, JobDesk desk, Made made, String deleted) async {
  final id = made.id;
  if (id == null) return deleted;
  final noteAi = NoteAi(desk.notes, desk.ai);
  // of one note: where the note's own summary or guide is shown
  final kind = NoteAiKind.values.where((k) => made.madeIds.any((m) => m.startsWith('ai:${k.id}@'))).firstOrNull;
  final titles = await desk.titles({id});
  if (titles.containsKey(id)) {
    var row = kind;
    if (row == null) {
      // (one that was there already: made has no mark of which, so the one there is)
      for (final k in NoteAi.fromSourcesKinds) {
        if (await noteAi.saved(id, k) != null && made.title.startsWith(tr(k.label))) row = k;
      }
    }
    if (row == null || await noteAi.saved(id, row) == null) return deleted;
    if (!context.mounted) return null;
    await showNoteAiSheet(context, noteAi: noteAi, noteId: id, title: titles[id]!, initial: row, prepare: () async {}, cards: desk.cards);
    return null;
  }
  // of several notes: the item kept with the first of them
  final item = await LearningRepository(desk.notes.database).get(id);
  final content = item?.data['content'];
  if (item == null || item.removed || content is! String) return deleted;
  if (!context.mounted) return null;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('made-open-text'),
      title: Text.verbatim(made.title),
      content: SizedBox(width: 560, child: SingleChildScrollView(child: ChatText(content, color: Theme.of(context).colorScheme.onSurface))),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    ),
  );
  return null;
}

/// The weak places of the notes of [made], as they are now; each opens its note there.
Future<void> _openWeak(BuildContext context, JobDesk desk, Made made, void Function(String noteId, int? page)? openNote) async {
  // (the person's own view of what is known of them: read also when the tutor is not to use it)
  final source = StudentContextSource(notes: desk.notes, cards: desk.cards, log: desk.mastery, asked: true, now: desk.now);
  final StudentContext known;
  try {
    known = await source.read(within: made.noteIds);
  } finally {
    source.dispose();
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('made-open-weak'),
      title: const Text('Weak places'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (known.weak.isEmpty) const Text('Nothing is weak right now.'),
            for (final w in known.weak)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text.verbatim(w.title),
                subtitle: w.page == null ? null : Text.verbatim(tr('Page {n}', {'n': w.page! + 1})),
                trailing: Text.verbatim(recallPercent(w.recall)),
                onTap: openNote == null
                    ? null
                    : () {
                        Navigator.pop(context);
                        openNote(w.noteId, w.page);
                      },
              ),
          ]),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    ),
  );
}
