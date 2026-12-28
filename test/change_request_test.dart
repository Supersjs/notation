import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/change_request.dart';
import 'package:notes/l10n/french.dart';
import 'package:notes/l10n/german.dart';
import 'package:notes/l10n/italian.dart';
import 'package:notes/l10n/spanish.dart';

/// Only a message that asks for a change lets the assistant change the open note without asking, so what counts as one is held to
/// these examples. When in doubt the answer is no.
void main() {
  const asks = [
    // English
    'Fix the spelling', 'fix the typos on page 2', 'Tidy up this page', 'Add a summary', 'add a summary at the end', 'Can you fix this?', 'Could you please rewrite the introduction',
    'Please make this a table', 'Turn this into a list', 'Delete the last page', 'Number the headings', 'Bold the key terms', 'Highlight the definitions',
    'Summarise this and add it to the note', 'Read page 3, then correct the mistakes', 'I want you to reorganise the sections', 'Change the title to Cells', 'Yes, fix it',
    'Do this: add a table of contents', 'Remind me to hand in the sheet on Friday', 'Star this note', 'Draw a triangle', 'Write a conclusion', 'Now shorten it',
    'Below the line about primary keys, add a sentence on foreign keys.', 'At the end, write a short conclusion', 'In the section Keys, please replace the first sentence.', 'Call this note "Relational databases".',
    'Translate the section about keys into German, right there in the note.', 'Can you translate this page in place?', 'Undo that.', 'Oh no, please put it back.', 'Swap the two sections', 'Mach das rückgängig', 'Annule ça', 'Deshazlo', 'Annulla', 'After the second heading, insert another example',
    // German
    'Unter der Zeile über Schlüssel, füge einen Satz hinzu', 'Nenne diese Notiz "Datenbanken"', 'Übersetze den Abschnitt direkt in der Notiz', 'Mach eine Tabelle daraus', 'Füge eine Zusammenfassung hinzu', 'Korrigiere die Rechtschreibung', 'Kannst du die Fehler korrigieren?', 'Bitte die Überschriften fett machen',
    'Die Überschriften fett machen', 'Schreib eine Einleitung', 'Lösche die letzte Seite', 'Ändere den Titel', 'Könntest du das bitte umformulieren und kürzen?', 'Lege eine Notiz an',
    // French
    'Ajoute un résumé', 'Corrige les fautes', 'Peux-tu corriger les fautes ?', 'Ajoute-le à la note', 'Mets les titres en gras', 'Fais un tableau', "Pouvez-vous reformuler l'introduction ?",
    // Spanish
    'Añade un resumen', 'Corrige las faltas', '¿Puedes corregir las faltas?', 'Añádelo a la nota', 'Haz una tabla', 'Cambia el título',
    // Italian
    'Aggiungi un riassunto', 'Correggi gli errori', 'Puoi correggere gli errori?', 'Aggiungilo alla nota', 'Fai una tabella', 'Cambia il titolo',
  ];

  const doesNotAsk = [
    // English
    'What does this change?', 'Summarise this', 'summarise the note for me', 'How do I fix this error?', 'Explain the table', 'Explain this', 'What are the key points?',
    'Can you explain how to delete a page?', 'Did you change anything?', 'Should I change the title?', 'Why would anyone remove it?', 'Explain how compilers parse and sort tokens',
    'Change of basis: what is it?', 'Set theory in two sentences', 'Note that I disagree. Why is that?', 'Correct me if I am wrong: this is a ring', 'Make sense of this for me',
    'Put simply, what is entropy?', 'Translate this page', 'What does “delete the note” mean here?', 'Is "add a heading" written anywhere?', 'Remind me what an eigenvalue is',
    'Name the three joins in the note', 'In SQL, delete is dangerous', 'In the lecture, what does the professor change?', 'Translate this section', 'Explain the table in the note', 'Summarise what is in the note',
    'In SQL, insert what exactly?', 'Call me when you are done', 'What do you call this note type?', 'At the start, sort order did not matter', 'What stands right there in the note?',
    'Nenne die drei Joins', 'Übersetze diesen Abschnitt',
    'yes', 'ok', 'go on', 'Go on with the rest', 'do it', 'mach das', 'mach weiter', '',
    // German
    'Was ändert das?', 'Fasse das zusammen', 'Wie korrigiere ich diesen Fehler?', 'Erkläre die Tabelle', 'Kannst du mir erklären, wie man eine Datei löscht?', 'Was muss ich ändern?',
    'Kurze Frage: was ist ein Vektor?', 'Andere Frage: warum?',
    // French
    'Résume ceci', 'Comment corriger cette erreur ?', 'Explique le tableau', "Qu'est-ce que ça change ?",
    // Spanish
    'Resume esto', '¿Cómo corrijo este error?', 'Explica la tabla', '¿Qué cambia esto?',
    // Italian
    'Riassumi questo', 'Come posso correggere questo errore?', 'Spiega la tabella', 'Sistema operativo: che cos’è?',
  ];

  test('a message that asks to change or make something', () {
    expect([for (final m in asks) if (!asksForChange(m)) m], isEmpty);
  });

  test('a question, a wish to know, a quoted word or a bare "yes" does not', () {
    expect([for (final m in doesNotAsk) if (asksForChange(m)) m], isEmpty);
  });

  test('a short correction right after a change', () {
    for (final m in ['Shorter please, one sentence is enough.', 'No, I meant in the section about keys.', 'And the same for joins.', 'Under Transactions instead', 'Bitte etwas kürzer', 'Nein, unter Schlüssel', 'Plus court', 'Más corto', 'Più corto']) {
      expect(correctsChange(m), isTrue, reason: m);
    }
    for (final m in ['No thanks', 'And why is that?', 'And what is a join', 'Thanks', 'Tell me more about joins', 'Nice', 'In the lecture, what was said', '']) {
      expect(correctsChange(m), isFalse, reason: m);
    }
  });

  test('what only says to go on', () {
    for (final m in ['yes', 'Yes, please', 'go on', 'Go on with the rest', 'do it', 'ja bitte', 'mach weiter', 'oui', 'sí', 'vai avanti', 'continue']) {
      expect(goesOn(m), isTrue, reason: m);
    }
    for (final m in ['no', 'what?', 'yes but delete the last page', 'the second one', '']) {
      expect(goesOn(m), isFalse, reason: m);
    }
  });

  test('many ways to say it: requests in other words than add, change and delete, and questions that sound like them', () {
    const requests = [
    'Bring some order into this note with headings, but keep everything I wrote.', 'Structure this note.', 'Give this note a structure.', 'Give this section a better title.', //
    'Get rid of the last paragraph.', 'Take out the line about locks.', 'Take the second sentence out.', 'Drop the last bullet point.', 'Cut this down to three sentences.', //
    'Cut the last paragraph.', 'Include an example under Joins.', 'Start a new section about indexes.', 'Break this up into bullet points.', 'Break the long paragraph into two.', //
    'Combine the two lists.', 'Join the two paragraphs.', 'Copy the first line to the end.', 'Fill in the missing definitions.', 'Fill the table with the values from above.', //
    'Cross out the third task.', 'Check off the first to-do.', 'Check the box for sheet 3.', 'Untick free fall.', 'Leave out the example.', 'Spell out the abbreviations.', //
    'Use headings in this note.', 'Group the bullet points by topic.', 'Separate the two topics with a heading.', 'Switch the first two lines.', 'Exchange the two sections.', //
    'Flip the order of the list.', 'Alphabetise the list.', 'Note down that the exam is on Friday.', 'Jot down that the exam is on Friday.', 'Prepend a summary.', 'Polish this paragraph.', //
    'Can the second paragraph be shorter?', 'Could you maybe shorten this?', "I'd like a heading above the list.", 'I want the list sorted.', 'I need a table of the three joins under Joins.', //
    'There should be a heading above the list.', 'The title should be Databases II.', 'This paragraph needs to be shorter.', 'My note needs headings.', 'Bring Ordnung in die Notiz.', //
    'Bring die Liste in die richtige Reihenfolge.', 'Strukturiere die Notiz.', 'Teile den Absatz in zwei.', 'Fasse die beiden Listen zusammen und schreib sie unter Joins.', //
    'Streich den letzten Satz.', 'Streiche die Zeile über Locks.', 'Nimm sie raus.', 'Die Hausaufgaben sind erledigt, nimm sie raus.', 'Hak die erste Aufgabe ab.', 'Pack die Definition unter Keys.', //
    'Notiere, dass die Prüfung am Freitag ist.', 'Gib der Notiz einen besseren Titel.', 'Ich möchte eine Überschrift über der Liste.', 'Der Titel soll Datenbanken heissen.', //
    'Mach daraus eine Liste.', "Mets de l'ordre dans cette note.", 'Structure cette note.', 'Enlève la dernière phrase.', 'Barre la dernière tâche.', 'Coche la première tâche.', //
    'Donne un meilleur titre à cette note.', 'Regroupe les points par thème.', 'Pon orden en esta nota.', 'Estructura esta nota.', 'Marca la primera tarea.', 'Tacha la última línea.', //
    'Junta las dos listas.', 'Dale un título mejor.', 'Metti ordine in questa nota.', 'Struttura questa nota.', 'Unisci le due liste.', 'Dividi il paragrafo in due.', 'Spunta il primo compito.', //
    'Dai un titolo migliore a questa nota.', 'Get rid of the empty lines.', 'Take the example out of the first section.', 'Cut the introduction a bit.', 'Drop the second heading.', //
    'Merge both lists into one.', 'Give each section a short title.', 'Put this in order please.', 'Could you perhaps move the table up?', 'The list is wrong, correct it.', //
    "That's outdated, delete it.", "I'd like a short summary section at the top of my note.", 'I want this paragraph shorter.', 'My notes need more structure.', 'The second heading should be called Indexes.', //
    'Break this into three paragraphs.', 'Split it into two sections.', 'Copy the definition below the table.', 'Check the box next to sheet 4.', 'Leave out the last sentence.', //
    'Swap the first and the last row.', 'Bitte bring die Punkte in eine sinnvolle Reihenfolge.', 'Der zweite Absatz ist zu lang, kürze ihn.', 'Lass den letzten Satz weg.', //
    'Gib dem Abschnitt eine Überschrift.', 'Teil die Notiz in zwei Abschnitte auf.', 'Ich brauche eine Tabelle unter dem ersten Absatz.', 'Kannst du vielleicht die Liste sortieren?', //
    'Sépare la note en deux sections.', 'Donne un titre à chaque section.', 'Le titre est faux, corrige-le.', 'Divide la nota en dos secciones.', 'Ponle un título a la nota.', //
    'Está mal, corrígelo.', 'Dividi la nota in due sezioni.', 'Il titolo è sbagliato, correggilo.', 'Take the second bullet out, it is wrong.', 'Get rid of everything below the table.', //
    'Give the note a proper structure.', 'Bring the two definitions together under Keys.', 'The dates are wrong, fix them.', "I'd like another heading before the exam part.", //
    'This section needs a title.', 'Break the text into short paragraphs.', 'Perhaps move the summary to the top.', 'Fill in the gaps in the table.', 'Could the title be shorter?', //
    'Structure this page a bit better.', 'Die Liste ist durcheinander, sortiere sie.', 'Nimm den zweiten Punkt raus.', 'Gib jedem Kapitel eine Überschrift.', 'Bring bitte Ordnung in das Ganze.', //
    'Streich alles, was doppelt ist.', "Mets les points dans l'ordre.", 'La liste est fausse, corrige-la.', 'Pon la tabla debajo del título.', 'Dai un titolo a questa sezione.',
    ];
    const more = ['Fill in the missing translations.', 'Fill out the table.', 'Complete the definitions.'];
    expect([for (final r in more) if (!asksForChange(r)) r], isEmpty);
    const questions = [
    'Bring me up to speed on joins.', 'What does this bring?', 'Give me an example of a join.', 'Give me a summary.', 'Give an example of a left join.', 'Give the definition of a primary key.', //
    'Take me through the proof.', 'Take a look at my solution.', 'Take the first formula: why is it squared?', 'Drop me a hint.', 'Break it down for me.', 'Break this down for me, please.', //
    'Break down the proof.', 'Use the formula to find s for t = 3.', 'Use an example to explain joins.', 'Use simple words.', 'Check my solution.', 'Check the worked example.', //
    'Check this for mistakes.', 'Combine the two formulas, what do you get?', 'Compare the two lists.', 'Group theory: what is a normal subgroup?', 'Structure of a cell?', //
    'Structure and function of the membrane', 'Note that I have not had integrals yet. What is this?', 'Note taking tips?', 'Cut to the chase.', 'Include sources in your answer.', //
    'Leave the maths out and explain it simply.', 'Start with the basics.', 'Start a quiz.', 'Start from the definition and explain it.', 'Fill me in on what I missed.', 'Clarify the second sentence.', //
    'Spell it out for me.', 'Switch to German.', 'Switch statements in Java?', 'I need help with joins.', 'I need an explanation of joins.', 'I want to understand joins.', //
    "I'd like an example.", 'I want a simple explanation.', 'Should there be a heading above the list?', 'Why does this paragraph need to be shorter?', 'The exam is on Friday.', //
    'The answer should be 5, right?', 'What should the title be?', 'What needs to be in the summary?', 'My note says 40 m, is that right?', 'Can the primary key be empty?', //
    'Could the table have no key?', 'Can a list be sorted in linear time?', 'Join the tables orders and customers: what is the SQL?', 'Copy that.', 'Teile und herrsche: was ist das?', //
    'Teile mir mit, wann die Prüfung ist.', 'Gib mir ein Beispiel.', 'Gib ein Beispiel für einen Join.', 'Gib die Definition von Zelle.', 'Nimm an, t = 3. Was ist s?', 'Nimm die erste Formel: was bedeutet a?', //
    'Notiere ich das richtig?', 'Ich möchte wissen, was ein Join ist.', 'Ich möchte ein Beispiel.', 'Was soll der Titel sein?', 'Soll der Titel kürzer sein?', 'Bring mir Joins bei.', //
    'Bring mich auf den neuesten Stand.', 'Struktur der Zelle?', 'Pack das Thema einfach an, wo fange ich an?', 'Donne-moi un exemple.', 'Donne un exemple de jointure.', 'Structure de la cellule ?', //
    "Note de cours, c'est quoi le thème ?", 'Compare les deux listes.', 'Dame un ejemplo.', 'Da un ejemplo de join.', 'Estructura de la célula?', 'Marca la diferencia: ¿qué es un join?', //
    'Dammi un esempio.', 'Struttura della cellula?', 'Dai, spiegami i join.', 'Compara las dos listas.', 'Take the last paragraph and explain it to me.', 'Take each point and quiz me on it.', //
    'Leave the note as it is, just answer: what is a key?', 'Break the definition down for me.', 'Break the second paragraph down so I understand it.', 'Include an example in your explanation.', //
    'Include the page number in the answer.', 'Copy, thanks!', 'Combine these ideas into an explanation.', 'Separate chaining or open addressing, which is faster?', 'Cut elimination: what is it?', //
    'Drop the formalities and tell me the point.', 'Fill me in on the last chapter.', 'Group these words by meaning for me?', 'I need a list of topics to study.', 'I need the definition of entropy.', //
    'I want a table that compares the joins.', 'I need an example of this.', 'I want to be better at maths.', 'The title of my note is confusing me.', 'This paragraph should be about osmosis, is it?', //
    'The first line is the definition.', 'The note must be from last week.', 'My note is missing something, what is it?', 'Can the list be empty?', 'Can the first line be true?', //
    'Start the next topic.', 'Start a new topic: what is entropy?', 'Give the title of the book.', 'Give me the title of section 2.', 'Give each step of the proof.', 'Give this some thought: why is it negative?', //
    'Get order of magnitude right: is it 10^3?', 'In a B-tree, split the root, then what happens?', 'When a node is full, split it, but which key goes up?', 'If I move the charge, the field changes. Why?', //
    'To solve it, move the 3 to the other side. Did I get that right?', 'You said I should delete the node, move it up, and rebalance.', 'So I just remove the minus, add it back, and that is it.', //
    'Teile den Kuchen in 8 Stücke, wie viel bekommt jeder?', 'Teil 2 verstehe ich nicht.', 'Bring die Gleichung in die Normalform: wie geht das?', 'Bring das bitte auf den Punkt.', //
    'Lass uns weitermachen.', 'Lass mich raten, 5?', 'Nimm den ersten Satz und erkläre ihn.', 'Ich brauche ein Beispiel.', 'Ich brauche eine Erklärung.', 'Ich möchte eine Liste der Themen.', //
    'Der Titel sagt mir nichts.', 'Der zweite Absatz ist zu schwer.', 'Gib mir die Definition.', 'Gib der Reihe nach alle Schritte an.', 'Die Formel stimmt, oder?', 'Marque de politesse ?', //
    "Donne la définition d'une clé.", 'Coupe le son.', 'Combine les deux idées dans ton explication.', 'Complète ma phrase : la cellule est...', 'Divide 12 entre 4.', 'Combina las dos ideas y explícamelo.', //
    'Da la definición de clave.', 'Dividi 12 per 4.', 'Dai la definizione di chiave.', 'Completa: la cellula è...', 'Copia conforme cosa significa?', 'Structure my learning for this week.', //
    'Exchange rates: how do they work?', 'Polish notation, what is that?', 'Flip a coin 3 times: what is the chance of 3 heads?', 'Take the second bullet, what does it mean?', //
    'Take a guess.', 'Leave it, next question.', 'Leave that out of the discussion: is light a wave?', "The dates are wrong, aren't they?", 'The result is negative, why?', //
    'The proof is long, can you explain the idea?', 'The lecture was fast, so explain it slowly.', 'That is hard, tell me more.', 'This is wrong, right?', 'It is clear now, thanks.', //
    'The cell has a nucleus, what else?', 'Bring an example.', 'Put simply, what is entropy?', 'Get to the point.', 'Fill in the blank: the powerhouse of the cell is...', //
    'Give me three titles for my essay.', 'Give the first three steps.', 'Could the answer be shorter?', 'Can the explanation be simpler?', 'Break it into steps for me: how do I integrate this?', //
    'I would like to see the proof.', 'I need to finish this section today.', 'I need this explained.', 'I want the short version.', 'Die Formel ist lang, was bedeutet sie?', //
    'Das ist schwer, erklär es nochmal.', 'Das ist falsch, oder?', 'Nimm einfach an, dass x positiv ist.', 'Gib mir einen Tipp.', 'Gib mir einen Titel für den Aufsatz.', 'Bring mir den ersten Abschnitt näher.', //
    "C'est difficile, explique encore.", 'Donne-moi un titre pour mon exposé.', 'La fórmula es larga, qué significa?', 'Es difícil, explícalo otra vez.', 'È difficile, spiegalo ancora.', //
    'Dammi la definizione.',
    ];
    expect([for (final r in requests) if (!asksForChange(r)) r], isEmpty, reason: 'these ask for a change');
    expect([for (final q in questions) if (asksForChange(q)) q], isEmpty, reason: 'these do not');
  });

  test('the change that is suggested asks for one in every language', () {
    for (final english in ['Fix the spelling mistakes', 'Make a note that sums up my notes about exams']) {
      for (final words in [english, germanTexts[english]!, frenchTexts[english]!, spanishTexts[english]!, italianTexts[english]!]) {
        expect(asksForChange(words), isTrue, reason: words);
      }
    }
  });
}
