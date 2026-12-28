/// An oral exam over notes: questions about the weakest places first, answered aloud (or in writing), marked against the words of the
/// notes, with at most two follow-up questions about what was missing. With a model it writes the questions and marks; without one the
/// questions come from headings, definitions and cards, and the person compares with the page and marks themselves.
///
/// Each answered question leaves one row in the evidence log (kind `quiz`); one that was not answered leaves none, unless its example
/// answer was asked for.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../ai/ai_prompt.dart';
import '../ai/ai_texts.dart';
import '../ai/search_passages.dart';
import '../ai/text_provider.dart';
import '../data/card_repository.dart';
import '../data/learning_repository.dart';
import '../data/note_repository.dart';
import '../l10n/language.dart';
import '../util/user_message.dart';
import 'ai_role.dart';
import 'card_worthy.dart';
import 'mastery.dart';
import 'mastery_repository.dart';
import 'problem_sheet.dart';
import 'quiz_generate.dart' show QuizModel;

/// How many follow-up questions one question gets at most.
const maxFollowUps = 2;

/// A page of a note (or, without a [page], the note) and what it says.
class OralPlace {
  final String noteId, noteTitle;

  /// Zero-based.
  final int? page;
  final String text;

  const OralPlace({required this.noteId, required this.noteTitle, this.page, required this.text});
}

/// What a question was made from.
enum OralFrom { card, definition, heading, page }

class OralQuestion {
  final OralPlace place;
  String prompt;

  /// The answer as a card or a definition has it, or as the model that wrote the question gave it; empty: the page's text is all there is.
  String expected;
  final OralFrom from;

  OralQuestion(this.place, this.prompt, {this.expected = '', required this.from});
}

enum PointState { said, half, missing }

class OralPoint {
  final PointState state;
  final String text;
  const OralPoint(this.state, this.text);
}

/// A question as it was gone through.
class OralItem {
  final OralQuestion question;

  /// The answers given: the first, then one for each follow-up answered.
  final answers = <String>[];

  /// The follow-up questions asked, the last one perhaps still open.
  final followUps = <String>[];

  /// What the model found in the answers (all of them taken together).
  List<OralPoint> points = const [];

  /// The example answer was shown before an answer.
  bool exampleShown = false;

  /// The person is comparing their answer with the page, to mark themselves.
  bool selfCheck = false;

  /// The person's own mark.
  PointState? own;

  /// Its note may not be read any more (locked or gone since the exam began): nothing of it is shown, kept or made a card of.
  bool locked = false;

  OralItem(this.question);

  bool get answered => answers.isNotEmpty;

  /// A follow-up is waiting for its answer.
  bool get followUpOpen => followUps.length >= answers.length && followUps.isNotEmpty && answered;

  bool get allSaid => points.isNotEmpty && points.every((p) => p.state == PointState.said);

  /// Right without help 1, with help (an example shown, or a follow-up that was needed) or half right 0.5, nothing 0; asked for the
  /// example and not answered 0; null: nothing to write down.
  double? get score {
    if (locked) return null;
    if (!answered) return exampleShown ? 0 : null;
    final double s;
    if (own case final own?) {
      s = switch (own) { PointState.said => 1, PointState.half => 0.5, PointState.missing => 0 };
    } else if (points.isNotEmpty) {
      s = allSaid ? (followUps.isEmpty ? 1 : 0.5) : (points.any((p) => p.state != PointState.missing) ? 0.5 : 0);
    } else {
      return exampleShown ? 0 : null; // (answered, and marked by nobody)
    }
    return exampleShown ? math.min(s, 0.5) : s;
  }
}

/// The reply to [AiTask.oralQuestion]; null when it has no question.
({String question, String answer})? parseOralQuestion(String reply) {
  String line(String key) => RegExp('^[\\s>*-]*$key[\\s*]*:[\\s*]*(.+?)[\\s*]*\$', multiLine: true, caseSensitive: false).firstMatch(reply)?.group(1) ?? '';
  final q = line('question');
  return q.isEmpty ? null : (question: q, answer: line('answer'));
}

/// The reply to [AiTask.oralMark]; null when it names no point.
({List<OralPoint> points, String followUp})? parseOralMark(String reply) {
  final points = <OralPoint>[];
  var followUp = '';
  for (final m in RegExp(r'^[\s>*-]*(said|half|missing|follow-?up)[\s*]*:[\s*]*(.+?)[\s*]*$', multiLine: true, caseSensitive: false).allMatches(reply)) {
    var text = m[2]!;
    if (text.length > 300) text = '${text.substring(0, 300)}...';
    final state = PointState.values.where((s) => s.name == m[1]!.toLowerCase()).firstOrNull;
    if (state == null) {
      followUp = text;
    } else if (points.length < 6) {
      points.add(OralPoint(state, text));
    }
  }
  return points.isEmpty ? null : (points: points, followUp: followUp);
}

