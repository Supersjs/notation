/// Problem sheets: a note marked as one, its problems (where each begins, see `question_split.dart`), and what the person says of each.
///
/// All of it is kept in `learning_items`, group `ps:<noteId>`: one row for the sheet and one for each problem, so that two devices that
/// worked on different problems merge. The state of a problem is only ever set by the person. The words of a problem are not kept: they
/// are read from the pages when they are shown.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../core/hlc.dart';
import '../core/page_moves.dart';
import '../data/learning_repository.dart';
import '../data/page_move_repository.dart';
import '../pdf/question_split.dart';
import '../pdf/slide_replace.dart';
import 'mastery.dart' show Place;
import 'mastery_repository.dart';

enum ProblemState {
  open('Open'),
  working('Working on it'),
  stuck('Stuck'),
  done('Done');

  /// English source text, shown through `tr()`.
  final String title;

  const ProblemState(this.title);

  static ProblemState byName(Object? name) => values.firstWhere((s) => s.name == name, orElse: () => open);
}

/// How much help was shown for a problem.
enum ProblemHelp { none, hint, step, answer }

/// What a check or a mark of the person's work on a problem, or asking for its solution, showed.
enum ProblemResult { right, partly, wrong, shown }

/// One problem of a sheet. Pages are those of the note as it is now.
class SheetProblem {
  final String id;

  /// Where it begins.
  final SheetCut cut;

  final ProblemState state;

  /// Where in the person's notes it is about, and whether they chose that themselves (what the search suggested is replaced by theirs).
  final List<Place> places;
  final bool placesByHand;

  final ProblemHelp help;

  /// The scores it gave evidence with so far (see [evidenceScore]).
  final Set<double> scored;

  /// The page of its own, after the sheet; null: it has none.
  final int? ownPage;

  /// Of a question of a past paper: the topic the person put it in (null: that of its place), and the card a practice exam made of it.
  final String? topic, cardId;

  const SheetProblem({required this.id, required this.cut, this.state = ProblemState.open, this.places = const [], this.placesByHand = false, this.help = ProblemHelp.none, this.scored = const {}, this.ownPage, this.topic, this.cardId});

  String get label => cut.label;

  /// Whether it is stuck, failed or left: what a study plan and a practice exam are offered. One solved in a check needs no "Done",
  /// and "Done" without any check counts as solved here.
  bool get unsolved => state == ProblemState.stuck || (!scored.any((s) => s > 0) && !(state == ProblemState.done && scored.isEmpty));
}

/// A note marked as a problem sheet, or one the person said is none.
class ProblemSheet {
  final String noteId;

  /// False: the person said it is none (after it was offered, or after it was one).
  final bool on;

  /// The graded part of the course it is handed in as; null: none chosen.
  final String? partId;

  /// Whether it was read as a past paper (its problems are its questions).
  final bool past;

  /// The pages of the sheet itself (what follows them is the person's work).
  final int pages;

  /// In the order they are read.
  final List<SheetProblem> problems;

  const ProblemSheet({required this.noteId, this.on = true, this.partId, this.past = false, this.pages = 0, this.problems = const []});

  List<SheetCut> get cuts => [for (final p in problems) p.cut];

  int get done => problems.where((p) => p.state == ProblemState.done).length;

  /// The pages after the sheet that belong to [p], of a note with [total] pages: its own page and those after it, up to the page of
  /// the next problem that has one.
  List<int> workPages(SheetProblem p, int total) {
    final own = p.ownPage;
    if (own == null) return const [];
    var end = total;
    for (final other in problems) {
      final at = other.ownPage;
      if (at != null && at > own && at < end) end = at;
    }
    return [for (var i = own; i < end; i++) i];
  }

  /// The problem at [y] on [page]: after the sheet the one whose pages these are, on it the one that begins above there; null above
  /// the first one.
  SheetProblem? at(int page, double y, {int column = 0}) {
    SheetProblem? of;
    for (final p in problems) {
      final own = p.ownPage;
      if (own != null && own <= page && (of == null || own > of.ownPage!)) of = p;
    }
    if (of != null) return of;
    final i = problemAt(cuts, page, y, column: column);
    return i < 0 ? null : problems[i];
  }
}

