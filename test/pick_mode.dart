import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Changes the editor's mode as a person does: the segment named [label] on a wide screen, the item of the mode menu on a phone.
Future<void> pickMode(WidgetTester tester, String label) async {
  final menu = find.byKey(const ValueKey('mode-menu'));
  if (menu.evaluate().isEmpty) {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
  } else {
    await tester.tap(menu);
    await tester.pumpAndSettle();
    final mode = const {'Select': 'selectText', 'Draw': 'draw', 'Document': 'document'}[label]!;
    await tester.tap(find.byKey(ValueKey('mode-item-$mode')));
  }
}