String _clip(String s, int most) => s.length > most ? s.substring(0, most) : s;

const _pageChars = 4000;

AiPrompt oralQuestionPrompt(OralPlace place, String topic) =>
    AiTask.oralQuestion.template.fill({'topic': topic, 'text': _clip(place.text, _pageChars)}, format: AiTexts.oralQuestionFormat.fill(), exact: true);

AiPrompt oralMarkPrompt(OralItem item) => AiTask.oralMark.template.fill(
      {
        'question': [item.question.prompt, ...item.followUps].join('\n'),
        'text': _clip([if (item.question.expected.isNotEmpty) item.question.expected, item.question.place.text].join('\n\n'), _pageChars),
        'answer': _clip(item.answers.join('\n'), 3000),
      },
      format: AiTexts.oralMarkFormat.fill(),
      exact: true,
    );

final _heading = RegExp(r'^\s{0,3}#{1,6}\s+(.+?)[\s#]*$', multiLine: true);

/// The questions that can be asked of [place]: its cards, its definitions, its headings (of a page without any, its first line when that
/// reads as a title).
List<OralQuestion> candidatesOf(OralPlace place, Iterable<ReviewCard> cards) {
  final out = <OralQuestion>[];
  for (final c in cards) {
    if (c.source != place.noteId || c.card.page != place.page) continue;
    final (front, back) = c.card.faces;
    if (front.trim().isEmpty || back.trim().isEmpty || front.length > 300) continue;
    out.add(OralQuestion(place, front.trim(), expected: back.trim(), from: OralFrom.card));
  }
  for (final w in worthyTyped(place.text)) {
    if (w.kind != WorthyKind.definition) continue;
    out.add(OralQuestion(place, tr('What is meant by {term}?', {'term': w.term}), expected: w.text, from: OralFrom.definition));
  }
  var headings = [for (final m in _heading.allMatches(place.text)) m[1]!.replaceAll('**', '').trim()];
  if (headings.isEmpty) {
    final first = place.text.trim().split('\n').first.trim();
    if (first.length >= 4 && first.length <= 60 && !RegExp(r'[.!?;:,]$').hasMatch(first) && place.text.trim().length > first.length + 40) headings = [first];
  }
  for (final h in headings) {
    if (h.isNotEmpty) out.add(OralQuestion(place, tr('Explain in your own words: {topic}', {'topic': h}), from: OralFrom.heading));
  }
  final seen = <String>{};
  return [for (final q in out) if (seen.add(q.prompt)) q];
}

/// How many questions fit into [minutes].
int questionsFor(int minutes) => (minutes / 1.5).ceil().clamp(1, 30);

/// Up to [count] questions: the places known to be weak first (the weakest of them first), then those nothing is known of, then the
/// rest; one question a place before any place gets its second. With [model] a place nothing can be asked of by rule gets a question of
/// the model's.
List<OralQuestion> pickQuestions(List<OralPlace> places, Iterable<ReviewCard> cards, MasteryIndex index, DateTime now, int count, {bool model = false}) {
  final list = cards.toList();
  double rank(OralPlace p) {
    final r = index.recallAt([Place(p.noteId, p.page)], now).recall;
    if (r == null) return 1;
    return r < weakRecall ? r : 1 + r;
  }

  final ranked = [for (final (i, p) in places.indexed) (rank(p), i, p)]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  final queues = [
    for (final (_, _, p) in ranked)
      () {
        final found = candidatesOf(p, list);
        if (found.isEmpty && model && p.text.trim().length >= 80) {
          found.add(OralQuestion(p, tr('Explain what {note} says here.', {'note': p.noteTitle}), from: OralFrom.page));
        }
        return found;
      }(),
  ];
  final out = <OralQuestion>[];
  for (var round = 0; out.length < count && queues.any((q) => q.length > round); round++) {
    for (final q in queues) {
      if (out.length < count && q.length > round) out.add(q[round]);
    }
  }
  return out;
}