/// What a result is worth as evidence: right without help and never wrong before counts fully, right after help or a mistake half, a
/// wrong answer or the solution asked for not at all. Null: nothing is written down (the problem was solved before, so looking at the
/// solution or a slip in checking it again says nothing new; after the solution was shown, a right answer says nothing either).
double? evidenceScore(SheetProblem p, ProblemResult result) {
  final solved = p.scored.any((s) => s > 0);
  switch (result) {
    case ProblemResult.right:
      if (p.help == ProblemHelp.answer) return null;
      return p.help == ProblemHelp.none && !p.scored.contains(0) ? 1 : 0.5;
    case ProblemResult.partly:
      return solved ? null : 0.5;
    case ProblemResult.wrong:
    case ProblemResult.shown:
      return solved ? null : 0;
  }
}

/// How many pages the sheet itself has after [plan] replaced the slides of a note whose sheet had [pages]: up to the last page
/// that is a slide of the new file or was one of the sheet's.
int sheetPagesAfter(SlideReplacePlan plan, int pages) {
  var last = -1;
  for (final (i, item) in plan.items.indexed) {
    if (item.slide != null || item.page! < pages) last = i;
  }
  return last + 1;
}

/// The id of the evidence of one outcome of a problem: the same outcome again is the same row, so checking twice does not pile up,
/// also not from two devices, and also not after the problem's place was changed.
/// (Hashed: the other devices take no id of more than 100 characters.)
String problemEvidenceId(String problemId, double score) => 'ps${sha1.convert(utf8.encode('$problemId\n${(score * 10).round()}'))}';

class ProblemSheetRepository {
  final LearningRepository learning;

  ProblemSheetRepository(this.learning);

  late final PageMoveStore _moves = PageMoveStore(learning.database);

  static const _sheetKind = 'sheet', _problemKind = 'problem';

  /// The version of the rows made from reading a sheet: older than any change a person makes, so two devices that mark the same sheet
  /// while apart keep what was said of the problems on either.
  static final _read = Hlc.fromMs(1000);

  static String _sheetId(String noteId) => 'ps.$noteId';
  static String _problemId(String noteId, String key) => 'ps.$noteId.$key';

  /// The note of a problem's or a sheet's group.
  static String noteOf(String grp) => grp.substring(LearningRepository.sheetPrefix.length);

  /// Fires when a sheet changed.
  Stream<void> get changes => learning.changes.where((g) => g.any((x) => x.startsWith(LearningRepository.sheetPrefix)));

  Future<int> _now(String noteId) => PageMoveStore.stampIn(learning.database, noteId, DateTime.now().millisecondsSinceEpoch);

