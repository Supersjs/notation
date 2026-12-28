import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:notes/widgets/save_state_label.dart';

void main() {
  testWidgets('saved state uses check_circle instead of cloud_done', (tester) async {
    final state = ValueNotifier(NoteSaveState.saved);
    addTearDown(state.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SaveStateLabel(state: state, compact: true),
        ),
      ),
    );

    expect(find.byIcon(Symbols.check_circle), findsOneWidget);
    expect(find.byIcon(Symbols.cloud_done), findsNothing);
  });

  testWidgets('failed state calls onRetry when tapped', (tester) async {
    final state = ValueNotifier(NoteSaveState.failed);
    addTearDown(state.dispose);
    var retried = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SaveStateLabel(state: state, onRetry: () => retried++),
        ),
      ),
    );

    expect(find.text('Not saved'), findsOneWidget);
    final semantics = tester.getSemantics(find.byKey(const ValueKey('save-state')));
    expect(semantics.label, 'Not saved. Tap to try again.');

    await tester.tap(find.byKey(const ValueKey('save-state')));
    await tester.pump();
    expect(retried, 1);
  });
}
