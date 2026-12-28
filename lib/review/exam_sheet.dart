/// The sheet of notes a person may bring into an exam: its rules (paper, sides, margins, typed or by hand, smallest text), the lines
/// chosen for it from the course's notes, and how lines of measured size fill it. The sheet is no evidence of anything: nothing here
/// writes into the mastery log.
///
/// Kept in `learning_items`, group `xs:<id>`: one row for the sheet and one for each chosen line, so that two devices merge line by
/// line. An app of an older version does not know the group and leaves it alone. A line taken from a note names it (`noteId`), so that
/// it goes into that note's locked block when the note is locked.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../core/page_moves.dart';
import '../data/learning_repository.dart';
import '../data/page_move_repository.dart';

/// Paper a sheet can be: width and height in millimetres.
enum ExamPaper {
  a4('A4', 210, 297),
  a5('A5', 148, 210),
  letter('Letter', 215.9, 279.4);

  final String label;
  final double widthMm, heightMm;
  const ExamPaper(this.label, this.widthMm, this.heightMm);
}

/// Points (1/72 inch), the unit a PDF page and the layout of a typed sheet are in.
double mmToPoints(double mm) => mm * 72 / 25.4;

class SheetRules {
  final ExamPaper paper;
  final int sides;
  final double marginMm;
  final bool byHand;

  /// The smallest text the exam allows, and the size the sheet is set in (never below it), in points.
  final double minPt, textPt;
  final int columns;

  const SheetRules({this.paper = ExamPaper.a4, this.sides = 1, this.marginMm = 15, this.byHand = false, this.minPt = 8, this.textPt = 9, this.columns = 2});

  double get widthPt => mmToPoints(paper.widthMm);
  double get heightPt => mmToPoints(paper.heightMm);
  double get marginPt => mmToPoints(marginMm);

  /// The space between two columns.
  double get columnGapPt => mmToPoints(4);
  double get columnWidthPt => math.max(1, (widthPt - 2 * marginPt - (columns - 1) * columnGapPt) / columns);
  double get columnHeightPt => math.max(1, heightPt - 2 * marginPt);

  SheetRules copyWith({ExamPaper? paper, int? sides, double? marginMm, bool? byHand, double? minPt, double? textPt, int? columns}) {
    final least = minPt ?? this.minPt;
    return SheetRules(
        paper: paper ?? this.paper,
        sides: sides ?? this.sides,
        marginMm: marginMm ?? this.marginMm,
        byHand: byHand ?? this.byHand,
        minPt: least,
        textPt: math.max(least, textPt ?? this.textPt),
        columns: columns ?? this.columns);
  }

  Map<String, Object?> toJson() => {'paper': paper.name, 'sides': sides, 'margin': marginMm, 'hand': byHand, 'min': minPt, 'text': textPt, 'cols': columns};

  static SheetRules fromJson(Object? j) {
    if (j is! Map) return const SheetRules();
    double number(Object? v, double or, double low, double high) => v is num && v.isFinite ? v.toDouble().clamp(low, high) : or;
    const d = SheetRules();
    return const SheetRules().copyWith(
        paper: ExamPaper.values.where((p) => p.name == j['paper']).firstOrNull ?? d.paper,
        sides: j['sides'] == 2 ? 2 : 1,
        marginMm: number(j['margin'], d.marginMm, 0, 50),
        byHand: j['hand'] == true,
        minPt: number(j['min'], d.minPt, 4, 24),
        textPt: number(j['text'], d.textPt, 4, 24),
        columns: number(j['cols'], 2, 1, 4).round());
  }
}

/// What a line of the sheet is: a formula (LaTeX), a definition (a term and what it means), a line the person wrote, or a heading.
enum ExamLineKind { formula, definition, own, heading }

class ExamLine {
  final String id;
  final ExamLineKind kind;
  final String term, text;

  /// Where it was taken from; null for the person's own. [page] is the page it is on now (see [PageMoves]); null also when that
  /// page was deleted.
  final String? noteId;
  final int? page;
  final double order;

