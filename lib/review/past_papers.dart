/// The past papers of a course, question by question: which topics come up often and how well they are known. A topic is a set of
/// places in the person's notes (never an id of the knowledge graph, which changes each time the graph is made). Pure.
library;

import 'mastery.dart';
import 'problem_sheet.dart';

/// One question of a paper: the paper's note and the question.
typedef PaperQuestion = ({String noteId, SheetProblem question});

class PaperTopic {
  /// Empty: the questions for which nothing was found in the notes.
  final String name;
  final List<PaperQuestion> questions;

  /// In how many of the papers it came up.
  final int papers;

  /// Where it is in the notes.
  final List<Place> places;

  /// How likely it is remembered; null: never tried.
  final double? recall;

  const PaperTopic(this.name, this.questions, {required this.papers, this.places = const [], this.recall});
}

/// The topics of the questions of [papers], those that come up often and are known badly first ([papers] out of all of them, times
/// what is missing of the recall; never tried counts as not known). A question is in the topic the person put it in, else in that of
/// the note its first place is in ([title] of a note; null: the note is not there any more).
List<PaperTopic> paperTopics(List<ProblemSheet> papers, {required String? Function(String noteId) title, required MasteryIndex index, required DateTime now}) {
  final byName = <String, List<PaperQuestion>>{};
  for (final paper in papers) {
    for (final q in paper.problems) {
      final place = q.places.where((p) => title(p.noteId) != null).firstOrNull;
      final name = q.topic ?? (place == null ? '' : title(place.noteId)!);
      (byName[name] ??= []).add((noteId: paper.noteId, question: q));
    }
  }
  final out = [
    for (final e in byName.entries)
      () {
        final places = {for (final q in e.value) ...q.question.places.where((p) => title(p.noteId) != null)}.toList();
        return PaperTopic(e.key, e.value, papers: {for (final q in e.value) q.noteId}.length, places: places, recall: places.isEmpty ? null : index.recallAt(places, now).recall);
      }(),
  ];
  double weight(PaperTopic t) => t.papers / (papers.isEmpty ? 1 : papers.length) * (1 - (t.recall ?? 0));
  return out
    ..sort((a, b) {
      // (what was not found stays at the end)
      if (a.name.isEmpty != b.name.isEmpty) return a.name.isEmpty ? 1 : -1;
      final w = weight(b).compareTo(weight(a));
      if (w != 0) return w;
      final p = b.papers.compareTo(a.papers);
      return p != 0 ? p : a.name.compareTo(b.name);
    });
}
