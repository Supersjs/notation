import 'package:flutter/material.dart' hide Text;
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/language.dart';
import '../l10n/text.dart';
import '../review/deadlines.dart';
import '../review/grades.dart';
import '../style/paper_tokens.dart';
import 'course_header.dart' show gradeText;

/// What the person chose in the sheet of a deadline.
enum _DeadlineAction { openCourse }

/// What a deadline is (tapped in the calendar or in "Due next"): the course, the part, when it is due and how much it counts, with
/// what can be done about it. [onOpenCourse] null: the course cannot be opened from here.
Future<void> showDeadlineSheet(BuildContext context, {required Deadline deadline, required String courseName, void Function(String folderId)? onOpenCourse, DateTime Function()? clock}) async {
  final action = await showModalBottomSheet<_DeadlineAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) {
      final l = MaterialLocalizations.of(context);
      final theme = Theme.of(context);
      final quiet = TextStyle(color: theme.colorScheme.onSurfaceVariant);
      final days = daysUntil(deadline.due, (clock ?? DateTime.now)());
      final when = [
        l.formatFullDate(deadline.due),
        if (deadline.timed) l.formatTimeOfDay(TimeOfDay.fromDateTime(deadline.due), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context)),
      ].join(', ');
      return SingleChildScrollView(
        key: const ValueKey('deadline-sheet'),
        padding: const EdgeInsets.fromLTRB(Paper.gapL, 0, Paper.gapL, Paper.gapXL),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text.verbatim(courseName, style: quiet),
          const SizedBox(height: Paper.gapS),
          Text.verbatim(deadline.part.name, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w300)),
          const SizedBox(height: Paper.gapM),
          Text.verbatim('$when · ${dueWords(days)}', key: const ValueKey('deadline-when')),
          const SizedBox(height: Paper.gapS),
          Text.verbatim(
              deadline.part.counts ? tr('Counts {w} %', {'w': gradeText(GradeScale.percent, deadline.part.weight)}) : tr('Does not count towards the grade'),
              key: const ValueKey('deadline-weight'),
              style: quiet),
          const SizedBox(height: Paper.gapL),
          Wrap(spacing: Paper.gapM, runSpacing: Paper.gapM, children: [
            if (onOpenCourse != null)
              TextButton.icon(
                  key: const ValueKey('deadline-open-course'),
                  onPressed: () => Navigator.pop(context, _DeadlineAction.openCourse),
                  icon: const Icon(Symbols.folder_open),
                  label: Text('Open the course')),
          ]),
        ]),
      );
    },
  );
  if (action == _DeadlineAction.openCourse) onOpenCourse!(deadline.course.folderId);
}