  /// Ticked off on a sheet written by hand.
  final bool written;

  const ExamLine({required this.id, required this.kind, this.term = '', required this.text, this.noteId, this.page, this.order = 0, this.written = false});
}

class ExamSheet {
  final String id, title;
  final String? courseId, partId;

  /// The note a sheet written by hand is written in.
  final String? handNote;
  final SheetRules rules;

  /// In their order; a line from a note that is locked is not here.
  final List<ExamLine> lines;

  const ExamSheet({required this.id, this.title = '', this.courseId, this.partId, this.handNote, this.rules = const SheetRules(), this.lines = const []});

  /// The line on the sheet that is [text] of the note [noteId], wherever in the note it is by now; null: it was not chosen.
  ExamLine? lineOf(ExamLineKind kind, String noteId, String text) => lines.where((l) => l.kind == kind && l.noteId == noteId && l.text == text).firstOrNull;
}

class ExamSheetRepository {
  static const prefix = LearningRepository.examSheetPrefix;

  final LearningRepository learning;

  ExamSheetRepository(this.learning);

  /// The sheet of the graded part [partId] of the course of [folderId]: the same on every device.
  static String idFor(String folderId, String? partId) => sha1.convert(utf8.encode('$folderId\n${partId ?? ''}')).toString().substring(0, 20);

  static String group(String id) => '$prefix$id';
  static String _headId(String id) => 'xs.$id';

  /// The id of a line taken from a note: the same text of the same page is the same line, chosen on any device. (The page it had
  /// when it was chosen: whether a candidate is on the sheet is asked by [ExamSheet.lineOf], which does not go by the page.)
  static String lineId(String sheetId, ExamLineKind kind, String? noteId, int? page, String text) =>
      'xs.$sheetId.${sha1.convert(utf8.encode('${kind.name}\n${noteId ?? ''}\n${page ?? ''}\n$text')).toString().substring(0, 24)}';

  Stream<void> get changes => learning.changes.where((g) => g.any((x) => x.startsWith(prefix)));

