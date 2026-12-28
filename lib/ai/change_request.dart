/// Whether what the person typed asks for something to be changed or made (English, German, French, Spanish, Italian). It decides what
/// the assistant may do without asking first (see note_agent.dart), so only the person's own message is ever given to it: never a
/// quoted selection, the text of a note or what a tool said. When in doubt it says no: the assistant can still ask to edit, and then
/// every change needs leave.
library;

/// Whether [request] is the person asking to change or make something.
bool asksForChange(String request) {
  // ("do it", "mach das": that goes on with something, and says nothing of its own)
  if (goesOn(request)) return false;
  for (final clause in _clauses(request)) {
    if (_asks(clause)) return true;
  }
  return false;
}

/// Whether [request] only tells the assistant to go on with what it was at ("yes", "go on", "do it").
bool goesOn(String request) {
  final words = _words(_plain(request));
  if (words.isEmpty || words.length > 5) return false;
  return words.every(_goWords.contains) && words.any(_goStarts.contains);
}

/// Whether [request] is a short correction of what was just changed ("shorter please", "no, under Keys", "and the same for joins"). It is
/// only asked right after an answer that changed the note because the person wanted it.
bool correctsChange(String request) {
  if (request.contains('?')) return false;
  final words = _words(_plain(request));
  if (words.isEmpty || words.length > 14) return false;
  if (words.any((w) => _asking.contains(w) || _knowing.contains(w))) return false;
  final at = words.indexWhere((w) => !_pleasant.contains(w));
  return at >= 0 && _corrects.contains(words[at]);
}

const _pleasant = {'oh', 'hm', 'hmm', 'ok', 'okay', 'good', 'great', 'nice', 'please', 'a', 'bit', 'much', 'gut', 'schon', 'super', 'bitte', 'etwas', 'viel', 'bien', 'un', 'peu', 'poco', 'mucho', 'molto', 'bene', 'por', 'favor', 'per', 'favore', 'stp', 'svp'};
const _knowing = {'what', 'why', 'who', 'when', 'where', 'which', 'tell', 'mean', 'means', 'thanks', 'thank', 'danke', 'merci', 'gracias', 'grazie', 'pourquoi', 'quoi', 'quel', 'quelle', 'que', 'porque', 'cual', 'perche', 'cosa', 'quale'};
const _corrects = {
  'no', 'nope', 'not', 'shorter', 'longer', 'simpler', 'smaller', 'bigger', 'larger', 'clearer', 'instead', 'rather', 'actually', 'but', 'and', 'also', 'same', 'too', 'only', 'without', 'with', //
  'under', 'below', 'above', 'after', 'before', 'at', 'in', 'further', 'higher', 'lower', //
  'nein', 'nicht', 'doch', 'kurzer', 'kuerzer', 'langer', 'laenger', 'einfacher', 'kleiner', 'grosser', 'groesser', 'lieber', 'stattdessen', 'aber', 'und', 'auch', 'ohne', 'mit', 'unter', 'uber', 'ueber', 'nach', 'vor', 'am', 'im', 'weiter', //
  'non', 'pas', 'plus', 'moins', 'plutot', 'mais', 'et', 'aussi', 'sans', 'avec', 'sous', 'apres', 'avant', 'dans', 'au', //
  'mas', 'menos', 'mejor', 'pero', 'y', 'tambien', 'sin', 'con', 'bajo', 'debajo', 'despues', 'antes', 'en', 'al', //
  'piu', 'meno', 'meglio', 'invece', 'ma', 'anche', 'senza', 'sotto', 'sopra', 'dopo', 'prima', 'nel', 'nella', 'alla',
};

const _goStarts = {
  'yes', 'ok', 'okay', 'sure', 'go', 'continue', 'do', 'proceed', 'carry', 'please', 'ja', 'weiter', 'mach', 'tu', 'genau', 'oui', 'continuez', //
  'vas', 'allez', 'fais', 'si', 'continua', 'sigue', 'adelante', 'hazlo', 'vai', 'fallo',
};
const _goWords = {
  ..._goStarts, 'on', 'ahead', 'it', 'that', 'this', 'with', 'the', 'rest', 'then', 'thanks', 'bitte', 'das', 'so', 'gerne', 'mit', 'dem', //
  'merci', 'le', 'y', 'avec', 'suite', 'por', 'favor', 'con', 'el', 'resto', 'grazie', 'avanti', 'per', 'il', 'all', 'them',
};

