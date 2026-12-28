/// What went wrong, in one list: flashcards forgotten and maths mistakes kept as cards, quiz questions answered wrong the last time,
/// and questions of practice exams that lost points. Read from what is kept anyway: nothing is stored for it.
library;

import '../algebra/mistake_card.dart';
import '../data/card_repository.dart';
import 'mock_exam.dart';
import 'quiz.dart';

enum MistakeKind { card, quiz, exam }

/// One of them. [text] is empty for a question that is only a picture; [from] is the quiz or exam it was in (empty for a card);
/// [noteId] is the note it is about, if it is about one.
typedef Mistake = ({MistakeKind kind, String id, String text, String from, String? noteId, int? page, DateTime? at});

/// A mistake card counts as learnt once it is not asked again for this many days.
const _learntDays = 21;

bool _noteSource(String source) => source != CardRepository.graphSource && source != CardRepository.pictureSource && !source.startsWith('anki:') && !source.startsWith(CardRepository.handPrefix);

String _front(String front) => front.startsWith('{') ? '' : mistakeLineOf(front);

/// The mistakes there are, the latest first. A card that a practice exam lost points on is named once, for the exam.
List<Mistake> mistakesOf({Iterable<ReviewCard> cards = const [], Iterable<SavedQuiz> quizzes = const [], Iterable<MockExam> exams = const []}) {
  final byId = {for (final c in cards) c.id: c};
  final out = <Mistake>[];
  final inExam = <String>{};
  for (final e in [...exams]..sort((a, b) => (b.finishedAt ?? DateTime(0)).compareTo(a.finishedAt ?? DateTime(0)))) {
    if (!e.marked) continue;
    for (final id in e.cardIds) {
      // (the latest exam says how it stands)
      if (e.marks[id] == Mark.right || !inExam.add(id)) continue;
      final card = byId[id]?.card ?? e.inline[id]?.card;
      final source = byId[id]?.source ?? e.inline[id]?.source;
      out.add((kind: MistakeKind.exam, id: '${e.id}/$id', text: card == null ? '' : _front(card.front), from: e.title, noteId: source != null && _noteSource(source) ? source : null, page: card?.page, at: e.finishedAt));
    }
  }
  for (final c in byId.values) {
    if (inExam.contains(c.id)) continue;
    final wrong = c.schedule.lapses > 0 || isMistakeCard(c.card.front);
    if (!wrong || c.schedule.interval >= _learntDays) continue;
    out.add((kind: MistakeKind.card, id: c.id, text: _front(c.card.front), from: '', noteId: _noteSource(c.source) ? c.source : null, page: c.card.page, at: c.schedule.lastReview));
  }
  for (final q in quizzes) {
    // (the last answer to each question says how it stands)
    final last = <String, ({bool right, DateTime at})>{};
    for (final a in [...q.attempts]..sort((a, b) => a.at.compareTo(b.at))) {
      for (final answer in a.answers) {
        last[answer.questionId] = (right: answer.correct, at: a.at);
      }
    }
    for (final item in q.questions) {
      final answered = last[item.id];
      if (answered == null || answered.right) continue;
      out.add((kind: MistakeKind.quiz, id: item.id, text: item.prompt, from: q.quiz.name, noteId: (item.noteId?.isEmpty ?? true) ? null : item.noteId, page: item.page, at: answered.at));
    }
  }
  return out..sort((a, b) => (b.at ?? DateTime(0)).compareTo(a.at ?? DateTime(0)));
}
