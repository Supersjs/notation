/// Whether the words a model wants to search the web for have anything to do with what the person asked. Words only, no model call: it
/// changes nothing by itself, it only decides whether the card says so and offers words of the question.
library;

import 'rank_terms.dart';
import 'retrieval_gate.dart';

/// Words of a question that say what to do, not what about ("add more info about ...", "look it up on the web").
final _asking = {
  for (final w in rankTerms('add append insert put include expand extend continue go look looking search searching find check google web online internet wikipedia source sources link links '
      'info infos information informations more some further additional extra detail details something anything thing things know learn read use help section paragraph text document answer question again first '
      // German
      'such suche suchen nachschauen schau schaue recherchiere recherchieren finde finden fuge fuege hinzu erganze erganzen mehr weitere weiteren netz quelle quellen informationen einzelheiten abschnitt absatz antwort frage nochmal '
      // French
      'cherche chercher recherche rechercher trouve trouver ajoute ajouter ajoutez informations renseignements davantage internet ligne paragraphe texte reponse encore '
      // Spanish
      'busca buscar encuentra encontrar anade anadir agrega agregar informacion mas detalles linea parrafo texto fuentes respuesta '
      // Italian
      'cerca cercare trova trovare aggiungi aggiungere informazioni dettagli rete paragrafo testo fonti risposta ancora'))
    w,
};

/// The words of [question] that name what it is about, as they were typed ("greek history" of "add more info about greek history"); empty
/// when it names nothing ("look it up").
String searchSubject(String question) {
  final out = <String>[];
  var length = 0;
  for (final w in overviewSubject(question).split(' ')) {
    if (w.isEmpty || rankTerms(w).every(_asking.contains)) continue;
    length += w.length + 1;
    if (out.length == 10 || length > 90) break;
    out.add(w);
  }
  return out.join(' ');
}

/// Whether [words] share a word with [about]. The first four letters do ("Greece" and "Greek"): this must not doubt good words.
bool sharesWords(String words, String about) {
  Set<String> starts(String text) => {for (final t in rankTerms(text)) if (!_asking.contains(t)) t.length > 4 ? t.substring(0, 4) : t};
  return starts(words).intersection(starts(about)).isNotEmpty;
}