/// The message without what it quotes, in small letters without accents.
String _plain(String text) {
  var t = text.toLowerCase();
  t = t.replaceAll(RegExp('“[^”]*”|„[^“”]*[“”]|«[^»]*»|"[^"]*"|`[^`]*`'), ' x ');
  const from = 'äàáâãéèêëíìîïóòôöõúùûüñç';
  const to = 'aaaaaeeeeiiiiooooouuuunc';
  for (var i = 0; i < from.length; i++) {
    t = t.replaceAll(from[i], to[i]);
  }
  return t.replaceAll('ß', 'ss').replaceAll(RegExp('[’\']'), ' ').replaceAll(RegExp('[¿¡]'), ' ');
}

List<String> _words(String text) => [for (final m in RegExp('[a-z0-9]+').allMatches(text)) m[0]!];

/// The parts of the message that can each be a request: its sentences, and what follows "and then", "and add it..." and the like.
Iterable<({List<String> words, bool question})> _clauses(String text) sync* {
  final plain = _plain(text);
  for (final m in RegExp(r'([^.!?;:\n]+)([.!?;:\n]*)').allMatches(plain)) {
    final parts = m[1]!.split(RegExp(
        // ("and then", ", then", and "and <verb> it/them/this/the ..." - a bare "and" also joins two things that are only spoken about)
        r',?\s+(?:and then|then|and also|und dann|dann|et puis|puis|y luego|luego|e poi|poi)\s+|,\s*(?=please\s|bitte\s)|\s+(?:and|und|et|y|e)\s+(?=[a-z]+(?:\s+|-)(?:it|them|this|that|these|es|ihn|sie|le|la|les|them)\b)|\s+(?:and|und|et|y|e)\s+(?=\S+(?:lo|la|los|las)\b)'));
    // ("Below the line about keys, add ...": the place comes first)
    if (_placeFirst.firstMatch(m[1]!) case final at? when !m[2]!.contains('?')) {
      final words = _words(m[1]!.substring(at.end));
      if (words.length > 1 && (_verbs.contains(words.first) || _withObject.contains(words.first)) && (_objects.contains(words[1]) || _counts.contains(words[1]))) yield (words: words, question: false);
    }
    for (var i = 0; i < parts.length; i++) {
      final words = _words(parts[i]);
      if (words.isNotEmpty) yield (words: words, question: m[2]!.contains('?'));
      // ("The homework is done, take it out.": what is the matter, and then the request)
      if (m[2]!.contains('?') || !_matter.hasMatch(parts[i].trim())) continue;
      for (final later in parts[i].split(',').skip(1)) {
        final words = _words(later);
        if (words.isNotEmpty) yield (words: words, question: false);
      }
    }
  }
}

/// A message that says of something of the note what is the matter with it, before the first comma.
final _matter = RegExp(r'^(?:(?:the|this|that|these|those|my|die|der|das|diese|dieser|dieses|meine|mein|le|la|les|ce|cette|ma|mon|el|los|las|esta|este|il|lo|i|gli|questo|questa) (?:\w+ ){0,4}?|that |it |das |es |c )'
    r'(?:is|are|was|were|has|s|ist|sind|war|hat|fehlt|est|sont|son|e|mal)\b[^,]*,|^esta mal,|^e sbagliat[oa],');

/// A message that starts with a place, up to the comma after it.
final _placeFirst = RegExp(r'^\s*(?:(?:and|then|please|now|also|und|bitte|et|puis|y|luego|e|poi) )?'
    r'(?:below|under|underneath|beneath|above|over|after|before|behind|next to|beside|between|at|in|on|to(?= (?:the|this|that|my)\b)|'
    r'unter|unterhalb|uber|ueber|oberhalb|nach|vor|hinter|neben|zwischen|am|im|bei|an|zu|'
    r'sous|dessous|au|aux|apres|avant|entre|dans|a|en|sur|debajo|bajo|encima|despues|antes|al|tras|sotto|sopra|dopo|prima|tra|nel|nella|alla)\b[^,]*,\s*(?:(?:please|bitte|s il te plait|por favor|per favore)\s+)?');