  Future<ExamSheet?> load(String id) async {
    final rows = await learning.list(group(id));
    final head = rows.where((r) => r.kind == 'sheet').firstOrNull;
    if (head == null) return null;
    // (a note locked on another device by an app that does not know these rows: its text is not shown all the same)
    final locked = {for (final r in await learning.database.query('notes', columns: ['id'], where: 'lock_mode != 0')) r['id'] as String};
    final moves = await PageMoveStore(learning.database).all();
    final lines = <ExamLine>[];
    for (final r in rows) {
      if (r.kind != 'line') continue;
      final d = r.data;
      final kind = ExamLineKind.values.where((k) => k.name == d['k']).firstOrNull;
      final text = d['text'];
      if (kind == null || text is! String || locked.contains(d['noteId'])) continue;
      lines.add(ExamLine(
          id: r.id,
          kind: kind,
          term: d['term'] is String ? d['term'] as String : '',
          text: text,
          noteId: d['noteId'] is String ? d['noteId'] as String : null,
          page: d['page'] is int ? (moves[d['noteId']] ?? PageMoves.empty).current(d['page'] as int, d['pt'] is int ? d['pt'] as int : 0) : null,
          order: d['o'] is num ? (d['o'] as num).toDouble() : 0,
          written: d['w'] == 1));
    }
    lines.sort((a, b) {
      final c = a.order.compareTo(b.order);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    final d = head.data;
    return ExamSheet(
        id: id,
        title: d['title'] is String ? d['title'] as String : '',
        courseId: d['course'] is String ? d['course'] as String : null,
        partId: d['part'] is String ? d['part'] as String : null,
        handNote: d['hand'] is String ? d['hand'] as String : null,
        rules: SheetRules.fromJson(d['rules']),
        lines: lines);
  }

  /// The sheet [idFor] the course and part, made if there is none.
  Future<ExamSheet> open(String folderId, String? partId, String title) async {
    final id = idFor(folderId, partId);
    final old = await load(id);
    if (old != null) return old;
    await learning.put(group(id), 'sheet', {'course': folderId, 'part': ?partId, 'title': title, 'rules': const SheetRules().toJson()}, id: _headId(id));
    return (await load(id))!;
  }

  Future<void> setRules(String id, SheetRules rules) async => learning.update(_headId(id), {'rules': rules.toJson()});

  Future<void> setHandNote(String id, String noteId) async => learning.update(_headId(id), {'hand': noteId});

  static Map<String, Object?> _data(ExamLine l) => {
        'k': l.kind.name,
        if (l.term.isNotEmpty) 'term': l.term,
        'text': l.text,
        'noteId': ?l.noteId,
        'page': ?l.page,
        'o': l.order,
        if (l.written) 'w': 1,
      };

  /// Puts [line] on the sheet, also again after it was taken off.
  Future<void> put(String sheetId, ExamLine line) async {
    // (the time the page number is of, to follow the page when pages are moved)
    final note = line.noteId;
    final at = note == null || line.page == null ? null : await PageMoveStore.stampIn(learning.database, note, DateTime.now().millisecondsSinceEpoch);
    await learning.put(group(sheetId), 'line', {..._data(line), 'pt': ?at}, id: line.id);
  }

  Future<void> remove(String lineId) => learning.remove(lineId);

  Future<void> setOrder(String lineId, double order) async => learning.update(lineId, {'o': order});

  Future<void> setWritten(String lineId, bool written) async => learning.update(lineId, {'w': written ? 1 : null});
}

/// Where a line of [size] goes: side and column (from 0), and how far down the column it begins.
typedef SheetSpot = ({int index, int side, int column, double top});

class PackedSheet {
  final List<SheetSpot> spots;

  /// The lines (places in what was packed) that are not on the sheet: taller than a column, wider than one, or after it was full.
  final List<int> left;

  /// How much of each side is used, 0 to 1.
  final List<double> fill;

  const PackedSheet(this.spots, this.left, this.fill);
}

/// Sets lines of [sizes] into the columns of the sheet in their order, never cutting one: a line that does not fit the rest of a column
/// begins the next one. Once one does not fit anywhere any more, the ones after it are left out too, so that what is missing is the
/// end of the list; a line that is too wide or too tall for any column is left out alone.
PackedSheet packSheet(List<({double width, double height})> sizes, SheetRules rules, {double gap = 2}) {
  final width = rules.columnWidthPt, height = rules.columnHeightPt, columns = rules.columns, sides = rules.sides;
  final spots = <SheetSpot>[];
  final left = <int>[];
  final used = List.filled(sides, 0.0);
  var side = 0, column = 0, top = 0.0, full = false;
  for (var i = 0; i < sizes.length; i++) {
    final s = sizes[i];
    if (full || s.height > height + 0.5 || s.width > width + 0.5) {
      left.add(i);
      continue;
    }
    if (top > 0 && top + s.height > height + 0.5) {
      top = 0;
      if (++column >= columns) {
        column = 0;
        side++;
      }
      if (side >= sides) {
        full = true;
        left.add(i);
        continue;
      }
    }
    spots.add((index: i, side: side, column: column, top: top));
    used[side] += math.min(s.height + gap, height - top);
    top += s.height + gap;
  }
  return PackedSheet(spots, left, [for (final u in used) (u / (height * columns)).clamp(0.0, 1.0)]);
}

/// Handwriting whose lines are lower than this on paper is hard to read.
const smallWritingMm = 2.0;

/// How many of the lines of writing, [heights] in the units of a page that is [pageWidthUnits] across on [paper], are lower than
/// [smallWritingMm]. A dot or a stroke that is not writing (below a third of that) does not count.
int smallLines(Iterable<double> heights, double pageWidthUnits, ExamPaper paper) {
  final perUnit = paper.widthMm / pageWidthUnits;
  return heights.where((h) => h * perUnit < smallWritingMm && h * perUnit > smallWritingMm / 3).length;
}
