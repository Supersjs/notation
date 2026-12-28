import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/screens/speak_answer.dart';

import 'support/oral_fakes.dart';

void main() {
  Future<TextEditingController> open(WidgetTester tester, {required FakeSpeech speech, required FakeMic mic}) async {
    final field = TextEditingController(text: 'First.');
    addTearDown(field.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SpeakButton(field: field, speech: speech, mic: () => mic))));
    await tester.tap(find.byKey(const ValueKey('speak-answer')));
    await tester.pumpAndSettle();
    return field;
  }

  Future<void> record(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('speech-record')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('speech-stop')));
    await tester.pumpAndSettle();
  }

  testWidgets('what is said goes behind what was typed, to be corrected', (tester) async {
    final field = await open(tester, speech: FakeSpeech('said aloud'), mic: FakeMic(seconds: 2));
    await record(tester);
    await tester.tap(find.byKey(const ValueKey('speech-use')));
    await tester.pumpAndSettle();
    expect(field.text, 'First. said aloud');
  });

  testWidgets('a recording too short to hold anything says so and can be made again', (tester) async {
    await open(tester, speech: FakeSpeech('never asked'), mic: FakeMic(seconds: 0.2));
    await record(tester);
    expect(find.text('Nothing was heard. Say it again, or type instead.'), findsOneWidget);
    expect(find.byKey(const ValueKey('speech-record')), findsOneWidget);
  });

  testWidgets('a microphone that may not be used says so', (tester) async {
    await open(tester, speech: FakeSpeech(''), mic: FakeMic(refused: StateError('The microphone may not be used. Allow it in the settings of the device.')));
    await tester.tap(find.byKey(const ValueKey('speech-record')));
    await tester.pumpAndSettle();
    expect(find.textContaining('may not be used'), findsOneWidget);
  });

  testWidgets('leaving while it records ends the recording', (tester) async {
    final mic = FakeMic(seconds: 2);
    await open(tester, speech: FakeSpeech('x'), mic: mic);
    await tester.tap(find.byKey(const ValueKey('speech-record')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(mic.disposed, true);
  });
}