const _counts = {'one', 'two', 'three', 'another', 'more', 'einen', 'zwei', 'drei', 'noch', 'deux', 'trois', 'dos', 'tres', 'due', 'tre', 'un', 'text', 'new'};

/// "Call this note ...": a name for the note, a section or a page. ("Name the three joins" is a question.)
final _naming = RegExp(r'^(?:call|name|title) (?:this|the|my) (?:\w+ )?(?:note|section|heading|page|document|chapter)\b|'
    r'^(?:nenne?|betitle) (?:diese|die|meine|den|das|diesen) (?:\w+ )?(?:notiz|seite|abschnitt|uberschrift|ueberschrift|dokument|kapitel)\b|'
    r'^(?:appelle|nomme|intitule)z? (?:cette|la|ma|ce|le) (?:\w+ )?(?:note|page|section|titre|document|chapitre)\b|'
    r'^(?:llama|nombra|titula) (?:a )?(?:esta|la|mi|este|el) (?:\w+ )?(?:nota|pagina|seccion|titulo|documento|capitulo)\b|'
    r'^(?:chiama|nomina|intitola) (?:questa|la|mia|questo|il) (?:\w+ )?(?:nota|pagina|sezione|titolo|documento|capitolo)\b');

/// What is asked to be done with the text of the note where it stands ("translate that section, right there in the note"). Without
/// such a place these are questions, answered in the conversation.
final _inPlace = RegExp(r'\b(?:in place|(?:right|directly|straight) (?:there |here )?(?:in|into) (?:the|my|this) (?:note|text|document)|'
    r'direkt (?:dort |hier )?(?:in der|in die|in meiner|in meine|im) (?:notiz|text|dokument)|'
    r'directement dans (?:la|ma|le|mon) (?:note|texte|document)|directamente en (?:la|mi|el) (?:nota|texto|documento)|'
    r'direttamente (?:nella|nel) (?:mia |mio )?(?:nota|testo|documento))\b');
const _onText = {
  'translate', 'summarise', 'summarize', 'explain', 'expand', 'answer', 'solve', 'list', 'define', 'complete', 'ubersetze', 'uebersetze', 'ubersetz', //
  'fasse', 'erklare', 'erklaere', 'beantworte', 'lose', 'loese', 'traduis', 'traduisez', 'resume', 'explique', 'reponds', 'traduce', 'explica', 'responde', //
  'resuelve', 'traduci', 'riassumi', 'spiega', 'rispondi', 'risolvi',
};

/// The parts of a note, as requests name them (without accents; the plural and other endings are allowed by what follows them).
const _part = r'(?:note|section|introduction|conclusion|paragraph|sentence|line|list|heading|title|bullet|point|row|column|word|page|text|task|to do|todo|item|example|definition|abbreviation|entry|entries|box|topic|chapter|caption|'
    r'notiz|abschnitt|absatz|absatze|satz|satze|zeile|liste|uberschrift|ueberschrift|titel|punkt|stichpunkt|spalte|wort|worter|seite|aufgabe|beispiel|kapitel|definition|'
    r'phrase|paragraphe|ligne|titre|puce|colonne|mot|tache|exemple|definition|chapitre|'
    r'nota|seccion|parrafo|frase|linea|lista|titulo|punto|columna|palabra|pagina|tarea|casilla|ejemplo|definicion|texto|'
    r'sezione|paragrafo|riga|titolo|colonna|parola|compito|compiti|casella|esempio|definizione|testo)(?:s|es|n|en|e|i)?';
const _than = r'(?:shorter|longer|simpler|clearer|bigger|smaller)';

