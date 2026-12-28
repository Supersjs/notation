/// How a case brief is known: by its headings of rule and holding.
library;

/// The headings of rule and holding as the template writes them in each language: a brief is known by having both.
const _ruleWords = {'rule', 'regel', 'règle', 'regla', 'regola'};
const _holdingWords = {'holding', 'entscheidung', 'solution', 'fallo', 'dispositivo'};

/// The headings of the rule and the holding of [text], as they are written there; null when it is not a case brief.
({String rule, String holding})? briefHeadings(String text) {
  String? rule, holding;
  for (final m in RegExp(r'^#{1,6}[ \t]+(.+?)[ \t]*$', multiLine: true).allMatches(text)) {
    final words = m[1]!.toLowerCase();
    if (_ruleWords.contains(words)) rule ??= m[1];
    if (_holdingWords.contains(words)) holding ??= m[1];
  }
  return rule == null || holding == null ? null : (rule: rule, holding: holding);
}
