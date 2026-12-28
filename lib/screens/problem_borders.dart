/// Where each problem of a sheet begins, on pictures of its pages: a border is dragged, put in with a tap, or taken away (its problem
/// then joins the one before). A scan, which has one problem for each page to begin with, is split here.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Text;
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/language.dart';
import '../l10n/text.dart';
import '../pdf/question_split.dart';
import '../review/problem_sheet.dart';
import '../style/paper_tokens.dart';

/// A page of the sheet as a picture, and how high it is for its width.
typedef SheetPicture = ({Uint8List png, double aspect});

class ProblemBordersScreen extends StatefulWidget {
  final ProblemSheetRepository repository;
  final String noteId;
  final int pages;
  final Future<SheetPicture?> Function(int page) picture;

  const ProblemBordersScreen({super.key, required this.repository, required this.noteId, required this.pages, required this.picture});

  @override
  State<ProblemBordersScreen> createState() => _ProblemBordersScreenState();
}

class _ProblemBordersScreenState extends State<ProblemBordersScreen> {
  ProblemSheet? _sheet;
  StreamSubscription<void>? _sub;
  final Map<int, Future<SheetPicture?>> _pictures = {};

  /// The border being dragged and where it is (not kept until it is let go).
  ({String id, double y})? _drag;

  @override
  void initState() {
    super.initState();
    _sub = widget.repository.changes.listen((_) => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final sheet = await widget.repository.of(widget.noteId);
    if (mounted) setState(() => _sheet = sheet);
  }

  /// How high the part of a border is that a finger takes hold of.
  static const double _hold = 48;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Where problems begin')),
        body: _sheet == null
            ? const Center(child: CircularProgressIndicator.adaptive())
            : ListView.builder(
                padding: const EdgeInsets.all(Paper.gapL),
                itemCount: widget.pages + 1,
                itemBuilder: (context, i) => i == 0
                    ? const Padding(
                        padding: EdgeInsets.only(bottom: Paper.gapL),
                        child: Text('Tap a page where a problem begins. Drag a line to move it; take it away to join the problem to the one before.'),
                      )
                    : Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: _page(context, i - 1))),
              ),
      );

  Widget _page(BuildContext context, int page) => FutureBuilder<SheetPicture?>(
        future: _pictures[page] ??= widget.picture(page),
        builder: (context, snapshot) {
          final picture = snapshot.data;
          final sheet = _sheet!;
          final scheme = Theme.of(context).colorScheme;
          return Padding(
            padding: const EdgeInsets.only(bottom: Paper.gapL),
            child: LayoutBuilder(builder: (context, box) {
              final width = box.maxWidth, height = width * (picture?.aspect ?? 1.414);
              return Container(
                key: ValueKey('borders-page-$page'),
                width: width,
                height: height,
                foregroundDecoration: BoxDecoration(border: Border.all(color: scheme.outlineVariant)),
                child: Stack(clipBehavior: Clip.none, children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) {
                        final columns = sheet.problems.any((p) => p.cut.page == page && p.cut.columns == 2) ? 2 : 1;
                        unawaited(widget.repository.addBorder(sheet, SheetCut(page: page, y: (d.localPosition.dy / height).clamp(0.0, 1.0), column: columns == 2 && d.localPosition.dx > width / 2 ? 1 : 0, columns: columns)));
                      },
                      child: picture == null ? const SizedBox.expand() : Image.memory(picture.png, fit: BoxFit.fill, gaplessPlayback: true),
                    ),
                  ),
                  for (var i = 0; i < sheet.problems.length; i++)
                    if (sheet.problems[i].cut.page == page) _border(context, sheet, i, width, height),
                ]),
              );
            }),
          );
        },
      );

  Widget _border(BuildContext context, ProblemSheet sheet, int index, double width, double height) {
    final p = sheet.problems[index];
    final scheme = Theme.of(context).colorScheme;
    final y = _drag?.id == p.id ? _drag!.y : p.cut.y;
    final half = p.cut.columns == 2;
    return Positioned(
      left: half && p.cut.column == 1 ? width / 2 : 0,
      width: half ? width / 2 : width,
      top: y * height - _hold / 2,
      height: _hold,
      child: GestureDetector(
        key: ValueKey('border-${p.label}'),
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (_) => setState(() => _drag = (id: p.id, y: p.cut.y)),
        onVerticalDragUpdate: (d) => setState(() => _drag = (id: p.id, y: ((_drag?.y ?? p.cut.y) + d.delta.dy / height).clamp(0.0, 1.0))),
        onVerticalDragEnd: (_) async {
          final to = _drag;
          if (to != null) await widget.repository.moveBorder(sheet, index, to.y);
          if (mounted) setState(() => _drag = null);
        },
        child: Stack(children: [
          Positioned(left: 0, right: 0, top: _hold / 2 - 1, height: 2, child: ColoredBox(color: scheme.primary)),
          PositionedDirectional(
            end: 0,
            top: 0,
            bottom: 0,
            child: Center(
              child: Material(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(Paper.radius),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Padding(padding: EdgeInsets.symmetric(horizontal: Paper.gapS), child: Icon(Symbols.drag_handle, size: 18)),
                  Text.verbatim(p.label),
                  IconButton(
                    key: ValueKey('border-remove-${p.label}'),
                    tooltip: tr('Join to the one before'),
                    icon: const Icon(Symbols.close, size: 18),
                    onPressed: () => unawaited(widget.repository.removeBorder(sheet, index)),
                  ),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