/// Requests that take more than their first word to tell: "get rid of the last paragraph", "bring some order into this", "give this note
/// a title", "I'd like a heading above the list". Not for questions.
final _phrases = [
  // English
  r'^(?:get rid of|leave out|take out|cross out|strike out|spell out|check off|tick off|jot down|note down|write down) \w+',
  '^(?:cut|drop|combine|copy|switch|separate|fill|group|structure) (?:\\w+ ){0,4}?$_part\\b(?! (?:for me|in your)\\b)',
  '^(?:take|leave) (?:\\w+ ){0,4}?$_part out\\b|^include (?:a|an|another) (?:\\w+ ){0,2}?$_part (?:under|below|above|after|before|at)\\b',
  r'^break (?:the|this|that|it|each|every) (?:\w+ ){0,3}?(?:up )?into\b(?!.*\bfor me\b)|^flip the (?:order|list|rows|lines|columns)\b|^structure (?:it|this)$',
  '^join (?:\\w+ ){0,4}?$_part\\b',
  r'^(?:cut|break) (?:this|that|it) (?:up|down) (?:in|to)(?:to)? ',
  r'^(?:fill (?:in|out)|complete) (?:the|my|all|every|these) (?!blank\b)',
  r'^fill (?:the|this|my) (?:\w+ ){0,3}(?:table|gap|blanks|definition)s?\b',
  r'^(?:check|uncheck|tick|untick) (?:the|this|that) (?:\w+ ){0,2}(?:box|to do|todo|task)\b',
  r'^(?:start|begin) (?:a|another) new (?:section|paragraph|page|list|line|heading|table)\b',
  r'^(?:bring|get|put) (?:some |more |a bit of )?(?:order|structure) (?:in|into|to)\b|^bring (?:the|this|these|my|both|all) .*\b(?:together|into|in|to|under|above|below)\b',
  r'^give (?:it|this|that|the|my|each|every) (?:\w+ ){0,3}?(?:a|an|some|better|new) (?:\w+ ){0,2}(?:title|name|heading|structure|caption)s?\b',
  r'^(?:use|clarify|summari[sz]e|include) .*\bin (?:this|my) note$',
  r'^i (?:d like|would like|want|need) (?:a|an|another|some) (?:\w+ ){0,2}(?:heading|title|table|list|line|section|sentence|example|paragraph|box)s? (?:\w+ ){0,6}?(?:above|below|under|before|after|at the (?:end|start|top|bottom)|in (?:the|my|this) note)\b',
  r'^i (?:d like|would like|want|need) (?:the|my|this|these|it) (?:\w+ ){0,5}?(?:to be )?(?:sorted|shorter|longer|simpler|clearer|deleted|removed|gone|moved|bold|numbered|underlined|corrected|fixed)$',
  r'^there should be (?:a|an|another) (?:\w+ ){0,2}(?:heading|title|table|list|line|section|sentence|example|paragraph)\b',
  '^(?:the|this|my) (?:\\w+ ){0,3}?$_part (?:should|must|needs to|has to|ought to) be (?:called|named|renamed|deleted|removed|moved|$_than)\\b|^the title (?:should|must) be ',
  '^(?:the|this|my) (?:\\w+ ){0,3}?$_part needs? (?:a |an |some |more |better )*(?:heading|title|structure|order|table|example)s?\\b',
  // German
  r'^bring(?:e)? (?:\w+ )?(?:ordnung|struktur)\b|^bring(?:e)? (?:die|den|das|diese|diesen|dieses|meine) .*\b(?:reihenfolge|ordnung|form)\b|^schaffe? (?:\w+ )?(?:ordnung|struktur)\b',
  r'^teile? (?:die|den|das|diese|diesen|dieses) .*\b(?:in|auf)\b',
  r'^pack(?:e)? (?:die|den|das|diese|diesen|dieses|es|sie|ihn) .*\b(?:unter|uber|ueber|nach|vor|in|ans|an das)\b',
  r'^(?:nimm|streich|streiche|lass) (?:\w+ ){1,8}(?:raus|heraus|weg|hinein|rein|auf|durch)$',
  r'^notiere? (?:dass|die|den|das|dir)\b',
  r'^gib (?:der|dem|dieser|diesem|meiner|meinem|ihr|ihm|jedem|jeder) .*\b(?:titel|namen|uberschrift|ueberschrift|struktur|uberschriften|ueberschriften)\b',
  r'^ich (?:mochte|moechte|hatte gern|haette gern|will|brauche) (?:noch )?(?:einen|eine|ein) (?:\w+ ){0,2}(?:uberschrift|ueberschrift|tabelle|liste|titel|zeile|abschnitt|satz|beispiel) (?:\w+ ){0,5}?(?:uber|ueber|unter|vor|nach|am|in der notiz)\b',
  r'^der titel (?:soll|sollte|muss) .*\b(?:heissen|lauten|sein)$',
  // French, Spanish, Italian
  r'^donne(?:z)? (?:\w+ ){1,4}(?:titre|nom|structure) (?:\w+ )?a (?:cette|ma|la|ce|cet|chaque)\b',
  '^(?:divise|separe|combine|copie|coupe|marca|separa|divide|combina|copia|dividi|dai a) (?:\\w+ ){0,4}?$_part\\b',
  r'^(?:da|dale|ponle) (?:\w+ ){0,3}titulo\b|^(?:dai|dagli|dalle|da) (?:\w+ ){0,3}(?:titolo|nome) (?:\w+ )?a (?:questa|questo|mia|la)\b',
].map(RegExp.new).toList();

