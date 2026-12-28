/// The look over an essay draft: what the model is given, and what of its answer is shown. It never writes a quote itself: what it puts
/// in quotation marks must stand in the draft or in a highlighted passage, else it is left out.
library;

import '../ai/ai_prompt.dart';
import '../ai/ai_texts.dart';
import 'ai_role.dart';
import 'quotes.dart';

const _proposal = 'PROPOSED OUTLINE';

/// The request for a look over [draft] with [quotes]; [names] are what the colours mean. Passages are numbered in their order, and as
/// many are given as fit in [room] characters.
AiPrompt essayLookPrompt(String draft, List<Quote> quotes, {required AiRole role, Map<int, String> names = const {}, int room = 24000}) {
  final essay = withoutQuoteLinks(draft).trim();
  final plain = plainQuote(essay);
  final list = StringBuffer();
  for (final (i, q) in quotes.where((q) => q.text.isNotEmpty).indexed) {
    final about = [?names[q.color], isUsed(q, plain) ? 'used' : 'not used yet', '${q.fileName}, p. ${q.pageLabel}'].join('; ');
    final line = '${i + 1}. [$about] ${q.text}\n';
    if (essay.length + list.length + line.length > room) break;
    list.write(line);
  }
  final form = [AiTexts.essayLookFormat.fill(const {}), if (role == AiRole.draftFirst) AiTexts.essayProposalFormat.fill(const {})].join('\n');
  return AiTask.essayLook.template.fill({'essay': essay, 'quotes': list.toString().trimRight()}, format: form, exact: true);
}

/// What the model [answer]ed, as it is shown: the look itself and, only when the course has [role] drafts first, the outline it proposes.
/// [sources] are the draft, the passages and the pages they are from; a quoted passage that is in none of them is replaced by [leftOut].
({String look, String? proposal}) essayLookAnswer(String answer, List<String> sources, {required AiRole role, required String leftOut}) {
  final at = RegExp('^[#* ]*$_proposal[*: ]*\$', multiLine: true, caseSensitive: false).firstMatch(answer);
  String checked(String s) => withoutInventedQuotes(s.trim(), sources, leftOut: leftOut);
  final look = checked(at == null ? answer : answer.substring(0, at.start));
  final proposal = at == null || role != AiRole.draftFirst ? null : checked(answer.substring(at.end));
  return (look: look, proposal: proposal == null || proposal.isEmpty ? null : proposal);
}
