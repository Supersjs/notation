import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/request_language.dart';

void main() {
  test('short requests show their language', () {
    const said = {
      'Correct my handwritten remark about locks: it should say deadlock.': 'English',
      'Add the formula for the average speed as number 4 of the list.': 'English',
      'Put the line about ribosomes with the other bullet points, so that all four are together.': 'English',
      'Undo that.': 'English',
      'Why?': 'English',
      'pls add smth short about foriegn keys under keys': 'English',
      'Die Hausaufgaben sind erledigt, nimm sie raus.': 'German',
      'Erzähl mir mehr darüber.': 'German',
      'Kürzer bitte': 'German',
      'Wann ist die Prüfung?': 'German',
      'Ergänze bei den Mitochondrien, dass sie eine Doppelmembran haben.': 'German',
      'Ajoute une phrase sur les clés étrangères.': 'French',
      'Explique-moi la photosynthèse, plus court.': 'French',
      'Añade una frase sobre las claves.': 'Spanish',
      'Aggiungi una frase sulle chiavi alla fine della nota.': 'Italian',
    };
    for (final e in said.entries) {
      expect(requestLanguage([e.key]), e.value, reason: e.key);
    }
  });

  test('words quoted from the note do not count, and a message without a language takes that of the one before', () {
    expect(requestLanguage(['Delete "Die Prüfung ist im April und nicht im Mai".']), 'English');
    expect(requestLanguage(['Übersetze „the cat is on the mat“']), 'German');
    expect(requestLanguage(['OK', 'Wann ist die Prüfung?']), 'German');
    expect(requestLanguage(['Mitochondrien?']), isNull);
    expect(requestLanguage(const []), isNull);
  });
}