/// "Can the second paragraph be shorter?"
final _couldBe = RegExp('^(?:can|could) (?:the|this|that|my) (?:\\w+ ){0,3}?$_part (?:\\w+ ){0,2}?be (?:\\w+ )?$_than\\b');

/// What may stand before the verb of a request: politeness and the small words that join sentences.
const _before = [
  'maybe', 'perhaps', 'possibly', 'vielleicht', 'peut etre', 'quizas', 'tal vez', 'forse', 'can you', 'could you', 'would you', 'will you', 'can u', 'i want you to', 'i would like you to', 'i d like you to', 'i need you to', 'let s', 'lets', //
  'please', 'pls', 'plz', 'kindly', 'just', 'now', 'then', 'and', 'also', 'ok', 'okay', 'so', 'great', 'thanks', 'thank you', 'hey', 'hi', 'yes', 'no', //
  'kannst du', 'konntest du', 'koenntest du', 'wurdest du', 'wuerdest du', 'konnen sie', 'koennen sie', 'konnten sie', 'wurden sie', 'kannst', //
  'bitte', 'mir', 'mal', 'jetzt', 'nun', 'dann', 'und', 'noch', 'auch', 'ja', 'doch', //
  'peux tu', 'pouvez vous', 'pourrais tu', 'pourriez vous', 'tu peux', 's il te plait', 's il vous plait', 'stp', 'svp', 'maintenant', 'ensuite', 'et', 'puis', 'merci', 'oui', //
  'puedes', 'podrias', 'puede', 'podria', 'por favor', 'porfa', 'ahora', 'luego', 'y', 'tambien', 'si', 'me', //
  'puoi', 'potresti', 'puo', 'per favore', 'per piacere', 'ora', 'adesso', 'poi', 'e', 'anche',
];

const _askingPolitely = {'puedes', 'podrias', 'puede', 'podria', 'puoi', 'potresti', 'puo'};

/// Politeness that makes what follows a request, in the languages that put the verb at the end.
final _polite = RegExp(r'^(?:\w+ )?(?:kannst|konntest|koenntest|wurdest|wuerdest|konnen|koennen|konnten|wurden|bitte)\b|\bbitte\b');

