/// Sheet problems that are not solved, offered as parts of a study plan. Only what is ticked is added.
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:material_symbols_icons/symbols.dart';

import '../data/note_repository.dart';
import '../l10n/language.dart';
import '../l10n/text.dart';
import '../review/study_edits.dart';
import '../review/study_material.dart';
import '../review/study_planner.dart';
import '../review/unsolved_problems.dart';

/// How long a problem is given in a plan.
const problemPartMinutes = 20;

/// The part of the problem [u], called [sheet]: at the first place it is about, else at its page of the sheet.
StudyUnit problemPart(UnsolvedProblem u, String sheet) {
  final place = u.problem.places.firstOrNull;
  final page = place == null ? u.problem.cut.page : place.page;
  return StudyUnit(
      id: 'sheet#${u.problem.id}',
      noteId: place?.noteId ?? u.sheet.noteId,
      title: tr('{sheet}, problem {n}', {'sheet': sheet, 'n': u.problem.label}),
      fromPage: page,
      toPage: page,
      minutes: problemPartMinutes,
      edited: true);
}

/// A button that offers the unsolved problems not already among [parts]; nothing when there are none.
class AddProblemParts extends StatefulWidget {
  final StudyPlanner planner;
  final List<StudyUnit> parts;
  final void Function(List<UnitEdit> edits) onAdd;
  final DateTime Function()? clock;

  const AddProblemParts({super.key, required this.planner, required this.parts, required this.onAdd, this.clock});

  @override
  State<AddProblemParts> createState() => _AddProblemPartsState();
}

class _AddProblemPartsState extends State<AddProblemParts> {
  List<(UnsolvedProblem, String)> _found = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final found = await unsolvedProblems(widget.planner.problemSheets);
    if (found.isEmpty) return;
    final titles = await widget.planner.problemSheets.titles({for (final u in found) u.sheet.noteId});
    if (mounted) setState(() => _found = [for (final u in found) if (titles[u.sheet.noteId] case final title?) (u, title)]);
  }

  Future<void> _ask(List<(UnsolvedProblem, String)> offered) async {
    final chosen = <String>{};
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Problems not solved'),
          scrollable: true,
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (u, title) in offered)
                CheckboxListTile.adaptive(
                  key: ValueKey('problem-part-${u.problem.id}'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: chosen.contains(u.problem.id),
                  title: Text.verbatim(tr('{sheet}, problem {n}', {'sheet': title, 'n': u.problem.label})),
                  onChanged: (v) => setState(() => v ?? false ? chosen.add(u.problem.id) : chosen.remove(u.problem.id)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(key: const ValueKey('problem-parts-add'), onPressed: () => Navigator.pop(context, true), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;
    final now = (widget.clock ?? DateTime.now)().millisecondsSinceEpoch;
    widget.onAdd([for (final (u, title) in offered) if (chosen.contains(u.problem.id)) UnitEdit.add(NoteRepository.newId(), now, problemPart(u, title))]);
  }

  @override
  Widget build(BuildContext context) {
    final have = {for (final p in widget.parts) p.id};
    final offered = [for (final f in _found) if (!have.contains('sheet#${f.$1.problem.id}')) f];
    if (offered.isEmpty) return const SizedBox.shrink();
    return OutlinedButton.icon(key: const ValueKey('part-add-problems'), onPressed: () => unawaited(_ask(offered)), icon: const Icon(Symbols.assignment), label: const Text('Add problems you have not solved'));
  }
}
