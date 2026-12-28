import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Which hardware gesture an Apple Pencil reported.
enum ApplePencilEventKind { doubleTap, squeeze }

/// The system-configured preferred action associated with an Apple Pencil gesture.
enum ApplePencilAction {
  switchEraser,
  switchPrevious,
  showColorPalette,
  showInkAttributes,
  ignore,
  defaultAction,
}

/// One hardware gesture event received from `UIPencilInteraction` on iOS.
@immutable
class ApplePencilEvent {
  final ApplePencilEventKind kind;
  final ApplePencilAction action;

  const ApplePencilEvent({required this.kind, required this.action});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ApplePencilEvent && other.kind == kind && other.action == action;

  @override
  int get hashCode => Object.hash(kind, action);

  @override
  String toString() => 'ApplePencilEvent(kind: $kind, action: $action)';
}

/// Bridge to the native `UIPencilInteraction` handler on iOS (`ios/Runner/PencilInteraction.swift`).
///
/// Off iOS (and on web), [install] is a safe no-op and [events] stays silent.
class ApplePencil {
  static const String channelName = 'notation/pencil';

  static MethodChannel _channel = const MethodChannel(channelName);
  // Lives for the app lifetime; closed by [reset] in tests.
  // ignore: close_sinks
  static StreamController<ApplePencilEvent>? _controller;
  static bool _installed = false;

  /// The channel used for receiving Pencil gesture callbacks.
  static MethodChannel get channel => _channel;

  /// Replaces the channel (for tests).
  @visibleForTesting
  static set channel(MethodChannel value) {
    if (_installed) _channel.setMethodCallHandler(null);
    _channel = value;
    if (_installed) _channel.setMethodCallHandler(_handleCall);
  }

  /// Broadcast stream of Apple Pencil double-tap and squeeze events.
  static Stream<ApplePencilEvent> get events =>
      (_controller ??= StreamController<ApplePencilEvent>.broadcast()).stream;

  /// Maps the raw action string from `PencilInteraction.swift` to [ApplePencilAction].
  static ApplePencilAction parseAction(String? raw) => switch (raw) {
        'switchEraser' => ApplePencilAction.switchEraser,
        'switchPrevious' => ApplePencilAction.switchPrevious,
        'showColorPalette' => ApplePencilAction.showColorPalette,
        'showInkAttributes' => ApplePencilAction.showInkAttributes,
        'ignore' => ApplePencilAction.ignore,
        _ => ApplePencilAction.defaultAction,
      };

  /// Installs the method-call handler once on iOS. Safe to call repeatedly and on other platforms.
  static void install() {
    if (_installed || kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    _installed = true;
    _channel.setMethodCallHandler(_handleCall);
  }

  static Future<dynamic> _handleCall(MethodCall call) async {
    final kind = switch (call.method) {
      'doubleTap' => ApplePencilEventKind.doubleTap,
      'squeeze' => ApplePencilEventKind.squeeze,
      _ => null,
    };
    if (kind == null) return null;
    final args = call.arguments;
    final rawAction = args is Map ? args['action'] as String? : null;
    dispatch(ApplePencilEvent(kind: kind, action: parseAction(rawAction)));
    return null;
  }

  /// Emits a synthetic [event] to active listeners (for tests).
  @visibleForTesting
  static void dispatch(ApplePencilEvent event) {
    final controller = _controller;
    if (controller == null || controller.isClosed) return;
    controller.add(event);
  }

  /// Clears installation state, listeners, and any overridden channel (for tests).
  @visibleForTesting
  static void reset() {
    if (_installed) _channel.setMethodCallHandler(null);
    _installed = false;
    _channel = const MethodChannel(channelName);
    final controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) {
      unawaited(controller.close());
    }
  }
}