/// Verbs that ask for a change wherever a request starts with them.
const _verbs = {
  // English
  'add', 'append', 'insert', 'write', 'create', 'make', 'fix', 'correct', 'tidy', 'clean', 'rewrite', 'reword', 'rephrase', 'improve', //
  'shorten', 'lengthen', 'delete', 'remove', 'erase', 'replace', 'rename', 'retitle', 'turn', 'convert', 'put', 'move', 'reorder', 'rearrange', //
  'organise', 'organize', 'reorganise', 'reorganize', 'restructure', 'format', 'reformat', 'underline', 'capitalise', 'capitalize', 'italicise', 'italicize', 'indent', //
  'prepend', 'alphabetise', 'alphabetize', 'untick', 'uncheck', 'undo', 'revert', 'restore', 'swap', 'proofread', 'trash', 'schedule', 'simplify', 'condense', 'extend', 'paste', 'highlight', 'bold',
  // German
  'strukturiere', 'streich', 'streiche', 'fuge', 'fuege', 'erganze', 'ergaenze', 'schreib', 'schreibe', 'erstelle', 'erstell', 'erzeuge', 'losche', 'loesche', 'entferne', 'ersetze', //
  'korrigiere', 'korrigier', 'verbessere', 'formatiere', 'gliedere', 'sortiere', 'benenne', 'verschiebe', 'zeichne', 'markiere', 'unterstreiche', //
  'wandle', 'uberarbeite', 'ueberarbeite', 'aufraumen', 'aufraeumen', 'raum', 'raume', 'ubernimm', 'uebernimm', 'vereinfache', 'vertausche',
  // French
  'annule', 'annulez', 'ajoute', 'ajoutez', 'corrige', 'corrigez', 'ameliore', 'ameliorez', 'reformule', 'reformulez', 'reecris', 'reecrivez', 'supprime', 'supprimez', //
  'efface', 'enleve', 'enlevez', 'remplace', 'remplacez', 'mets', 'mettez', 'cree', 'creez', 'ecris', 'ecrivez', 'range', 'rangez', 'trie', 'triez', //
  'deplace', 'deplacez', 'renomme', 'renommez', 'raccourcis', 'dessine', 'dessinez', 'transforme', 'transformez', 'convertis', 'modifie', 'modifiez', //
  'insere', 'inserez', 'souligne', 'surligne', 'nettoie', 'nettoyez', 'fais', 'faites', 'organisez', 'changez',
  // Spanish
  'deshaz', 'deshace', 'anade', 'agrega', 'arregla', 'mejora', 'reescribe', 'borra', 'elimina', 'quita', 'reemplaza', 'sustituye', 'pon', 'haz', 'crea', //
  'escribe', 'ordena', 'organiza', 'mueve', 'renombra', 'acorta', 'dibuja', 'convierte', 'cambia', 'modifica', 'inserta', 'subraya', 'resalta', //
  'formatea', 'limpia',
  // Italian
  'annulla', 'ripristina', 'aggiungi', 'correggi', 'migliora', 'riscrivi', 'cancella', 'rimuovi', 'togli', 'sostituisci', 'metti', 'fai', 'scrivi', 'riordina', 'sposta', //
  'rinomina', 'accorcia', 'disegna', 'trasforma', 'converti', 'inserisci', 'sottolinea', 'evidenzia', 'formatta', 'pulisci',
};

/// Words that are a verb of change only when an object follows ("number the headings"; not "number theory", "a short question").
const _withObject = {
  'change', 'edit', 'update', 'set', 'number', 'sort', 'file', 'tag', 'mark', 'order', 'split', 'merge', 'polish', 'exchange', 'draw', 'star', //
  'complete', 'finish', 'adjust', 'expand', 'tick', 'andere', 'aendere', 'kurze', 'kuerze', 'ordne', 'lege', 'leg', 'setz', 'setze', 'trage', 'hake', //
  'mach', 'mache', 'hak', 'stelle', 'fa', 'sistema', //
  'barre', 'coche', 'regroupe', 'fusionne', 'estructura', 'tacha', 'junta', 'struttura', 'unisci', 'spunta',
};
const _objects = {
  'the', 'a', 'an', 'both', 'beide', 'this', 'that', 'these', 'those', 'it', 'them', 'all', 'my', 'each', 'every', 'up', 'some', //
  'die', 'den', 'das', 'diese', 'diesen', 'dieses', 'es', 'ihn', 'sie', 'alle', 'meine', 'meinen', 'mein', 'meiner', 'der', 'dem', 'ein', 'eine', 'einen', //
  'daraus', 'hier', //
  'le', 'la', 'les', 'ce', 'cette', 'ces', 'un', 'une', 'mon', 'mes', 'el', 'los', 'las', 'este', 'esta', 'estos', 'estas', 'una', 'mi', 'mis', //
  'il', 'lo', 'i', 'gli', 'questo', 'questa', 'questi', 'queste', 'uno', 'mio', 'mia',
};

