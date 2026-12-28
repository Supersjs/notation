import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/ink/apple_pencil.dart';
import 'package:notes/screens/fixed_page_note_editor.dart';
import 'package:notes/style/stylus_settings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(ApplePencil.reset);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    ApplePencil.reset();
  });

  Future<void> sendPlatformCall(String method, Object? arguments) async {
    const codec = StandardMethodCodec();
    final bytes = codec.encodeMethodCall(MethodCall(method, arguments));
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      ApplePencil.channel.name,
      bytes,
      (_) {},
    );
  }

  test('parseAction maps known actions and falls back to defaultAction', () {
    expect(ApplePencil.parseAction('switchEraser'), ApplePencilAction.switchEraser);
    expect(ApplePencil.parseAction('switchPrevious'), ApplePencilAction.switchPrevious);
    expect(ApplePencil.parseAction('showColorPalette'), ApplePencilAction.showColorPalette);
    expect(ApplePencil.parseAction('showInkAttributes'), ApplePencilAction.showInkAttributes);
    expect(ApplePencil.parseAction('ignore'), ApplePencilAction.ignore);
    expect(ApplePencil.parseAction('default'), ApplePencilAction.defaultAction);
    expect(ApplePencil.parseAction('someFutureAction'), ApplePencilAction.defaultAction);
    expect(ApplePencil.parseAction(null), ApplePencilAction.defaultAction);
  });

  test('install is a no-op off iOS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final received = <ApplePencilEvent>[];
    final sub = ApplePencil.events.listen(received.add);
    addTearDown(sub.cancel);

    ApplePencil.install();
    await sendPlatformCall('doubleTap', {'action': 'switchEraser'});
    expect(received, isEmpty);
  });

  test('install on iOS parses doubleTap, squeeze, and unknown actions over notation/pencil', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final received = <ApplePencilEvent>[];
    final sub = ApplePencil.events.listen(received.add);
    addTearDown(sub.cancel);

    ApplePencil.install();
    ApplePencil.install(); // idempotent

    await sendPlatformCall('doubleTap', {'action': 'switchEraser'});
    await sendPlatformCall('squeeze', {'action': 'showColorPalette'});
    await sendPlatformCall('doubleTap', {'action': 'unknownFutureValue'});
    await sendPlatformCall('squeeze', null);
    await sendPlatformCall('ignoredMethod', {'action': 'switchEraser'});

    expect(received, [
      const ApplePencilEvent(kind: ApplePencilEventKind.doubleTap, action: ApplePencilAction.switchEraser),
      const ApplePencilEvent(kind: ApplePencilEventKind.squeeze, action: ApplePencilAction.showColorPalette),
      const ApplePencilEvent(kind: ApplePencilEventKind.doubleTap, action: ApplePencilAction.defaultAction),
      const ApplePencilEvent(kind: ApplePencilEventKind.squeeze, action: ApplePencilAction.defaultAction),
    ]);
  });

  test('dispatch emits synthetic events to broadcast listeners', () async {
    final first = <ApplePencilEvent>[];
    final second = <ApplePencilEvent>[];
    final sub1 = ApplePencil.events.listen(first.add);
    final sub2 = ApplePencil.events.listen(second.add);
    addTearDown(() async {
      await sub1.cancel();
      await sub2.cancel();
    });

    const event = ApplePencilEvent(
      kind: ApplePencilEventKind.squeeze,
      action: ApplePencilAction.showInkAttributes,
    );
    ApplePencil.dispatch(event);
    await Future<void>.delayed(Duration.zero);

    expect(first, [event]);
    expect(second, [event]);
  });

  group('editor guards', () {
    setUpAll(AppDatabase.initFfi);

    Future<(NoteRepository, String)> createNote(WidgetTester tester) async {
      late NoteRepository repo;
      late String id;
      await tester.runAsync(() async {
        repo = NoteRepository(await AppDatabase.open(path: inMemoryDatabasePath));
        id = await repo.createNote();
      });
      return (repo, id);
    }

    Future<void> enterDrawMode(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Draw'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Draw'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 10));
    }

    testWidgets('ignores events when paneActive is false, TickerMode is disabled, or route is not current', (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final (repo, id) = await createNote(tester);
      var paneActive = false;
      var tickerEnabled = true;
      final fired = <int>[];
      late StateSetter updateHost;
      final navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(MaterialApp(
        navigatorKey: navKey,
        home: StatefulBuilder(
          builder: (context, setState) {
            updateHost = setState;
            return TickerMode(
              enabled: tickerEnabled,
              child: FixedPageNoteEditor(
                key: ValueKey(id),
                noteId: id,
                repository: repo,
                stylus: StylusSettings.inMemory(barrel: BarrelAction.trigger1),
                paneActive: () => paneActive,
                onTrigger: fired.add,
              ),
            );
          },
        ),
      ));
      await enterDrawMode(tester);

      const tap = ApplePencilEvent(
        kind: ApplePencilEventKind.doubleTap,
        action: ApplePencilAction.switchEraser,
      );

      // 1. Inactive pane in split view.
      ApplePencil.dispatch(tap);
      await tester.pump();
      expect(fired, isEmpty);

      // 2. Active pane but TickerMode disabled.
      updateHost(() {
        paneActive = true;
        tickerEnabled = false;
      });
      await tester.pump();
      ApplePencil.dispatch(tap);
      await tester.pump();
      expect(fired, isEmpty);

      // 3. TickerMode enabled but covered by another route.
      updateHost(() => tickerEnabled = true);
      await tester.pump();
      navKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Cover'))));
      await tester.pumpAndSettle();
      ApplePencil.dispatch(tap);
      await tester.pump();
      expect(fired, isEmpty);

      // 4. Active pane, tickers enabled, and current route.
      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      ApplePencil.dispatch(tap);
      await tester.pump();
      expect(fired, [1]);
    });
  });
}
