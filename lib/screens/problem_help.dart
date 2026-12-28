/// "Help me with this" on a problem of a sheet: a hint, then a step, then the solution, and a check of what was written. In a course
/// that drafts first the solution is there at once. Seeing the solution counts the problem as not known, a check counts as it comes
/// out (see `ProblemSheetRepository.record`).
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import '../ai/ai_prompt.dart';
import '../ai/ai_service.dart';
import '../ai/ai_texts.dart';
import '../ai/text_provider.dart';
import '../ai/tutor.dart';
import '../l10n/language.dart';
import '../l10n/text.dart';
import '../review/ai_role.dart';
import '../review/problem_sheet.dart';
import '../style/paper_tokens.dart';
import '../util/user_message.dart';
import '../widgets/chat_text.dart';

/// The help the model gave for a problem.
typedef SheetHelpText = ({String hint, String step, String solution});

final _part = RegExp(r'^[ \t*#]*(hint|step|solution)[ \t*]*:[ \t*]*', caseSensitive: false, multiLine: true);

/// The three parts of a reply to [AiTask.sheetHelp]; null when it has no solution.
SheetHelpText? parseSheetHelp(String reply) {
  final marks = _part.allMatches(reply).toList();
  final parts = <String, String>{};
  for (var i = 0; i < marks.length; i++) {
    parts.putIfAbsent(marks[i].group(1)!.toLowerCase(), () => reply.substring(marks[i].end, i + 1 < marks.length ? marks[i + 1].start : reply.length).trim());
  }
  final solution = parts['solution'] ?? '';
  return solution.isEmpty ? null : (hint: parts['hint'] ?? '', step: parts['step'] ?? '', solution: solution);
}

/// What the person wrote for a problem: its words as far as they are known, and a picture of it.
typedef SheetAttempt = ({String text, AiImage? picture});

class ProblemHelpDialog extends StatefulWidget {
  final String title;

  /// The words of the problem (empty for a scan) and a picture of it, for a model that sees pictures.
  final String question;
  final AiImage? questionPicture;

  final AiRole role;
  final AiService ai;
  final Future<SheetAttempt> Function() attempt;

  /// The most help that was shown before.
  final ProblemHelp helped;

  /// Help was shown (a hint or a step).
  final Future<void> Function(ProblemHelp help) onHelp;

  /// The solution was shown, or a check had a result.
  final Future<void> Function(ProblemResult result) onResult;

  /// What the model gave before, kept while the note is open; and where to keep it.
  final SheetHelpText? kept;
  final void Function(SheetHelpText help) keep;

  const ProblemHelpDialog(
      {super.key, required this.title, required this.question, this.questionPicture, required this.role, required this.ai, required this.attempt, this.helped = ProblemHelp.none, required this.onHelp, required this.onResult, this.kept, required this.keep});

  @override
  State<ProblemHelpDialog> createState() => _ProblemHelpDialogState();
}

class _ProblemHelpDialogState extends State<ProblemHelpDialog> {
  SheetHelpText? _help;
  String? _error;
  bool _busy = false;
  late ProblemHelp _shown = widget.helped;

  /// What a check found, in words.
  String? _checked;

  final _cancel = AiCancel();

  bool get _draft => widget.role == AiRole.draftFirst;

  @override
  void initState() {
    super.initState();
    _help = widget.kept;
    unawaited(_start());
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    if (_help == null) await _ask();
    if (!mounted || _help == null) return;
    // (a course that drafts first shows the solution at once, the other begins with the hint)
    await _show(_draft ? ProblemHelp.answer : (_shown == ProblemHelp.none ? ProblemHelp.hint : _shown));
  }

