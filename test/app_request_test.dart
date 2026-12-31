import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/app_request.dart';
import 'package:notes/ai/note_agent.dart';

void main() {
  test('the tools a request is about by its words', () {
    void has(String request, List<String> tools, {List<String> before = const []}) {
      final got = toolsNamedIn(request, before: before);
      for (final t in tools) {
        expect(got, contains(t), reason: request);
      }
    }

    has('Remind me tomorrow at 8 in the morning to bring my lab coat.', ['reminders.add']);
    has('Erinnere mich eine Stunde vorher daran.', ['reminders.add', 'calendar.events']);
    has('I missed the last sessions. Plan the sessions of my biology study plan again.', ['study.list', 'study.replan']);
    has('Accept all the changes in this note.', ['note.resolveChanges']);
    has('Verwirf die Änderungen in dieser Notiz.', ['note.resolveChanges']);
    has('Tag this note with exam', ['note.addTags']);
    has('Move page 3 to the front.', ['pages.move']);
    has('Move the text box with the exam questions to page 1.', ['textBoxes.list', 'textBoxes.move']);
    has('Delete my note called Old draft.', ['notes.trash', 'notes.list']);
    has('Make a new note called Osmosis with three points about osmosis.', ['notes.create']);
    has('Oh no, I still need it. Bring it back.', ['notes.restore'], before: ['notes.trash']);
    has('Actually make that the day after tomorrow.', ['tasks.list', 'tasks.update'], before: ['tasks.add']);
    has('Ajoute une tâche pour demain : acheter des stylos.', ['tasks.list']);
    has('Recuérdame mañana a las 9 que tengo que llevar la bata.', ['reminders.add']);
    expect(toolsNamedIn('Add the Golgi apparatus to the organelles, with what it does.'), isEmpty);
    expect(toolsNamedIn('Make this shorter', before: ['note.insertText', 'notes.search']), isEmpty);
    // (each of them exists)
    final all = {for (final t in agentTools) t.name, 'cards.make', 'quiz.make', 'exam.make', 'note.make', 'study.weak', 'study.propose', 'job.plan'};
    has('Make the word Mitochondria bold.', ['note.format']);
    has('Get me ready for the exam', ['job.plan', 'quiz.make']);
    has('Three flashcards from the slides', ['cards.make', 'pdf.read']);
    has('And the next one too', ['note.format'], before: ['note.format']);
    expect(toolsNamedIn('reminder task calendar exam flashcards clipboard changes page text box picture draw folder tag star new note delete note').difference(all), isEmpty);
  });

  test('questions about what the person has in the app', () {
    for (final q in const [
      'What is in my calendar in the next seven days?', 'Which of my tasks are still open?', 'Was steht als Nächstes in meinem Kalender?', 'When is my biology exam, and how many days are left?', 'Which reminders do I have?',
      'Habe ich am Freitag Zeit?', 'Do I have time on Friday?', 'Was steht morgen an?', 'Quelles sont mes tâches ?', '¿Qué tengo en el calendario mañana?', 'Show my tasks', 'What is due this week?',
    ]) {
      expect(asksOwnPlans(q), isTrue, reason: q);
    }
    for (final q in const [
      'What is osmosis?', 'Which tasks are in this note?', 'When is the exam according to my note?', 'How do I plan my essay?', 'What does a ribosome do?', 'Wann war die Französische Revolution?', 'Is my solution right?', 'Add a task to buy pens, due tomorrow.', 'Explain the term calendar effect',
    ]) {
      expect(asksOwnPlans(q), isFalse, reason: q);
    }
  });

  test('weak places, work to be checked, reminders, planning again', () {
    expect(asksOwnWeakness('What am I worst at in this note?'), isTrue);
    expect(asksOwnWeakness('Wo bin ich noch schwach?'), isTrue);
    expect(asksOwnWeakness('What is a weak acid?'), isFalse);
    expect(asksOwnWeakness('Which bonds are the weakest?'), isFalse);
    expect(asksToCheckWork('Check my work on page 4.'), isTrue);
    expect(asksToCheckWork('Kontrolliere meine Rechnung'), isTrue);
    expect(asksToCheckWork('How does the heart do its work?'), isFalse);
    expect(wantsReminder('Tag this note with exam, and remind me on Friday to go through it.'), isTrue);
    expect(wantsReminder('Add a task to buy pens.'), isFalse);
    expect(replans('I missed the last sessions. Plan the sessions of my biology study plan again.'), isTrue);
    expect(replans('Plane meine Lernsitzungen neu.'), isTrue);
    expect(replans('Explain the plan of the French again'), isFalse);
  });

  test('what of a request is still to be done', () {
    const two = 'Tag this note with exam, and remind me on the day after tomorrow at 5 pm to go through it.';
    expect(stillAsked(two, {'note.addTags'}).single, contains('reminders.add'));
    expect(stillAsked(two, {'reminders.add'}).single, contains('note.addTags'));
    expect(stillAsked(two, {'note.addTags', 'reminders.add'}), isEmpty);
    expect(stillAsked('Get me ready for the exam: write a summary of this note, make flashcards and a quiz.', {'job.plan'}), isEmpty);
    expect(stillAsked('Make four flashcards from this note.', {'cards.make'}), isEmpty);
    expect(stillAsked('Explain osmosis', {}), isEmpty);
    expect(stillAsked('Write a line about how to make flashcards', {'note.insertText'}), isEmpty);
  });
}
