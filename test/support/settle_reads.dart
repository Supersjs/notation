import 'package:flutter_test/flutter_test.dart';

/// Settles a screen that reads the database, for as long as a slow machine may need (at most 300 rounds; the pumpAndSettle at the end then
/// says that it does not). The answers come in real time and are taken in the test's fake time, so both have to go on by turns: with
/// pumpAndSettle alone a read that is not back yet never comes, and what turns while it loads never stops.
Future<void> settleReads(WidgetTester tester, {Duration wait = const Duration(milliseconds: 20)}) async {
  for (var i = 0, still = 0; i < 300 && still < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(wait));
    await tester.pump(const Duration(milliseconds: 100));
    still = tester.binding.hasScheduledFrame ? 0 : still + 1;
  }
  await tester.pumpAndSettle();
}
