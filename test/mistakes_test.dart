import 'package:flutter_test/flutter_test.dart';
import 'package:notes/review/mistakes.dart';
import 'package:notes/review/mock_exam.dart';
import 'package:notes/review/quiz.dart';

void main() {
  test('the last answer to a quiz question and the lost points of an exam are mistakes', () {
    final quiz = SavedQuiz(
      const Quiz(id: 'q', name: 'Week 3'),
      [QuizItem(id: 'a', type: QuizType.free, prompt: 'What is a trace?', answer: 'x'), QuizItem(id: 'b', type: QuizType.free, prompt: 'What is a rank?', answer: 'y')],
      [
        QuizAttempt(at: DateTime(2026, 12, 1), answers: const [QuizAnswer(questionId: 'a', correct: false, score: 0), QuizAnswer(questionId: 'b', correct: false, score: 0)]),
        QuizAttempt(at: DateTime(2026, 12, 2), answers: const [QuizAnswer(questionId: 'b', correct: true, score: 10)]),
      ],
    );
    final exam = MockExam(id: 'e', title: 'Mock', minutes: 30, cardIds: const ['c1', 'c2'], finishedAt: DateTime(2026, 12, 3), marks: const {'c1': Mark.partly, 'c2': Mark.right});
    final found = mistakesOf(quizzes: [quiz], exams: [exam]);
    expect([for (final m in found) m.kind], [MistakeKind.exam, MistakeKind.quiz]);
    expect(found.last.text, 'What is a trace?');
    expect(found.first.from, 'Mock');
  });
}
