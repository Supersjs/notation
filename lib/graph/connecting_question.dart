import 'concept_model.dart';

/// Whether a question asks how things are connected, what tells them apart or what has to be known first, in the five languages of the
/// app. When in doubt it says no: the answer to any other question is found as it always was.
bool asksHowConnected(String question) {
  // (in lower case, without accents, punctuation and apostrophes, see [conceptWords])
  final said = conceptWords(question).join(' ');
  return _connecting.any((p) => p.hasMatch(said));
}

final _connecting = [
  // English
  r'\bhow (?:is|are|does|do|can|would)\b.*\b(?:relates?|related|connects?|connected|linked)\b',
  r'\bwhy (?:is|are|does|do)\b.*\b(?:relates?|related|connected|linked)\b',
  r'\b(?:relation|relationship|connection|link|difference|differences) between\b',
  r'^compare\b|\b(?:can|could) you compare\b|\bcomparison (?:of|between)\b|\bhow (?:does|do)\b.*\bcompare (?:to|with)\b',
  r'\bwhat (?:do|should|must) (?:i|you|we) (?:need to )?(?:know|understand|learn) (?:first|before)\b',
  r'\bprerequisites?\b|\bwhat is needed (?:first|before|to understand)\b',
  // German
  r'\bwie (?:hangt|hangen|ist|sind|steht|stehen)\b.*\b(?:zusammen|verbunden|verknupft|beziehung)\b',
  r'\b(?:warum|wieso)\b.*\b(?:zusammen|verbunden|verknupft)\b',
  r'\b(?:zusammenhang|beziehung|verbindung|unterschiede?) zwischen\b|\bwas hat\b.*\bzu tun\b',
  r'^vergleiche?\b|\bim vergleich zu\b',
  r'\bwas (?:muss|sollte) (?:ich|man)\b.*\b(?:zuerst|vorher|davor|bevor)\b|\bvoraussetzung(?:en)? (?:fur|von)\b',
  // French
  r'\b(?:lien|liens|rapport|relation|relations|difference|differences) entre\b',
  r'\b(?:comment|pourquoi)\b.*\b(?:lie|liee|lies|liees|relie|reliee|relies|reliees)\b',
  r'^(?:compare|comparer|comparez)\b',
  r'\b(?:faut il|dois je) (?:savoir|connaitre|comprendre) (?:avant|dabord)\b|\bprerequis\b',
  // Spanish
  r'\b(?:relacion|diferencia|diferencias|conexion|vinculo) (?:hay )?entre\b',
  r'\bcomo se relacionan?\b|\b(?:como|por que)\b.*\brelacionad[oa]s?\b',
  r'^(?:compara|comparar)\b',
  r'\bque (?:necesito|debo|tengo que|hay que) (?:saber|entender|aprender) (?:antes|primero)\b|\bprerrequisitos\b|\brequisitos previos\b',
  // Italian
  r'\b(?:relazione|differenza|differenze|collegamento|legame|rapporto) (?:ce )?(?:tra|fra)\b',
  r'\b(?:come|perche)\b.*\b(?:collegat[oaie]|legat[oaie]|correlat[oaie])\b',
  r'^(?:confronta|confrontare|paragona)\b',
  r'\bcosa (?:devo|bisogna) (?:sapere|capire|conoscere) prima\b|\bprerequisiti\b',
].map(RegExp.new).toList();
