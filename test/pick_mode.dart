import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Changes the editor's mode as a person does: the segment named [label] on a wide screen, the item of the mode menu on a phone.
/// [settle] is what waits for the screen; the integration tests give their own, as the real app may never stop drawing.
Future<void> pickMode(WidgetTester tester, String label, {Future<void> Function()? settle}) async {
  final wait = settle ?? () async => await tester.pumpAndSettle();
  final menu = find.byKey(const ValueKey('mode-menu'));
  if (menu.evaluate().isEmpty) {
    await tester.ensureVisible(find.text(label));
    await wait();
    await tester.tap(find.text(label));
  } else {
    await tester.tap(menu);
    await wait();
    final mode = const {'Select': 'selectText', 'Draw': 'draw', 'Document': 'document'}[label]!;
    await tester.tap(find.byKey(ValueKey('mode-item-$mode')));
  }
  if (settle != null) await settle();
}