  /// What is kept of [noteId]; null: it was never marked, nor said to be none.
  Future<ProblemSheet?> of(String noteId) async {
    final rows = await learning.list(LearningRepository.sheetGroup(noteId));
    final head = rows.where((r) => r.kind == _sheetKind).firstOrNull;
    if (head == null) return null;
    final moves = await _moves.all();
    final own = moves[noteId] ?? PageMoves.empty;
    final problems = <SheetProblem>[];
    for (final r in rows) {
      if (r.kind != _problemKind) continue;
      final d = r.data;
      final at = d['page'];
      if (at is! int) continue;
      // (a problem whose page was deleted is left out; taking that back brings it back)
      final page = own.current(at, LearningRepository.pagesSince(d, r.updatedAt));
      if (page == null) continue;
      problems.add(SheetProblem(
        id: r.id,
        cut: SheetCut(
          page: page,
          y: _number(d['y']) ?? 0,
          column: d['c'] == 1 ? 1 : 0,
          columns: d['cs'] == 2 ? 2 : 1,
          label: d['n'] is String ? d['n'] as String : '',
          points: _number(d['pts']),
        ),
        state: ProblemState.byName(d['st']),
        places: [
          for (final p in d['at'] is List ? d['at'] as List : const [])
            if (p is Map && p['n'] is String) ?_placeNow(p, moves),
        ],
        placesByHand: d['hand'] == 1,
        help: ProblemHelp.values.where((h) => h.name == d['help']).firstOrNull ?? ProblemHelp.none,
        scored: {for (final s in d['sc'] is List ? d['sc'] as List : const []) ?_number(s)},
        topic: d['topic'] is String && (d['topic'] as String).isNotEmpty ? d['topic'] as String : null,
        cardId: d['card'] is String ? d['card'] as String : null,
        ownPage: d['own'] is int ? own.current(d['own'] as int, d['ownAt'] is int ? d['ownAt'] as int : r.updatedAt) : null,
      ));
    }
    problems.sort((a, b) {
      final c = SheetCut.compare(a.cut, b.cut);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    final d = head.data;
    final count = d['pages'] is int ? d['pages'] as int : 0;
    // (where the last of its pages that is still there went)
    int? last;
    for (var i = count - 1; i >= 0 && last == null; i--) {
      last = own.current(i, LearningRepository.pagesSince(d, head.updatedAt));
    }
    return ProblemSheet(noteId: noteId, on: d['on'] == true, partId: d['part'] is String ? d['part'] as String : null, past: d['past'] == 1, pages: last == null ? 0 : last + 1, problems: problems);
  }

  static double? _number(Object? v) => v is num ? v.toDouble() : null;

  static Place? _placeNow(Map p, Map<String, PageMoves> moves) {
    final note = p['n'] as String;
    if (p['p'] is! int) return Place(note);
    final page = (moves[note] ?? PageMoves.empty).current(p['p'] as int, p['pt'] is int ? p['pt'] as int : 0);
    return page == null ? null : Place(note, page);
  }

  /// The names of the notes [ids] that are there and open (a locked note is not named).
  Future<Map<String, String>> titles(Set<String> ids) async => ids.isEmpty
      ? const {}
      : {
          for (final r in await learning.database.query('notes', columns: ['id', 'title'], where: 'deleted_at IS NULL AND lock_mode = 0 AND id IN (${List.filled(ids.length, '?').join(',')})', whereArgs: ids.toList()))
            r['id'] as String: (r['title'] as String?) ?? '',
        };

  /// The sheets there are (not the notes said to be none).
  Future<List<ProblemSheet>> all() async => [
        for (final g in await learning.groups(prefix: LearningRepository.sheetPrefix))
          if (await of(noteOf(g)) case final s? when s.on) s,
      ];

  Future<void> _head(String noteId, Map<String, Object?> changed) async {
    final old = await learning.get(_sheetId(noteId));
    await learning.putWithNote(noteId, LearningRepository.sheetGroup(noteId), _sheetKind, {...?old?.data, ...changed}, id: _sheetId(noteId));
  }

  /// Marks [noteId], whose sheet has [pages] pages, as a problem sheet with the problems of [split]. A sheet that was one before has
  /// its problems still, with what was said of them.
  Future<void> mark(String noteId, SheetSplit split, int pages) async {
    final had = await learning.list(LearningRepository.sheetGroup(noteId), kind: _problemKind, includeRemoved: true);
    if (had.isEmpty) {
      final now = await _now(noteId);
      for (var i = 0; i < split.cuts.length; i++) {
        final cut = split.cuts[i];
        final key = cut.label.isEmpty ? '${i + 1}' : cut.label;
        await learning.putWithNote(noteId, LearningRepository.sheetGroup(noteId), _problemKind, _cutData(cut, now), id: _problemId(noteId, key), version: _read);
      }
    }
    final old = await learning.get(_sheetId(noteId));
    await _head(noteId, {'on': true, if (old?.data['pages'] == null) 'pages': pages, if (old?.data['pages'] == null) 'pt': await _now(noteId)});
  }

  /// Keeps the questions of the past paper [noteId], read as [split] with [pages] pages. It is not shown as a problem sheet, and one
  /// that was read before keeps what it had.
  Future<void> readPaper(String noteId, SheetSplit split, int pages) async {
    final old = await learning.get(_sheetId(noteId));
    final was = old?.data['on'] == true;
    await mark(noteId, split, pages);
    await _head(noteId, {'on': was, 'past': 1});
  }

  Future<void> setTopic(SheetProblem p, String? topic) => _change(p.id, {'topic': topic == null || topic.trim().isEmpty ? null : topic.trim()});

  Future<void> setCard(SheetProblem p, String cardId) => _change(p.id, {'card': cardId});

  /// The past papers there are.
  Future<List<ProblemSheet>> papers() async => [
        for (final g in await learning.groups(prefix: LearningRepository.sheetPrefix))
          if (await of(noteOf(g)) case final s? when s.past) s,
      ];

  /// The problem or question of [noteId] that became the card [cardId]; null: it is not one of those.
  Future<String?> problemOfCard(String noteId, String cardId) async => (await of(noteId))?.problems.where((p) => p.cardId == cardId).firstOrNull?.id;

  /// Says that [noteId] is no problem sheet: it is not offered again, and nothing of it is shown. [mark] takes this back.
  Future<void> dismiss(String noteId) => _head(noteId, {'on': false});

  /// Keeps that the sheet itself is now the first [pages] pages (a corrected file took its place, and may be longer).
  Future<void> setPages(String noteId, int pages) async => _head(noteId, {'pages': pages, 'pt': await _now(noteId)});

  Future<void> linkPart(String noteId, String? partId) => _head(noteId, {'part': partId});

  static Map<String, Object?> _cutData(SheetCut cut, int now) =>
      {'page': cut.page, 'pt': now, 'y': cut.y, if (cut.column != 0) 'c': cut.column, if (cut.columns != 1) 'cs': cut.columns, 'n': cut.label, 'pts': ?cut.points};

  Future<void> _change(String id, Map<String, Object?> changed) => learning.update(id, changed);

  /// Sets the state, which only the person does.
  Future<void> setState(SheetProblem p, ProblemState state) => _change(p.id, {'st': state.name});

  /// Keeps where [p] is about. [byHand]: the person chose it, and no search replaces it.
  Future<void> setPlaces(String noteId, SheetProblem p, List<Place> places, {bool byHand = false}) async {
    final at = [
      for (final place in places) {'n': place.noteId, 'p': ?place.page, if (place.page != null) 'pt': await _now(place.noteId)},
    ];
    await _change(p.id, {'at': at, if (byHand) 'hand': 1});
  }

  Future<void> setOwnPage(String noteId, SheetProblem p, int page) async => _change(p.id, {'own': page, 'ownAt': await _now(noteId)});

  /// Help was shown: kept as the most that was.
  Future<void> setHelp(SheetProblem p, ProblemHelp help) async {
    final name = (await learning.get(p.id))?.data['help'];
    final kept = ProblemHelp.values.where((h) => h.name == name).firstOrNull ?? ProblemHelp.none;
    if (help.index > kept.index) await _change(p.id, {'help': help.name});
  }

  /// Puts a border in at [cut], with the next number no problem has.
  Future<void> addBorder(ProblemSheet sheet, SheetCut cut) async {
    if (addCut(sheet.cuts, cut).length == sheet.problems.length) return;
    var number = 1;
    final used = {for (final p in sheet.problems) p.label};
    while (used.contains('$number')) {
      number++;
    }
    final key = LearningRepository.newId();
    await learning.putWithNote(sheet.noteId, LearningRepository.sheetGroup(sheet.noteId), _problemKind, _cutData(cut.copyWith(label: '$number'), await _now(sheet.noteId)), id: _problemId(sheet.noteId, key));
  }

  /// Takes the border of the problem at [index] away: it joins the one before.
  Future<void> removeBorder(ProblemSheet sheet, int index) => learning.remove(sheet.problems[index].id);

  Future<void> moveBorder(ProblemSheet sheet, int index, double y) async {
    final moved = moveCut(sheet.cuts, index, y);
    if (identical(moved, sheet.cuts)) return;
    final cut = moved[index];
    await _change(sheet.problems[index].id, {'y': cut.y, 'page': cut.page, 'pt': await _now(sheet.noteId)});
  }

  /// Keeps what a check of [p], or asking for its solution, showed, and writes the evidence of it. Setting a problem done writes
  /// nothing. The row is kept at the problem's page of the sheet and names the problem: it counts where the problem is about at the
  /// time it is read (see `MasteryRepository`), so it follows when that is found or changed later, here or on another device.
  Future<void> record(String noteId, SheetProblem p, ProblemResult result, MasteryRepository mastery) async {
    final now = (await of(noteId))?.problems.where((x) => x.id == p.id).firstOrNull ?? p;
    final score = evidenceScore(now, result);
    if (result == ProblemResult.shown) await setHelp(now, ProblemHelp.answer);
    if (score == null) return;
    await mastery.add(MasteryEntry(id: problemEvidenceId(now.id, score), noteId: noteId, page: now.cut.page, at: DateTime.now(), score: score, kind: MasteryEntry.quiz, ref: now.id));
    await _change(now.id, {
      'sc': {...now.scored, score}.toList()..sort(),
    });
  }
}
