import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ink/apple_pencil.dart';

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
}
