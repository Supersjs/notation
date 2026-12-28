/// Handing in a problem sheet: what is still open is named (and does not stop anything), the pages are chosen, and a PDF is made.
library;

import 'package:flutter/material.dart' hide Text;

import '../l10n/language.dart';
import '../l10n/text.dart';
import '../style/paper_tokens.dart';

/// One problem as the dialog lists it: its number, what there is of it in words, and whether it is still open.
typedef HandInProblem = ({String id, String label, String status, bool open});

/// Pages that can be handed in together: the sheet, or one page after it.
typedef HandInPages = ({String title, List<int> pages, bool chosen});

/// What was chosen; [goTo]: the person wants to see that problem instead, and nothing is made.
typedef HandInChoice = ({List<int> pages, bool mark, String? goTo});

class HandInDialog extends StatefulWidget {
  final String title, subtitle;
  final List<HandInProblem> problems;
  final List<HandInPages> pages;

  /// Whether there is a graded part to mark as handed in, and what the sheet is called there.
  final bool canMark;
  final String name;

  const HandInDialog({super.key, required this.title, required this.subtitle, required this.problems, required this.pages, this.canMark = false, this.name = ''});

  @override
  State<HandInDialog> createState() => _HandInDialogState();
}

class _HandInDialogState extends State<HandInDialog> {
  late final List<bool> _chosen = [for (final p in widget.pages) p.chosen];
  bool _mark = true;

  List<int> get _pages => [
        for (var i = 0; i < widget.pages.length; i++)
          if (_chosen[i]) ...widget.pages[i].pages,
      ]..sort();

  @override
  Widget build(BuildContext context) {
    final quiet = Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final open = widget.problems.any((p) => p.open);
    return AlertDialog(
      title: Text.verbatim(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (widget.subtitle.isNotEmpty) Text.verbatim(widget.subtitle, style: quiet),
          const SizedBox(height: Paper.gapM),
          for (final p in widget.problems)
            Padding(
              key: ValueKey('hand-in-${p.label}'),
              padding: const EdgeInsets.symmetric(vertical: Paper.gapS),
              child: Wrap(spacing: Paper.gapM, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text.verbatim(tr('Problem {n}', {'n': p.label}), style: Theme.of(context).textTheme.titleSmall),
                Text.verbatim(p.status, style: p.open ? TextStyle(color: Theme.of(context).colorScheme.error) : quiet),
                if (p.open) TextButton(key: ValueKey('hand-in-go-${p.label}'), onPressed: () => Navigator.pop<HandInChoice>(context, (pages: const [], mark: false, goTo: p.id)), child: const Text('Go there')),
              ]),
            ),
          const Divider(),
          for (var i = 0; i < widget.pages.length; i++)
            CheckboxListTile(
              key: ValueKey('hand-in-pages-$i'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _chosen[i],
              onChanged: (v) => setState(() => _chosen[i] = v ?? false),
              title: Text.verbatim(widget.pages[i].title),
            ),
          if (widget.canMark)
            CheckboxListTile(
              key: const ValueKey('hand-in-mark'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _mark,
              onChanged: (v) => setState(() => _mark = v ?? false),
              title: Text.verbatim(tr('Mark {sheet} as handed in', {'sheet': widget.name})),
            ),
          const SizedBox(height: Paper.gapM),
          Text('This makes a PDF. Upload it where your course wants it.', style: quiet),
        ]),
      ),
      actions: [
        TextButton(key: const ValueKey('hand-in-cancel'), onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('hand-in-make'),
          onPressed: _pages.isEmpty ? null : () => Navigator.pop<HandInChoice>(context, (pages: _pages, mark: widget.canMark && _mark, goTo: null)),
          child: Text(open ? 'Make the PDF anyway' : 'Make the PDF'),
        ),
      ],
    );
  }
}
