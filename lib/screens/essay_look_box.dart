/// "Look over my argument" under the quotes: the assistant names claims without support and passages not used, and asks. In a course set
/// to drafts first it may propose an outline, which goes into the note only when it is accepted.
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:material_symbols_icons/symbols.dart';

import '../ai/text_provider.dart';
import '../l10n/language.dart';
import '../l10n/text.dart';
import '../style/paper_tokens.dart';

class EssayLookBox extends StatefulWidget {
  /// Asks the model; null: the person did not want the texts sent. Throws when it cannot.
  final Future<({String look, String? proposal})?> Function(AiCancel cancel) look;

  /// Puts the proposed outline into the note.
  final void Function(String outline) onAccept;

  const EssayLookBox({super.key, required this.look, required this.onAccept});

  @override
  State<EssayLookBox> createState() => _EssayLookBoxState();
}

class _EssayLookBoxState extends State<EssayLookBox> {
  AiCancel? _running;
  ({String look, String? proposal})? _answer;
  String? _error;

  @override
  void dispose() {
    _running?.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    final cancel = AiCancel();
    setState(() {
      _running = cancel;
      _error = null;
    });
    try {
      final answer = await widget.look(cancel);
      if (mounted && !cancel.cancelled) setState(() => _answer = answer ?? _answer);
    } catch (e) {
      if (mounted && !cancel.cancelled) setState(() => _error = tr('The assistant could not look it over.'));
      debugPrint('looking over an essay failed: $e');
    }
    if (mounted && identical(_running, cancel)) setState(() => _running = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final answer = _answer;
    return Container(
      margin: const EdgeInsets.only(top: Paper.gapL),
      padding: const EdgeInsets.all(Paper.gapM),
      decoration: BoxDecoration(border: Border.all(color: theme.dividerColor), borderRadius: BorderRadius.circular(Paper.radiusPage)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_running != null)
          Row(children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: Paper.gapM),
            Expanded(child: Text(tr('Looking it over...'), style: muted)),
            TextButton(
              onPressed: () => setState(() {
                _running?.cancel();
                _running = null;
              }),
              child: Text(tr('Cancel')),
            ),
          ])
        else
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(key: const ValueKey('essay-look'), icon: const Icon(Symbols.rate_review, size: 18), label: Text(tr('Look over my argument')), onPressed: _look),
          ),
        if (_error != null) Text.verbatim(_error!, style: muted),
        if (answer != null) ...[
          SelectableText(answer.look, style: theme.textTheme.bodyMedium),
          if (answer.proposal != null) ...[
            const Divider(),
            Text(tr('Proposed outline (a proposal, not part of your note)'), style: muted),
            SelectableText(answer.proposal!, key: const ValueKey('essay-proposal'), style: theme.textTheme.bodyMedium),
            Wrap(children: [
              TextButton(
                key: const ValueKey('essay-accept'),
                onPressed: () {
                  widget.onAccept(answer.proposal!);
                  setState(() => _answer = (look: answer.look, proposal: null));
                },
                child: Text(tr('Put it in my note')),
              ),
              TextButton(key: const ValueKey('essay-leave'), onPressed: () => setState(() => _answer = (look: answer.look, proposal: null)), child: Text(tr('Leave it'))),
            ]),
          ],
        ],
      ]),
    );
  }
}
