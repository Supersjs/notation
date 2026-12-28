import 'package:flutter_test/flutter_test.dart';
import 'package:notes/pdf/question_split.dart';
import 'package:notes/review/mastery.dart';
import 'package:notes/review/mastery_repository.dart';
import 'package:notes/review/past_papers.dart';
import 'package:notes/review/problem_sheet.dart';

SheetProblem _q(String id, {List<Place> places = const [], String? topic}) => SheetProblem(id: id, cut: const SheetCut(page: 0, y: 0, label: '1'), places: places, topic: topic);

void main() {
  test('topics that come up often and are known badly come first, and what was not found comes last', () {
    final now = DateTime(2026, 12, 28);
    final papers = [
      ProblemSheet(noteId: 'p1', past: true, problems: [_q('a', places: const [Place('eigen')]), _q('b', places: const [Place('trace')]), _q('c')]),
      ProblemSheet(noteId: 'p2', past: true, problems: [_q('d', places: const [Place('eigen')]), _q('e', places: const [Place('gone')], topic: 'Trace')]),
    ];
    final index = MasteryIndex.of(const [], [MasteryEntry(id: '1', noteId: 'trace', at: now.subtract(const Duration(hours: 1)), score: 1, kind: MasteryEntry.mock)]);
    const titles = {'eigen': 'Eigenvalues', 'trace': 'Trace'};
    final topics = paperTopics(papers, title: (id) => titles[id], index: index, now: now);
    expect([for (final t in topics) t.name], ['Eigenvalues', 'Trace', '']);
    expect([for (final t in topics) t.papers], [2, 2, 1]);
    expect(topics.first.recall, isNull);
    expect(topics[1].recall, greaterThan(0.6));
    expect(topics[1].questions.length, 2);
  });
}
