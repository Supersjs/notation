/// Finds the problems of a problem sheet (or the questions of a past paper) from the numbering of its lines and where they stand on the
/// page. Pure: no files, no database. The lines are read by sheet_read.dart.
///
/// A sheet is cut into problems by its [SheetCut]s: a problem goes from its cut to the next one, so what stands above the first cut (the
/// title, the instructions) belongs to none. A person can change the cuts ([addCut], [removeCut], [moveCut]).
library;

import 'dart:math' as math;

/// One line of text on a page: where it stands as parts of the page (0 to 1) from the left and the top.
class SheetLine {
  final String text;
  final double left, top, right, bottom;

  const SheetLine(this.text, {required this.left, required this.top, required this.right, required this.bottom});
}

/// Where a problem begins: a page (zero-based), a column of it and how far down (0 to 1).
class SheetCut {
  final int page;

  /// The column the problem starts in, and how many the page has (1 or 2).
  final int column, columns;
  final double y;

  /// The number as the sheet writes it ("3", "4.2"); empty for a cut that was not read from a number.
  final String label;

  /// The points or marks it is worth, when the sheet says so.
  final double? points;

  const SheetCut({required this.page, required this.y, this.column = 0, this.columns = 1, this.label = '', this.points});

  SheetCut copyWith({int? page, int? column, int? columns, double? y, String? label, double? points}) =>
      SheetCut(page: page ?? this.page, y: y ?? this.y, column: column ?? this.column, columns: columns ?? this.columns, label: label ?? this.label, points: points ?? this.points);

  /// The order in which a sheet is read: page, column, down.
  static int compare(SheetCut a, SheetCut b) => a.page != b.page ? a.page.compareTo(b.page) : (a.column != b.column ? a.column.compareTo(b.column) : a.y.compareTo(b.y));
}

/// What [splitSheet] found.
class SheetSplit {
  final List<SheetCut> cuts;

  /// Whether this looks like a problem sheet, so that it may be offered as one (never marked without asking).
  final bool recognised;

  const SheetSplit(this.cuts, {this.recognised = false});
}

/// A part of a page, as parts of its width and height.
typedef SheetArea = ({int page, double left, double top, double right, double bottom});

/// The words that head a problem, each with the family it belongs to (a sheet numbers its problems with one of them).
const Map<String, String> _words = {
  'problem': 'problem',
  'problema': 'problem',
  'exercise': 'exercise',
  'exercice': 'exercise',
  'ejercicio': 'exercise',
  'esercizio': 'exercise',
  'aufgabe': 'exercise',
  'übungsaufgabe': 'exercise',
  'question': 'question',
  'pregunta': 'question',
  'domanda': 'question',
  'frage': 'question',
  'task': 'task',
};

final _keyword = RegExp('^(${_words.keys.join('|')})\\s*(?:(?:no|nr|n)\\.?\\s*|#\\s*)?(\\d{1,3}(?:\\.\\d{1,2})?)(.*)\$', caseSensitive: false, unicode: true);
final _bare = RegExp(r'^(\d{1,2})(?:\s*[.)](?!\d)|(?=\s*\([a-h]\)))(.*)$');
final _points = RegExp(r'[(\[]\s*((?:\d{1,3}(?:[.,]\d)?\s*\+\s*)*\d{1,3}(?:[.,]\d)?)\s*(?:p|pt|pts|point|points|punkt|punkte|mark|marks|puntos|punti|punto)\.?\s*[)\]]', caseSensitive: false);
final _pageNumber = RegExp(r'^\W*(?:(?:page|seite|página|pagina|p\.)\s*)?\d{1,3}(?:\s*(?:/|of|von|de|sur|di)\s*\d{1,3})?\W*$', caseSensitive: false, unicode: true);
final _sheetTitle = RegExp(r'(problem\s*(set|sheet)|exercise\s*sheet|assignment|homework|übungsblatt|übungsserie|\bserie\b|\bblatt\b|série d|feuille d|fiche d|hoja de|foglio|\btd\s*\d)', caseSensitive: false, unicode: true);

/// The most pages a document may have and still be offered as a problem sheet (a script has exercises too).
const int _sheetPages = 12;

