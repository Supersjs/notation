/// A typed exam sheet as it prints: its pages at the paper's size in points, and the measuring of each line in the same type, from
/// which the lines are set into columns (see `packSheet`). What does not fit is not drawn on the pages and is told to the caller, so
/// nothing is cut off silently.
library;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_math_fork/flutter_math.dart';

import '../l10n/text.dart';
import '../review/exam_sheet.dart';

/// Black on white whatever the app looks like: it is paper.
const _ink = Color(0xFF000000), _paper = Color(0xFFFFFFFF);

final _inlineMath = RegExp(r'\$([^$]+)\$');

/// Words with formulas in dollar signs among them.
List<InlineSpan> _spans(String text, TextStyle style) {
  final out = <InlineSpan>[];
  var at = 0;
  for (final m in _inlineMath.allMatches(text)) {
    if (m.start > at) out.add(TextSpan(text: text.substring(at, m.start)));
    out.add(WidgetSpan(alignment: PlaceholderAlignment.baseline, baseline: TextBaseline.alphabetic, child: Math.tex(m[1]!, mathStyle: MathStyle.text, textStyle: style, onErrorFallback: (_) => Text.verbatim(m[0]!, style: style))));
    at = m.end;
  }
  if (at < text.length) out.add(TextSpan(text: text.substring(at)));
  return out;
}

/// One line of the sheet. A formula keeps its own width (it cannot be broken); words are broken at [width].
Widget examLineWidget(ExamLine line, SheetRules rules) {
  final style = TextStyle(inherit: false, color: _ink, fontSize: rules.textPt, height: 1.25, textBaseline: TextBaseline.alphabetic);
  return switch (line.kind) {
    ExamLineKind.formula => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Math.tex(line.text, mathStyle: MathStyle.text, textStyle: style, onErrorFallback: (_) => SizedBox(width: rules.columnWidthPt, child: Text.verbatim(line.text, style: style))),
      ),
    ExamLineKind.heading => Container(
        width: rules.columnWidthPt,
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _ink, width: 0.5))),
        child: Text.verbatim(line.text, style: style.copyWith(fontWeight: FontWeight.w700)),
      ),
    ExamLineKind.definition || ExamLineKind.own => SizedBox(
        width: rules.columnWidthPt,
        child: Text.rich(TextSpan(style: style, children: [
          if (line.term.isNotEmpty) TextSpan(text: '${line.term}: ', style: const TextStyle(fontWeight: FontWeight.w700)),
          ..._spans(line.text, style),
        ])),
      ),
  };
}

class ExamSheetPaper extends StatefulWidget {
  final SheetRules rules;

  /// The chosen lines, in their order.
  final List<ExamLine> lines;

  /// Further lines to measure without setting them (what a proposal chooses from).
  final List<ExamLine> extra;

  /// One key for each side: the boundary around exactly the page, to make a picture of it.
  final List<GlobalKey> pageKeys;

  /// Told after each new layout: how the lines were set, and the measured size of each line and extra line by id.
  final void Function(PackedSheet packed, Map<String, Size> sizes)? onPacked;

  const ExamSheetPaper({super.key, required this.rules, required this.lines, required this.pageKeys, this.extra = const [], this.onPacked});

  @override
  State<ExamSheetPaper> createState() => _ExamSheetPaperState();
}

class _ExamSheetPaperState extends State<ExamSheetPaper> {
  final _keys = <String, GlobalKey>{};
  Map<String, Size> _sizes = const {};
  PackedSheet _packed = const PackedSheet([], [], [0]);

  /// What [_packed] was made of, so that the caller is told of each new result once.
  String _told = '';

  @override
  void initState() {
    super.initState();
    // (the fonts of the formulas may arrive after the first layout)
    PaintingBinding.instance.systemFonts.addListener(_again);
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_again);
    super.dispose();
  }

  void _again() {
    if (mounted) setState(() {});
  }

  void _measure() {
    if (!mounted) return;
    final sizes = <String, Size>{
      for (final l in [...widget.lines, ...widget.extra])
        l.id: ?_keys[l.id]?.currentContext?.size,
    };
    final packed = packSheet([for (final l in widget.lines) (width: sizes[l.id]?.width ?? 0, height: sizes[l.id]?.height ?? 0)], widget.rules);
    final told = '${widget.rules.toJson()}|${[for (final l in widget.lines) l.id]}|$sizes';
    if (told == _told) return;
    setState(() {
      _told = told;
      _sizes = sizes;
      _packed = packed;
    });
    widget.onPacked?.call(packed, sizes);
  }

  Widget _side(int side) {
    final rules = widget.rules;
    return RepaintBoundary(
      key: side < widget.pageKeys.length ? widget.pageKeys[side] : null,
      child: Container(
        width: rules.widthPt,
        height: rules.heightPt,
        color: _paper,
        child: Stack(children: [
          for (final spot in _packed.spots)
            if (spot.side == side && spot.index < widget.lines.length && _sizes.containsKey(widget.lines[spot.index].id))
              Positioned(
                left: rules.marginPt + spot.column * (rules.columnWidthPt + rules.columnGapPt),
                top: rules.marginPt + spot.top,
                child: examLineWidget(widget.lines[spot.index], rules),
              ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final rules = widget.rules;
    final all = [...widget.lines, ...widget.extra];
    _keys.removeWhere((id, _) => !all.any((l) => l.id == id));
    // (paper does not follow the text size of the device)
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling, boldText: false),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // measured with all the room there is, so that a formula shows its own width
        Offstage(
          child: UnconstrainedBox(
            alignment: Alignment.topLeft,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final l in all) KeyedSubtree(key: _keys.putIfAbsent(l.id, GlobalKey.new), child: examLineWidget(l, rules)),
            ]),
          ),
        ),
        for (var side = 0; side < rules.sides; side++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FittedBox(
              fit: BoxFit.contain,
              child: Container(
                decoration: BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.outlineVariant)),
                child: Stack(children: [
                  _side(side),
                  // the margin, on screen only
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Padding(
                        padding: EdgeInsets.all(rules.marginPt),
                        child: DecoratedBox(decoration: BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.outline, width: 0.5))),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}
