import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/flashcards.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/card_repository.dart';
import 'package:notes/core/spaced_repetition.dart' show Recall;
import 'package:notes/review/mastery.dart';
import 'package:notes/review/quote_reader.dart';
import 'package:notes/review/quotes.dart';
import 'package:notes/review/study_material.dart';
import 'package:notes/review/study_planner.dart';
import 'package:notes/review/study_progress.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A quote becomes a card, the card is answered, and what is remembered of that place changes in the study plan.
void main() {
  setUpAll(AppDatabase.initFfi);

  test('a card from a quote counts for its page in the study plan once it is answered', () async {
    final db = await AppDatabase.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    final cards = CardRepository(db);
    const quote = Quote(noteId: 'n', marks: [QuoteMark(page: 2, rect: Rect.zero, color: 1)], text: 'not everyone could follow', pageLabel: '31', anchor: 'a', fileName: 'Kant.pdf');
    final draft = quoteCardDraft(quote, 'Kant');
    expect(draft.back, contains('not everyone could follow'));
    expect(draft.back, contains('p. 31'));
    expect(await cards.addAll('n', [quoteCard(Flashcard('What fails the test?', draft.back), quote)]), 1);

    const unit = StudyUnit(id: 'n#0', noteId: 'n', title: 'Pages 1-4', minutes: 30, fromPage: 0, toPage: 3);
    final now = DateTime.now();
    final plan = StudyPlanEntry(id: 'p', name: 'P', exam: now.add(const Duration(days: 10)), units: const [unit], progress: const {'n#0': (learned: 1.0, reviewed: 1.0)});
    final before = PlanProgress.of(plan, now, index: MasteryIndex.of(await cards.all(), const []));
    expect(before.readiness, closeTo(1, 1e-9)); // (a card never answered says nothing)

    await cards.review((await cards.all()).single, Recall.again, now: now);
    final index = MasteryIndex.of(await cards.all(), const []);
    expect(index.forUnit(unit, now.add(const Duration(days: 10))).recall, isNotNull);
    expect(PlanProgress.of(plan, now, index: index).readiness, lessThan(before.readiness));
  });
}
