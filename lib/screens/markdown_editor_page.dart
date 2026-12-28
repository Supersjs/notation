import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/language.dart';
import '../l10n/text.dart';
import '../style/platform_dialog.dart';
import 'study_card.dart';

/// A full page to write Markdown (with `$formulas$`) and see it as it will look. The answer is the text, or null when it was left
/// without saving. With [asPoints] each line is a point.
Future<String?> editMarkdown(BuildContext context, {required String title, String initial = '', String? help, bool allowEmpty = false, bool asPoints = false}) =>
    Navigator.of(context).push(MaterialPageRoute<String>(
      fullscreenDialog: true,
      builder: (_) => _MarkdownEditorPage(title: title, initial: initial, help: help, allowEmpty: allowEmpty, asPoints: asPoints),
    ));

final _listPrefix = RegExp(r'^\s*([-*•]\s+|\d+[.)]\s+)');

/// The lines of [text] as points: one each, without the mark of a list in front.
List<String> pointsOf(String text) => [
      for (final l in text.split('\n'))
        if (l.replaceFirst(_listPrefix, '').trim() case final p when p.isNotEmpty) p,
    ];

/// Asks before a text the person wrote or changed is thrown away; true: go on.
Future<bool> confirmReplaceOwn(BuildContext context, {required String title, required String action}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => PlatformAlertDialog(
        title: Text.verbatim(title),
        content: Text('You wrote or changed this text yourself.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancel')),
          FilledButton(key: const ValueKey('own-text-confirm'), onPressed: () => Navigator.pop(context, true), child: Text.verbatim(action)),
        ],
      ),
    ) ??
    false;

class _MarkdownEditorPage extends StatefulWidget {
  final String title, initial;
  final String? help;
  final bool allowEmpty, asPoints;
  const _MarkdownEditorPage({required this.title, required this.initial, this.help, required this.allowEmpty, required this.asPoints});

  @override
  State<_MarkdownEditorPage> createState() => _MarkdownEditorPageState();
}

class _MarkdownEditorPageState extends State<_MarkdownEditorPage> {
  late final _text = TextEditingController(text: widget.initial)..addListener(_onTextChanged);
  late String _lastText = widget.initial;
  late String _previewText = widget.initial;
  Timer? _previewTimer;
  bool _showPreview = false;

  bool get _canSave => widget.allowEmpty || _text.text.trim().isNotEmpty;

  void _onTextChanged() {
    final next = _text.text;
    if (next == _lastText) return;
    final wasDirty = _lastText != widget.initial;
    final isDirty = next != widget.initial;
    final wasSavable = widget.allowEmpty || _lastText.trim().isNotEmpty;
    final isSavable = widget.allowEmpty || next.trim().isNotEmpty;
    _lastText = next;
    _previewTimer?.cancel();
    _previewTimer = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      setState(() => _previewText = _text.text);
    });
    if (wasDirty != isDirty || wasSavable != isSavable) {
      setState(() {});
    }
  }

  void _save() {
    if (_canSave) Navigator.pop(context, _text.text.trim());
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    _text.removeListener(_onTextChanged);
    _text.dispose();
    super.dispose();
  }

  Future<void> _leave() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => PlatformAlertDialog(
        title: Text('Discard your changes?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancel')),
          FilledButton(key: const ValueKey('markdown-discard'), onPressed: () => Navigator.pop(context, true), child: Text('Discard')),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final field = TextField(
      key: const ValueKey('markdown-field'),
      controller: _text,
      expands: true,
      maxLines: null,
      minLines: null,
      autofocus: true,
      textAlignVertical: TextAlignVertical.top,
      keyboardType: TextInputType.multiline,
      decoration: InputDecoration(border: InputBorder.none, contentPadding: const EdgeInsets.all(16), hintText: widget.help ?? tr(r'Markdown, with formulas between $ signs.'), hintMaxLines: 12),
    );
    final preview = SingleChildScrollView(
      key: const ValueKey('markdown-preview'),
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Preview', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline)),
        const SizedBox(height: 4),
        if (widget.asPoints)
          for (final p in pointsOf(_previewText))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Text.verbatim('•')),
                Expanded(child: WrittenText(p, selectable: false)),
              ]),
            )
        else
          WrittenText(_previewText, selectable: false),
      ]),
    );
    return PopScope(
      canPop: _text.text == widget.initial,
      onPopInvokedWithResult: (done, result) {
        if (!done) _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _save,
        },
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(key: const ValueKey('markdown-close'), tooltip: tr('Close'), icon: const Icon(Symbols.close), onPressed: () => Navigator.maybePop(context)),
            title: Text.verbatim(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: FilledButton(
                  key: const ValueKey('markdown-save'),
                  onPressed: _canSave ? _save : null,
                  child: Text('Save'),
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: LayoutBuilder(builder: (context, box) {
              if (box.maxWidth >= 700) {
                return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: field),
                  const VerticalDivider(width: 1),
                  Expanded(child: preview),
                ]);
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: SegmentedButton<bool>(
                    key: const ValueKey('markdown-mode'),
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment<bool>(value: false, icon: const Icon(Symbols.edit), label: Text('Write')),
                      ButtonSegment<bool>(value: true, icon: const Icon(Symbols.visibility), label: Text('Preview')),
                    ],
                    selected: {_showPreview},
                    onSelectionChanged: (s) {
                      final show = s.first;
                      _previewTimer?.cancel();
                      setState(() {
                        _showPreview = show;
                        if (show) _previewText = _text.text;
                      });
                    },
                  ),
                ),
                const Divider(height: 1),
                Expanded(child: _showPreview ? preview : field),
              ]);
            }),
          ),
        ),
      ),
    );
  }
}

/// A text as it was written: plain text as it is, Markdown (with formulas) drawn as in a note.
class WrittenText extends StatelessWidget {
  final String text;
  final bool selectable;
  const WrittenText(this.text, {super.key, this.selectable = true});

  @override
  Widget build(BuildContext context) {
    if (!looksLikeMarkdown(text)) return selectable ? SelectableText(text) : Text.verbatim(text);
    final face = Align(alignment: AlignmentDirectional.topStart, child: CardFaceText(text, color: Theme.of(context).colorScheme.onSurface, body: true));
    return selectable ? SelectionArea(child: face) : face;
  }
}