/// The points written in [text] ("(6 P.)", "[10 marks]", "(3+4 Punkte)"), all added up; null when none.
double? pointsIn(String text) {
  double? sum;
  for (final m in _points.allMatches(text)) {
    for (final part in m.group(1)!.split('+')) {
      final v = double.tryParse(part.trim().replaceAll(',', '.'));
      if (v != null) sum = (sum ?? 0) + v;
    }
  }
  return sum;
}

typedef _Placed = ({int page, int column, int columns, SheetLine line});

/// A line that may head a problem: its number as parts, and how sure the line is (a heading alone on its line, with a mark after the
/// number or with points, more than a number followed by running text).
typedef _Candidate = ({int at, List<int> number, String label, int strength, String family});

/// Whether a page is set in two columns: enough lines wholly in each half, and few across the middle.
bool _twoColumns(List<SheetLine> lines) {
  final long = [for (final l in lines) if (l.right - l.left > 0.15) l];
  var left = 0, right = 0, across = 0;
  for (final l in long) {
    if (l.right <= 0.53) {
      left++;
    } else if (l.left >= 0.47) {
      right++;
    } else {
      across++;
    }
  }
  return left >= 5 && right >= 5 && across * 5 <= long.length;
}

/// The lines in the order they are read, without what repeats on the pages (headers, footers) and page numbers.
List<_Placed> _inOrder(List<List<SheetLine>> pages) {
  // (the same words at the same height on more than one page, near the top or the bottom, are a header or a footer)
  String at(SheetLine l) => '${(l.top * 50).round()}|${l.text.trim().toLowerCase()}';
  final seen = <String, int>{};
  for (final lines in pages) {
    for (final key in {for (final l in lines) if (l.top < 0.12 || l.bottom > 0.88) at(l)}) {
      seen[key] = (seen[key] ?? 0) + 1;
    }
  }
  final out = <_Placed>[];
  for (var p = 0; p < pages.length; p++) {
    final columns = _twoColumns(pages[p]) ? 2 : 1;
    final here = <_Placed>[];
    for (final l in pages[p]) {
      final text = l.text.trim();
      if (text.isEmpty) continue;
      if ((l.top < 0.12 || l.bottom > 0.88) && ((seen[at(l)] ?? 0) > 1 || _pageNumber.hasMatch(text))) continue;
      here.add((page: p, column: columns == 2 && l.left >= 0.47 ? 1 : 0, columns: columns, line: l));
    }
    here.sort((a, b) {
      if (a.column != b.column) return a.column.compareTo(b.column);
      final t = a.line.top.compareTo(b.line.top);
      return t != 0 ? t : a.line.left.compareTo(b.line.left);
    });
    out.addAll(here);
  }
  return out;
}

