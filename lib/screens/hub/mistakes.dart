/// The Learning hub narrowed to what went wrong (see review/mistakes.dart).
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:material_symbols_icons/symbols.dart';

import '../../data/card_repository.dart';
import '../../data/learning_repository.dart';
import '../../data/note_repository.dart';
import '../../l10n/language.dart';
import '../../l10n/text.dart';
import '../../review/mistakes.dart';
import '../../review/mock_exam.dart';
import '../../review/quiz.dart';
import '../../style/paper_tokens.dart';
import 'common.dart';

class HubMistakes extends StatefulWidget {
  final NoteRepository repository;
  final HubScope scope;
  final CardRepository cards;
  final MockExamRepository? exams;
  final void Function(String noteId, int? page)? onOpenNoteAt;

  const HubMistakes({super.key, required this.repository, required this.scope, required this.cards, this.exams, this.onOpenNoteAt});

  @override
  State<HubMistakes> createState() => _HubMistakesState();
}

class _HubMistakesState extends State<HubMistakes> {
  List<Mistake>? _all;
  StreamSubscription<void>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.cards.changes.listen((_) => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final quizzes = await QuizRepository(LearningRepository(widget.repository.database)).all();
    final all = mistakesOf(cards: await widget.cards.all(), quizzes: quizzes, exams: await widget.exams?.all() ?? const []);
    if (mounted) setState(() => _all = all);
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    if (all == null) return const Center(child: CircularProgressIndicator.adaptive());
    final scope = widget.scope;
    // (in one course only what is about one of its notes)
    final shown = [for (final m in all) if (scope.all || (m.noteId != null && scope.hasNote(m.noteId!))) m];
    if (shown.isEmpty) return const Center(child: Padding(padding: EdgeInsets.all(Paper.gapXL), child: Text('Nothing has gone wrong here yet.')));
    final titles = scope.noteTitles;
    return ListView.builder(
      key: const ValueKey('hub-mistakes'),
      itemCount: shown.length,
      itemBuilder: (context, i) {
        final m = shown[i];
        final where = [
          switch (m.kind) { MistakeKind.card => tr('Flashcard'), MistakeKind.quiz => tr('Quiz'), MistakeKind.exam => tr('Practice exam') },
          if (m.from.isNotEmpty) m.from,
          if (m.noteId != null) ?titles[m.noteId],
          if (m.page != null) tr('page {n}', {'n': m.page! + 1}),
        ].join(' · ');
        final open = widget.onOpenNoteAt;
        return ListTile(
          key: ValueKey('mistake-${m.id}'),
          leading: Icon(switch (m.kind) { MistakeKind.card => Symbols.style, MistakeKind.quiz => Symbols.quiz, MistakeKind.exam => Symbols.assignment }),
          title: Text.verbatim(m.text.isEmpty ? tr('A question shown as a picture') : m.text, maxLines: 3, overflow: TextOverflow.ellipsis),
          subtitle: Text.verbatim(where),
          onTap: open == null || m.noteId == null ? null : () => open(m.noteId!, m.page),
        );
      },
    );
  }
}
