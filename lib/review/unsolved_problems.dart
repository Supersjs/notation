/// The problems of problem sheets that are not solved: stuck, failed or left. They are offered where a study plan and a practice exam
/// are made, and never put into either unasked.
library;

import 'problem_sheet.dart';

typedef UnsolvedProblem = ({ProblemSheet sheet, SheetProblem problem});

/// Those of the sheets among [noteIds] (null: of all of them).
Future<List<UnsolvedProblem>> unsolvedProblems(ProblemSheetRepository sheets, [Set<String>? noteIds]) async => [
      for (final s in await sheets.all())
        if (!s.past && (noteIds == null || noteIds.contains(s.noteId)))
          for (final p in s.problems)
            if (p.unsolved) (sheet: s, problem: p),
    ];
