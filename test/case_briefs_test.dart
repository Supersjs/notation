import 'package:flutter_test/flutter_test.dart';
import 'package:notes/review/case_briefs.dart';
import 'package:notes/review/study_material.dart';
import 'package:notes/templates/template_documents.dart';

void main() {
  test('the template is a brief, one part of a plan under the case’s name', () {
    final empty = caseBriefText(DateTime(2026));
    final headings = briefHeadings(empty)!;
    expect(headings.rule, 'Rule');
    expect(headings.holding, 'Holding');
    final text = empty.replaceAll('## Facts\n', '## Facts\n\nA snail was found in a bottle of ginger beer bought for a friend, who then fell ill and sued the maker of the drink.\n');
    final units = unitsFromText('n', text, lead: 'Donoghue v Stevenson');
    expect([for (final u in units) u.title], ['Donoghue v Stevenson']);
  });

  test('the outline embeds rule and holding under the topics, cases without one last', () {
    final outline = briefOutline(const [
      (id: 'b', title: 'Zed v Why', topic: '', rule: 'Rule', holding: 'Holding'),
      (id: 'a', title: 'Donoghue [v] Stevenson', topic: 'Negligence', rule: 'Regel', holding: 'Entscheidung'),
    ], title: 'Outline', noTopic: 'No topic');
    expect(outline, contains('## Negligence\n\n### Donoghue  v  Stevenson\n\n![[note:a#Regel|Donoghue  v  Stevenson]]'));
    expect(outline.indexOf('## Negligence'), lessThan(outline.indexOf('## No topic')));
  });
}