/// The pages of the notes [ids] with their words ([pages]: of a note only those, zero-based and inclusive). Locked notes and notes that
/// are gone give nothing. A problem sheet or a past paper is no lecture: its pages come without words, so that only its cards are asked.
Future<List<OralPlace>> oralPlaces(NoteRepository notes, Iterable<String> ids, Map<String, String> titles, {Map<String, List<(int, int)>> pages = const {}}) async {
  final out = <OralPlace>[];
  final sheets = ProblemSheetRepository(LearningRepository(notes.database));
  for (final id in ids) {
    if (!await notes.noteExists(id)) continue;
    final sheet = await sheets.of(id);
    final questionsOnly = sheet != null && (sheet.on || sheet.past);
    final byPage = <int, List<String>>{};
    for (final c in await passagesForSearch(notes, id, spoken: false)) {
      final page = c.page;
      if (page == null) continue;
      final ranges = pages[id];
      if (ranges != null && !ranges.any((r) => page >= r.$1 && page <= r.$2)) continue;
      (byPage[page] ??= []).add(c.text);
    }
    for (final page in byPage.keys.toList()..sort()) {
      out.add(OralPlace(noteId: id, noteTitle: titles[id] ?? tr('Untitled'), page: page, text: questionsOnly ? '' : byPage[page]!.join('\n\n')));
    }
  }
  return out;
}

/// One exam as it is taken.
class OralExam extends ChangeNotifier {
  final List<OralItem> items;
  final int minutes;

  /// Null: no model, the person marks.
  final QuizModel? model;

  /// Writes the evidence of one question.
  final Future<void> Function(OralItem item, double score) log;

  /// The assistant's part in the course of a note (see [AiRole]).
  final AiRole Function(String noteId) roleOf;

  /// Whether the note may still be read (it may have been locked since the exam began).
  final Future<bool> Function(String noteId) readable;
  final DateTime Function() now;
  final DateTime started;

  OralExam(List<OralQuestion> questions, {required this.minutes, this.model, required this.log, AiRole Function(String)? roleOf, Future<bool> Function(String)? readable, DateTime Function()? now})
      : items = [for (final q in questions) OralItem(q)],
        roleOf = roleOf ?? ((_) => AiRole.youFirst),
        readable = readable ?? ((_) async => true),
        now = now ?? DateTime.now,
        started = (now ?? DateTime.now)();

  int _at = 0;
  bool _over = false, _busy = false, _prepared = false, _moving = false;
  final _logged = <OralItem>{};
  AiCancel? _cancel;
  bool _disposed = false;

  /// What went wrong with the model, to be shown.
  String? problem;

  int get index => _at;
  bool get over => _over || items.isEmpty;
  bool get busy => _busy;

  /// The question in front has its words (a model may have to write them first).
  bool get ready => _prepared;
  OralItem get current => items[_at];

  Duration get left {
    final d = Duration(minutes: minutes) - now().difference(started);
    return d.isNegative ? Duration.zero : d;
  }

  /// Whether an example answer is offered now: the course says drafts first, nothing was answered yet and there is one to show.
  bool get offersExample => !over && !current.answered && !current.exampleShown && roleOf(current.question.place.noteId) == AiRole.draftFirst;

  /// What is shown as the example answer: the expected answer, else the page itself.
  String get example => current.question.expected.isNotEmpty ? current.question.expected : current.question.place.text;

  void _say() {
    if (!_disposed) notifyListeners();
  }

  Future<String?> _ask(AiPrompt prompt, int maxTokens) async {
    final m = model;
    if (m == null || !await readable(current.question.place.noteId)) return null;
    final cancel = _cancel = AiCancel();
    try {
      final reply = await m(prompt, maxTokens: maxTokens, cancel: cancel);
      return cancel.cancelled ? null : reply;
    } catch (e) {
      if (!cancel.cancelled) problem = userMessage(e);
      return null;
    }
  }

  /// Looks again whether the note of [item] may be read; false: its words are not to be shown or used.
  Future<bool> _check(OralItem item) async {
    final locked = !await readable(item.question.place.noteId);
    if (locked != item.locked) {
      item.locked = locked;
      _say();
    }
    return !locked;
  }

  /// Looks again at every question gone through and the one in front: a note may be locked while the exam is on the screen.
  Future<void> recheck() async {
    for (var i = 0; i <= _at && i < items.length; i++) {
      await _check(items[i]);
    }
  }

  /// Has the question in front ready: a heading or a page becomes a question of the model's, when there is one.
  Future<void> prepare() async {
    if (over || _prepared || _busy) return;
    final item = current, q = item.question;
    _busy = true;
    final may = await _check(item);
    if (_disposed || over || !identical(item, current)) return;
    _busy = false;
    if (may && model != null && (q.from == OralFrom.heading || q.from == OralFrom.page)) {
      _busy = true;
      _say();
      final reply = await _ask(oralQuestionPrompt(q.place, q.prompt), 400);
      final made = reply == null ? null : parseOralQuestion(reply);
      if (made != null) {
        q.prompt = made.question;
        q.expected = made.answer;
      }
      // (gone on in the meantime: what is busy now belongs to another question)
      if (_disposed || over || !identical(item, current)) return;
      _busy = false;
    }
    _prepared = true;
    _say();
  }

