import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/review/ai_role.dart';
import 'package:notes/review/essay_look.dart';
import 'package:notes/review/quotes.dart';
import 'package:notes/screens/essay_look_box.dart';

const _quote = Quote(noteId: 'r', marks: [QuoteMark(page: 30, rect: Rect.zero, color: 0x66FFFF00)], text: 'not everyone could follow', pageLabel: '31', anchor: 'a', fileName: 'Kant.pdf');
const _draft = '# Is lying ever permitted?\n\nMost people would lie to save a friend.\n';

void main() {
  test('the model is given the draft and the passages; an outline is asked for only where drafts come first', () {
    final asked = essayLookPrompt(_draft, const [_quote], role: AiRole.youFirst, names: const {0xFFFF00: 'Claim'});
    expect(asked.user, contains('1. [Claim; not used yet; Kant.pdf, p. 31] not everyone could follow'));
    expect('${asked.system}\n${asked.user}', isNot(contains('PROPOSED OUTLINE')));
    final drafts = essayLookPrompt(_draft, const [_quote], role: AiRole.draftFirst);
    expect('${drafts.system}\n${drafts.user}', contains('PROPOSED OUTLINE'));
  });

  test('a made-up quote is left out, and an outline is shown only where drafts come first', () {
    const answer = 'Kant says “lying is never allowed at all”. Your draft says “would lie to save a friend”.\nPROPOSED OUTLINE\n## The test\n- the rule';
    final look = essayLookAnswer(answer, const [_draft, 'not everyone could follow'], role: AiRole.youFirst, leftOut: '[left out]');
    expect(look.look, 'Kant says [left out]. Your draft says “would lie to save a friend”.');
    expect(look.proposal, isNull);
    expect(essayLookAnswer(answer, const [_draft], role: AiRole.draftFirst, leftOut: '[left out]').proposal, '## The test\n- the rule');
  });

  testWidgets('a proposal goes into the note only when it is accepted, at 320 px with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final accepted = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(320, 700), textScaler: TextScaler.linear(1.6)),
        child: Scaffold(body: SingleChildScrollView(child: EssayLookBox(look: (_) async => (look: 'One claim has no source.', proposal: '## The test'), onAccept: accepted.add))),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('essay-look')));
    await tester.pumpAndSettle();
    expect(accepted, isEmpty);
    await tester.ensureVisible(find.byKey(const ValueKey('essay-accept')));
    await tester.tap(find.byKey(const ValueKey('essay-accept')));
    await tester.pumpAndSettle();
    expect(accepted, ['## The test']);
    expect(tester.takeException(), isNull);
  });
}
