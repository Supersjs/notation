import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/flashcards.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/card_repository.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/extensions/command_api.dart';

void main() {
  setUpAll(AppDatabase.initFfi);

  test('MoreApi.listCards excludes cards from locked notes even while open and applies limit after filtering', () async {
    final db = await AppDatabase.open(path: ':memory:');
    addTearDown(db.close);
    final notes = NoteRepository(db);
    final cards = CardRepository(db);

    final lockedId = await notes.createNote(title: 'Secret');
    final openId = await notes.createNote(title: 'Public');
    await db.update('notes', {'lock_mode': 1}, where: 'id = ?', whereArgs: [lockedId]);

    final earlier = DateTime(2025, 1, 1);
    final later = DateTime(2025, 1, 2);
    await cards.insertNew(lockedId, [const Flashcard('SECRET FRONT', 'SECRET BACK')], now: earlier);
    await cards.insertNew(openId, [const Flashcard('PUBLIC FRONT', 'PUBLIC BACK')], now: later);

    final api = CommandApi(notes, cards: cards, isOpen: (_) => true);

    final all = await api.listCards(due: false, limit: 1);
    expect(all.map((c) => c['front']), ['PUBLIC FRONT']);

    final due = await api.listCards(due: true, limit: 1);
    expect(due.map((c) => c['front']), ['PUBLIC FRONT']);

    // Sanity check: the locked card is still in DB (simulating an unlocked open session).
    expect((await cards.all()).map((c) => c.card.front), contains('SECRET FRONT'));
  });
}