  Future<void> _ask() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picture = widget.ai.canSeeImages ? widget.questionPicture : null;
      final words = widget.question.trim().isNotEmpty ? widget.question : (picture == null ? '' : AiTexts.sheetQuestionPicture.fill());
      if (words.isEmpty) throw StateError(tr('The words of this problem cannot be read, and the AI model sees no pictures.'));
      var prompt = widget.ai.template(AiTask.sheetHelp).fill({'problem': words.length > 4000 ? words.substring(0, 4000) : words}, format: AiTexts.sheetHelpFormat.fill(), exact: true);
      if (picture != null) prompt = prompt.withImages([picture]);
      final help = parseSheetHelp(await widget.ai.generate(prompt, maxTokens: 1500, cancel: _cancel));
      if (!mounted) return;
      if (help == null) {
        _error = tr('The AI gave no solution in the form asked for. Try again.');
      } else {
        _help = help;
        widget.keep(help);
      }
    } catch (e) {
      if (mounted) _error = userMessage(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _show(ProblemHelp help) async {
    setState(() {
      if (help.index > _shown.index) _shown = help;
    });
    if (help == ProblemHelp.answer) {
      await widget.onResult(ProblemResult.shown);
    } else {
      await widget.onHelp(help);
    }
  }

  Future<void> _check() async {
    final help = _help;
    if (help == null) return;
    setState(() {
      _busy = true;
      _checked = null;
    });
    try {
      final attempt = await widget.attempt();
      final picture = widget.ai.canSeeImages ? attempt.picture : null;
      final written = [attempt.text.trim(), if (picture != null) AiTexts.sheetAttemptPicture.fill()].where((s) => s.isNotEmpty).join('\n');
      if (written.isEmpty) {
        if (mounted) _checked = tr('Nothing written here can be read yet.');
        return;
      }
      var prompt = tutorMarkPrompt(TutorQuestion(kind: TutorKind.text, prompt: widget.question.trim().isEmpty ? AiTexts.sheetQuestionPicture.fill() : widget.question, answer: help.solution), written);
      final pictures = [if (widget.ai.canSeeImages) ?widget.questionPicture, ?picture];
      if (pictures.isNotEmpty) prompt = prompt.withImages(pictures);
      final verdict = parseTutorVerdict(await widget.ai.generate(prompt, maxTokens: 300, cancel: _cancel));
      if (!mounted) return;
      if (verdict == null) {
        _checked = tr('The AI gave no verdict. Try again.');
        return;
      }
      _checked = [verdict.right ? tr('This is right.') : (verdict.partly ? tr('This is partly right.') : tr('This is not right yet.')), verdict.sentence].join(' ').trim();
      // (partly right is mostly work that is not finished: nothing is written down of it)
      if (!verdict.partly) await widget.onResult(verdict.right ? ProblemResult.right : ProblemResult.wrong);
    } catch (e) {
      if (mounted) _checked = userMessage(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _section(BuildContext context, String title, String text, Key key) => Padding(
        key: key,
        padding: const EdgeInsets.only(top: Paper.gapL),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: Paper.gapS),
          ChatText(text, color: Theme.of(context).colorScheme.onSurface),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final help = _help;
    final quiet = Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final hasStep = help != null && help.step.isNotEmpty;
    return AlertDialog(
      title: Text.verbatim(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (widget.question.isNotEmpty) Text.verbatim(widget.question, maxLines: 6, overflow: TextOverflow.ellipsis),
          if (help != null && !_draft && help.hint.isNotEmpty && _shown.index >= ProblemHelp.hint.index) _section(context, 'Hint', help.hint, const ValueKey('help-hint')),
          if (help != null && !_draft && hasStep && _shown.index >= ProblemHelp.step.index) _section(context, 'The first step', help.step, const ValueKey('help-step')),
          if (help != null && (_shown == ProblemHelp.answer || _draft)) _section(context, 'Solution', help.solution, const ValueKey('help-solution')),
          if (_checked case final text?) Padding(padding: const EdgeInsets.only(top: Paper.gapL), child: Text.verbatim(text, key: const ValueKey('help-checked'))),
          if (_busy) const Padding(padding: EdgeInsets.only(top: Paper.gapL), child: LinearProgressIndicator()),
          if (_error case final error?) ...[
            Padding(padding: const EdgeInsets.only(top: Paper.gapL), child: Text.verbatim(error, key: const ValueKey('help-error'))),
            TextButton(onPressed: () => unawaited(_start()), child: const Text('Try again')),
          ],
          if (help != null) ...[
            const SizedBox(height: Paper.gapL),
            Wrap(spacing: Paper.gapM, runSpacing: Paper.gapM, children: [
              if (!_draft && hasStep && _shown.index < ProblemHelp.step.index) OutlinedButton(key: const ValueKey('help-next'), onPressed: _busy ? null : () => unawaited(_show(ProblemHelp.step)), child: const Text('Next hint')),
              OutlinedButton(key: const ValueKey('help-check'), onPressed: _busy ? null : () => unawaited(_check()), child: const Text('Check what I wrote')),
              if (!_draft && _shown != ProblemHelp.answer) TextButton(key: const ValueKey('help-answer'), onPressed: _busy ? null : () => unawaited(_show(ProblemHelp.answer)), child: const Text('Show me the solution')),
            ]),
          ],
          const SizedBox(height: Paper.gapL),
          Text(_draft ? 'This course drafts first: the solution is shown at once, and the problem then counts as not known.' : 'In this course you do it first: the solution comes when you ask for it, and the problem then counts as not known.', style: quiet),
        ]),
      ),
      actions: [TextButton(key: const ValueKey('help-close'), onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}