  /// The example answer is looked at before answering (only where [offersExample]).
  Future<void> showExample() async {
    if (!offersExample) return;
    final item = current;
    if (!await _check(item) || over || !identical(item, current) || item.answered) return;
    item.exampleShown = true;
    _say();
  }

  /// Takes an answer (to the question, or to the open follow-up) and marks it.
  Future<void> answer(String text) async {
    // (without a model an answer thought through is one too)
    if (over || _busy || (text.trim().isEmpty && model != null)) return;
    final item = current;
    _busy = true;
    final may = await _check(item);
    if (_disposed || over || !identical(item, current)) return;
    _busy = false;
    if (!may) return;
    item.answers.add(text.trim());
    problem = null;
    if (model == null) {
      item.selfCheck = true;
      _say();
      return;
    }
    _busy = true;
    _say();
    final reply = await _ask(oralMarkPrompt(item), 600);
    final mark = reply == null ? null : parseOralMark(reply);
    if (_disposed || !identical(item, current)) return;
    final still = await _check(item);
    if (_disposed || !identical(item, current)) return;
    _busy = false;
    if (!still) {
      _say();
      return;
    }
    if (mark == null) {
      item.selfCheck = true; // (no verdict: the person compares)
    } else {
      item.selfCheck = false;
      item.points = mark.points;
      if (mark.followUp.isNotEmpty && !item.allSaid && item.followUps.length < maxFollowUps) item.followUps.add(mark.followUp);
    }
    _say();
  }

  /// Gives the model up and lets the person mark.
  void stopMarking() => _cancel?.cancel();

  void markOwn(PointState state) {
    if (over || !current.selfCheck || current.locked) return;
    current.own = state;
    _say();
  }

  Future<void> _keep(OralItem item) async {
    if (!await _check(item)) return;
    final score = item.score;
    if (score == null || !_logged.add(item)) return;
    try {
      await log(item, score);
    } catch (e) {
      debugPrint('keeping what an oral question showed failed: $e');
    }
  }

  /// On to the next question; the exam is over when there is none or the time is up.
  Future<void> next() async {
    if (over || _moving) return;
    _moving = true; // (a second press while the evidence is written)
    _cancel?.cancel();
    _busy = false;
    await _keep(current);
    final last = _at + 1 >= items.length || left == Duration.zero;
    if (last) await recheck(); // (before the summary shows their words)
    _moving = false;
    if (last) {
      _over = true;
    } else {
      _at++;
      _prepared = false;
    }
    problem = null;
    _say();
    await prepare();
  }

  /// Stops now; what was answered is kept.
  Future<void> end() async {
    if (over || _moving) return;
    _moving = true;
    _cancel?.cancel();
    _busy = false;
    await _keep(items[_at]);
    await recheck(); // (before the summary shows their words)
    _moving = false;
    _over = true;
    _say();
  }

  /// The questions that were answered or whose example was asked for, for the summary; those of notes locked since are not among them.
  List<OralItem> get gone => [for (final (i, item) in items.indexed) if (i <= _at && !item.locked && (item.answered || item.exampleShown)) item];

  /// How many questions are left out because their note was locked.
  int get leftOut => [for (final (i, item) in items.indexed) if (i <= _at && item.locked) item].length;

  @override
  void dispose() {
    // (left without an end: what was answered is kept all the same)
    if (!over) unawaited(_keep(items[_at]));
    _disposed = true;
    _cancel?.cancel();
    super.dispose();
  }
}

/// The evidence of a question, written where the note is still there and not locked.
Future<void> Function(OralItem, double) oralLog(NoteRepository notes, MasteryRepository? mastery) => (item, score) async {
      final place = item.question.place;
      if (mastery == null || !await notes.noteExists(place.noteId) || await notes.locks.lockModeOf(place.noteId) != 0) return;
      await mastery.add(MasteryEntry.now(place.noteId, score, page: place.page, kind: MasteryEntry.quiz, ref: 'oral'));
    };

/// What was missed in [items], as cards to offer: the question for the front, what was left out for the back.
List<({String noteId, int? page, String front, String back})> missedCards(Iterable<OralItem> items) {
  final out = <({String noteId, int? page, String front, String back})>[];
  for (final item in items) {
    final score = item.score;
    if (score == null || score >= 1) continue;
    final missed = [for (final p in item.points) if (p.state != PointState.said) p.text];
    final q = item.question;
    final back = missed.isNotEmpty ? missed.join('\n') : (q.expected.isNotEmpty ? q.expected : _clip(q.place.text, 500));
    out.add((noteId: q.place.noteId, page: q.place.page, front: q.prompt, back: back));
  }
  return out;
}