/// Infinitives, as German and French requests use them ("kannst du ... korrigieren", "peux-tu corriger").
const _infinitives = {
  'machen', 'hinzufugen', 'hinzufuegen', 'einfugen', 'einfuegen', 'erganzen', 'ergaenzen', 'schreiben', 'erstellen', 'loschen', 'loeschen', //
  'entfernen', 'andern', 'aendern', 'ersetzen', 'korrigieren', 'verbessern', 'formatieren', 'gliedern', 'sortieren', 'ordnen', 'umbenennen', //
  'verschieben', 'kurzen', 'kuerzen', 'zeichnen', 'markieren', 'unterstreichen', 'setzen', 'umwandeln', 'uberarbeiten', 'ueberarbeiten', //
  'ruckgangig', 'rueckgaengig', 'aufraumen', 'aufraeumen', 'anlegen', 'eintragen', 'vereinfachen',
  'ajouter', 'corriger', 'ameliorer', 'reformuler', 'reecrire', 'supprimer', 'effacer', 'enlever', 'remplacer', 'mettre', 'creer', 'ecrire', //
  'ranger', 'organiser', 'trier', 'deplacer', 'renommer', 'raccourcir', 'dessiner', 'transformer', 'convertir', 'changer', 'modifier', 'inserer', //
  'souligner', 'surligner', 'formater', 'nettoyer', 'rendre', 'faire', //
  'anadir', 'agregar', 'corregir', 'arreglar', 'mejorar', 'reescribir', 'borrar', 'eliminar', 'quitar', 'reemplazar', 'poner', 'hacer', 'crear', //
  'escribir', 'ordenar', 'organizar', 'mover', 'renombrar', 'acortar', 'dibujar', 'cambiar', 'insertar', 'subrayar', 'resaltar', 'formatear', //
  'aggiungere', 'correggere', 'migliorare', 'riscrivere', 'cancellare', 'rimuovere', 'togliere', 'sostituire', 'mettere', 'fare', 'creare', //
  'scrivere', 'ordinare', 'organizzare', 'spostare', 'rinominare', 'accorciare', 'disegnare', 'trasformare', 'convertire', 'cambiare', //
  'modificare', 'inserire', 'sottolineare', 'evidenziare', 'formattare',
};

/// What a German clause that ends in an infinitive asks about instead of asking for.
const _asking = {
  'wie', 'was', 'warum', 'wieso', 'weshalb', 'wann', 'wo', 'wer', 'welche', 'welcher', 'welches', 'muss', 'soll', 'sollte', 'darf', 'kann', 'ist', 'sind', //
  'erklare', 'erklaren', 'erklaer', 'erklaeren', 'sag', 'sagen', 'zeig', 'zeigen', 'how', 'comment', 'como', 'come', 'explain', 'explique', 'expliquer',
};

bool _asks(({List<String> words, bool question}) clause) {
  var words = clause.words;
  final whole = words.join(' ');
  final polite = _polite.hasMatch(whole);
  var requested = false;
  for (var again = true; again;) {
    again = false;
    for (final b in _before) {
      final n = ' '.allMatches(b).length + 1;
      if (words.length > n && words.take(n).join(' ') == b) {
        words = words.sublist(n);
        again = true;
        requested = requested || n > 1 || _askingPolitely.contains(b);
        break;
      }
    }
  }
  var verb = words.first;
  final next = words.length > 1 ? words[1] : '';
  // ("correct me if I am wrong", "change of basis", "make sense of this", "expand on that", "move on", "put simply", "sort of")
  if (next == 'of' || next == 'sense' || next == 'simply' || next == 'differently' || next == 'me' && verb == 'correct' || next == 'on' && (verb == 'expand' || verb == 'move')) return false;
  if (_verbs.contains(verb)) return true;
  if (_couldBe.hasMatch(whole)) return true;
  if (!clause.question || requested) {
    final asked = words.join(' ');
    if (_phrases.any((p) => p.hasMatch(asked))) return true;
    if (_naming.hasMatch(asked) || _onText.contains(verb) && _inPlace.hasMatch(asked)) return true;
  }
  // ("remind me to ..."; "remind me what it was" is a question)
  if (verb == 'remind' && next == 'me' && words.length > 2 && const {'to', 'about'}.contains(words[2])) return true;
  if (_withObject.contains(verb) && _objects.contains(next)) return true;
  // ("añádelo", "correggilo", "hazlo", "ajoute-le")
  final stem = verb.replaceFirst(RegExp(r'(?:melo|selo|los|las|lo|la|li)$'), '');
  if (stem != verb && (_verbs.contains(stem) || const {'haz', 'pon', 'fal', 'met'}.contains(stem))) return true;
  if ((requested || polite) && (_infinitives.contains(verb) || _withObject.contains(verb))) return true;
  // ("Corriger les fautes": French, Spanish and Italian give an order with the infinitive too. A German one ends in n, and is below)
  if (!clause.question && !verb.endsWith('n') && _infinitives.contains(verb) && _objects.contains(next)) return true;
  // German puts the verb last: "die Überschriften fett machen", "kannst du das korrigieren?"
  if (_infinitives.contains(words.last) && !words.any(_asking.contains)) {
    if (requested || polite) return true;
    if (!clause.question && _objects.contains(words.first)) return true;
  }
  return false;
}