int _compareNumbers(List<int> a, List<int> b) {
  for (var i = 0; i < math.min(a.length, b.length); i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return a.length.compareTo(b.length);
}

/// Whether [b] may be the heading after [a]: larger, and not far ahead (a reference to a later problem is not a heading).
bool _follows(List<int> a, List<int> b) {
  if (a.length != b.length || _compareNumbers(a, b) >= 0) return false;
  if (a.length == 1) return b[0] - a[0] <= 3;
  return b[0] == a[0] ? b[1] - a[1] <= 3 : b[0] - a[0] == 1 && b[1] <= 2;
}

/// The longest run of rising numbers among [candidates] (kept in reading order), the surer headings winning a tie.
List<_Candidate> _run(List<_Candidate> candidates) {
  if (candidates.isEmpty) return const [];
  final score = List<int>.filled(candidates.length, 0), before = List<int>.filled(candidates.length, -1);
  var best = 0;
  for (var i = 0; i < candidates.length; i++) {
    var from = 0;
    for (var j = 0; j < i; j++) {
      if (score[j] > from && _follows(candidates[j].number, candidates[i].number)) {
        from = score[j];
        before[i] = j;
      }
    }
    score[i] = from + 100 + candidates[i].strength;
    if (score[i] > score[best]) best = i;
  }
  final out = <_Candidate>[];
  for (var i = best; i >= 0; i = before[i]) {
    out.add(candidates[i]);
  }
  return out.reversed.toList();
}

_Candidate? _keywordAt(int at, String text) {
  final m = _keyword.firstMatch(text);
  if (m == null) return null;
  final rest = m.group(3)!;
  final after = rest.trimLeft();
  final int strength;
  if (after.isEmpty || pointsIn(after) != null) {
    strength = 3;
  } else if (RegExp(r'^[.:)\-–—(\[|*]').hasMatch(after)) {
    strength = 2;
  } else if (rest.startsWith(RegExp(r'\s')) && after[0] != after[0].toLowerCase()) {
    strength = 1; // (a title after the number)
  } else {
    return null; // ("Problem 1 shows that ..." is running text)
  }
  return (at: at, number: [for (final n in m.group(2)!.split('.')) int.parse(n)], label: m.group(2)!, strength: strength, family: _words[m.group(1)!.toLowerCase()]!);
}

/// The headings by a bare number ("2.", "2)", "2 (a)"): only those at the left edge of their column (a list inside a problem stands
/// further in), counted from 1.
List<_Candidate> _bareRun(List<_Placed> lines) {
  final found = <_Candidate>[];
  for (var i = 0; i < lines.length; i++) {
    final m = _bare.firstMatch(lines[i].line.text.trim());
    if (m == null) continue;
    found.add((at: i, number: [int.parse(m.group(1)!)], label: m.group(1)!, strength: pointsIn(m.group(2)!) != null ? 3 : 1, family: 'bare'));
  }
  if (found.isEmpty) return const [];
  final edge = <int, double>{};
  for (final c in found) {
    if (c.number.single != 1) continue;
    final column = lines[c.at].column;
    edge[column] = math.min(edge[column] ?? 1, lines[c.at].line.left);
  }
  if (edge.isEmpty) return const [];
  final leftmost = edge.values.reduce(math.min);
  bool atEdge(_Candidate c) {
    final line = lines[c.at];
    final e = edge[line.column] ?? (line.column == 1 ? leftmost + 0.5 : leftmost);
    return line.line.left <= e + 0.02;
  }

  var kept = [for (final c in found) if (atEdge(c)) c];
  // (when the headings carry points, a numbered list without them is not one of them)
  final pointed = [for (final c in kept) if (c.strength == 3) c];
  if (pointed.length >= 2) kept = pointed;
  final run = _run(kept);
  return run.isEmpty || run.first.number.single != 1 ? const [] : run;
}

/// Cuts the sheet with the lines [pages] (a list for each page) into its problems. A sheet with no text at all (a scan) gets one problem
/// for each page, to be split by hand.
SheetSplit splitSheet(List<List<SheetLine>> pages) {
  if (pages.isEmpty) return const SheetSplit([]);
  if (pages.every((p) => p.every((l) => l.text.trim().isEmpty))) {
    return SheetSplit([for (var i = 0; i < pages.length; i++) SheetCut(page: i, y: 0, label: '${i + 1}')]);
  }
  final lines = _inOrder(pages);
  final families = <String, List<_Candidate>>{};
  for (var i = 0; i < lines.length; i++) {
    final c = _keywordAt(i, lines[i].line.text.trim());
    if (c != null) (families[c.family] ??= []).add(c);
  }
  var run = const <_Candidate>[];
  var most = 0;
  for (final candidates in families.values) {
    final r = _run(candidates);
    final score = r.fold(0, (sum, c) => sum + 100 + c.strength);
    if (score > most) {
      most = score;
      run = r;
    }
  }
  final keyword = run.isNotEmpty;
  if (!keyword) run = _bareRun(lines);

  final cuts = <SheetCut>[];
  for (var i = 0; i < run.length; i++) {
    final head = lines[run[i].at];
    final end = i + 1 < run.length ? run[i + 1].at : lines.length;
    // (points on the heading's row, or else those of the sub-parts added up)
    var points = pointsIn([for (var j = run[i].at; j < end && lines[j].page == head.page && lines[j].column == head.column && lines[j].line.top < head.line.bottom; j++) lines[j].line.text].join(' '));
    points ??= pointsIn([for (var j = run[i].at; j < end; j++) lines[j].line.text].join('\n'));
    cuts.add(SheetCut(page: head.page, column: head.column, columns: head.columns, y: math.max(0, head.line.top - 0.008), label: run[i].label, points: points));
  }
  final titled = lines.take(8).any((l) => _sheetTitle.hasMatch(l.line.text));
  final recognised = pages.length <= _sheetPages &&
      ((keyword && cuts.length >= 2) || (!keyword && cuts.length >= 2 && cuts.where((c) => c.points != null).length >= 2) || (titled && cuts.isNotEmpty));
  return SheetSplit(cuts, recognised: recognised);
}

/// The words of problem [index] of [cuts], in the order they are read.
String problemText(List<List<SheetLine>> pages, List<SheetCut> cuts, int index) {
  if (index < 0 || index >= cuts.length) return '';
  final from = cuts[index], to = index + 1 < cuts.length ? cuts[index + 1] : null;
  return [
    for (final l in _inOrder(pages))
      if (_within(SheetCut(page: l.page, column: l.column, y: (l.line.top + l.line.bottom) / 2), from, to)) l.line.text.trim(),
  ].join('\n');
}

bool _within(SheetCut at, SheetCut from, SheetCut? to) => SheetCut.compare(at, from) >= 0 && (to == null || SheetCut.compare(at, to) < 0);

/// The parts of the pages that problem [index] covers, in a document of [pageCount] pages.
List<SheetArea> problemAreas(List<SheetCut> cuts, int index, int pageCount) {
  if (index < 0 || index >= cuts.length) return const [];
  final from = cuts[index], to = index + 1 < cuts.length ? cuts[index + 1] : null;
  final out = <SheetArea>[];
  for (var page = from.page; page < pageCount && (to == null || page <= to.page); page++) {
    // (a page between two cuts is as the one the problem began on)
    final columns = page == from.page ? from.columns : (to != null && page == to.page ? to.columns : 1);
    for (var column = 0; column < columns; column++) {
      if (page == from.page && column < from.column) continue;
      if (to != null && page == to.page && column > to.column) break;
      final top = page == from.page && column == from.column ? from.y : 0.0;
      final bottom = to != null && page == to.page && column == to.column ? to.y : 1.0;
      // (nor is the margin above the next heading a part of this problem)
      if (bottom - top < 0.02 || (top == 0 && bottom <= 0.12 && out.isNotEmpty)) continue;
      out.add((page: page, left: columns == 2 && column == 1 ? 0.5 : 0.0, top: top, right: columns == 2 && column == 0 ? 0.5 : 1.0, bottom: bottom));
    }
  }
  return out;
}

/// The problem that the point at [y] down on [page] belongs to (in column [column]); -1 above the first one.
int problemAt(List<SheetCut> cuts, int page, double y, {int column = 0}) {
  final at = SheetCut(page: page, column: column, y: y);
  var out = -1;
  for (var i = 0; i < cuts.length; i++) {
    if (SheetCut.compare(cuts[i], at) <= 0) out = i;
  }
  return out;
}

/// The least a problem is high: two cuts are never closer than this.
const double minCutGap = 0.02;

/// [cuts] with [cut] added where it belongs; unchanged when there is a cut at that place already.
List<SheetCut> addCut(List<SheetCut> cuts, SheetCut cut) {
  if (cuts.any((c) => c.page == cut.page && c.column == cut.column && (c.y - cut.y).abs() < minCutGap)) return cuts;
  return [...cuts, cut]..sort(SheetCut.compare);
}

/// [cuts] without the one at [index]: its problem joins the one before (the first one's words belong to none then).
List<SheetCut> removeCut(List<SheetCut> cuts, int index) => [
      for (var i = 0; i < cuts.length; i++)
        if (i != index) cuts[i],
    ];

/// [cuts] with the one at [index] dragged to [y] on its page, kept between its neighbours there.
List<SheetCut> moveCut(List<SheetCut> cuts, int index, double y) {
  if (index < 0 || index >= cuts.length) return cuts;
  final cut = cuts[index];
  bool sameColumn(SheetCut c) => c.page == cut.page && c.column == cut.column;
  final low = index > 0 && sameColumn(cuts[index - 1]) ? cuts[index - 1].y + minCutGap : 0.0;
  final high = index + 1 < cuts.length && sameColumn(cuts[index + 1]) ? cuts[index + 1].y - minCutGap : 1.0 - minCutGap;
  if (high < low) return cuts;
  return [for (var i = 0; i < cuts.length; i++) i == index ? cut.copyWith(y: y.clamp(low, high).toDouble()) : cuts[i]];
}
