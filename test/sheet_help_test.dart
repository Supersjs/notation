import 'package:flutter_test/flutter_test.dart';
import 'package:notes/screens/problem_help.dart';

void main() {
  test('the three parts of the help are told apart, whatever marks the model puts round their words', () {
    final help = parseSheetHelp('**HINT:** look at the trace.\nStep: write out the sum.\nSOLUTION:\nThe trace is linear.\nSo is this.')!;
    expect(help.hint, 'look at the trace.');
    expect(help.step, 'write out the sum.');
    expect(help.solution, 'The trace is linear.\nSo is this.');
    expect(parseSheetHelp('I would rather not.'), isNull);
    expect(parseSheetHelp('HINT: a hint and nothing else'), isNull);
  });
}
