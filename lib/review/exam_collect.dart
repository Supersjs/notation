/// What of a course's notes is offered for its exam sheet: the definitions and formulas found by plain rules (see card_worthy.dart),
/// the places known least first, as the mastery measure has them. No model is used and no second score is made.
library;

import '../ai/citations.dart' show handwritingMark;
import '../ai/search_passages.dart';
import '../data/note_repository.dart';
import 'card_worthy.dart';
import 'exam_sheet.dart';
import 'mastery.dart';

typedef ExamCandidate = ({ExamLineKind kind, String term, String text, String noteId, int? page, double? recall});

/// A place never tried counts as this much remembered when the list is put in order: after what is known to be weak, before what is
/// known well.
const _untried = 0.5;

/// Those of the notes [noteIds] (a locked one has none), each thing once, weakest place first, else in the order of the notes.
Future<List<ExamCandidate>> examCandidates(NoteRepository notes, Iterable<String> noteIds, MasteryIndex index, DateTime now) async {
  final seen = <String>{};
  final found = <ExamCandidate>[];
  for (final id in noteIds) {
    final recalls = <int?, double?>{};
    for (final chunk in await passagesForSearch(notes, id, spoken: false)) {
      final text = [for (final line in chunk.text.split('\n')) line.startsWith(handwritingMark) ? line.substring(handwritingMark.length) : line].join('\n');
      for (final w in worthyTyped(text)) {
        final kind = w.kind == WorthyKind.formula ? ExamLineKind.formula : ExamLineKind.definition;
        final said = w.kind == WorthyKind.formula ? w.text : '${w.term}\n${w.text}';
        if (!seen.add(said.replaceAll(RegExp(r'\s+'), ' ').toLowerCase())) continue;
        final page = chunk.page;
        final recall = recalls.putIfAbsent(page, () => index.recallAt([Place(id, page)], now).recall);
        found.add((kind: kind, term: kind == ExamLineKind.definition ? w.term : '', text: w.text, noteId: id, page: page, recall: recall));
      }
    }
  }
  final at = {for (final (i, c) in found.indexed) c: i};
  return found
    ..sort((a, b) {
      final c = (a.recall ?? _untried).compareTo(b.recall ?? _untried);
      return c != 0 ? c : at[a]!.compareTo(at[b]!);
    });
}
