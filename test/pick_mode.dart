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
    final item = find.byKey(ValueKey('mode-item-$mode'));
    // (a slow device is still opening the menu after the wait: a tap before the item is in its place goes beside it)
    for (var i = 0; i < 50 && item.hitTestable().evaluate().isEmpty; i++) {
      await wait();
    }
    await tester.tap(item);
  }
  if (settle != null) await settle();
}
