import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

/// The way to the native low-latency ink layer on Android (`FastInk.kt`) and iOS (`FastInk.swift`): while a line of the plain pen is
/// being written, the native side draws it straight onto the screen from the pen events it sees, and Flutter does not paint it. Nothing
/// here is ever part of a saved line; the line is made by the editor exactly as without it.
///
/// Native sees the pen events itself (it only watches them, Flutter gets every one), so positions are not sent: a line begins with
/// how it looks (colour, width in screen pixels, how pressure changes the width), and ends once Flutter has painted the finished line.
class FastInk {
  /// The channel; tests put a fake one here.
  static MethodChannel channel = const MethodChannel('notation/fastink');

  static bool? _available;
  static Future<bool>? _asking;

  /// Whether the native layer works on this device (Android 10+ with OpenGL, or iOS with Metal): null while that is not known yet. It
  /// is asked once, the first time [check] is called.
  static bool? get available => _available;

  /// Asks the native side (once) and keeps the answer. Any failure counts as "not available".
  static Future<bool> check() {
    final known = _available;
    if (known != null) return Future.value(known);
    return _asking ??= () async {
      try {
        _available = (await channel.invokeMethod<bool>('available')) ?? false;
      } catch (_) {
        _available = false;
      }
      return _available!;
    }();
  }

  /// Forgets the answer (for tests).
  static void reset() {
    _available = null;
    _asking = null;
    rastered = _rastered;
  }

  static int _line = 0;

  /// The number of the line begun last: `end` says with it which line is over, as the next one may have begun by then.
  static int get line => _line;

  /// Completes once the raster thread is through with the frames built so far; tests put their own here (a test has no raster thread).
  static Future<void> Function() rastered = _rastered;

  /// The raster thread takes its work in order, so a picture asked for now is made after the frame just built. Twice, because a frame
  /// that waited behind another one is put in the queue again only when that one is done. Never waits for long (an app put away draws
  /// nothing).
  static Future<void> _rastered() async {
    Future<void> once() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder);
      final picture = recorder.endRecording();
      try {
        (await picture.toImage(1, 1)).dispose();
      } finally {
        picture.dispose();
      }
    }

    try {
      await once().then((_) => once()).timeout(const Duration(milliseconds: 500));
    } catch (_) {}
  }

  /// A line begins: [color], the [width] it has in the page, [scale] (screen units per page unit) and [pixelRatio] (pixels per
  /// screen unit) turn the width into pixels; [sensitivity], [curve] and [tilt] are the pen's pressure settings (see `StylusSettings`
  /// and `pressureFactor`; a [sensitivity] of 0 gives one width all along). Completes with whether native draws the line: when it does
  /// not (or the call fails) the caller shows the line itself.
  static Future<bool> begin({required Color color, required double width, required double scale, required double pixelRatio, required double sensitivity, required double curve, required double tilt}) async {
    final line = ++_line;
    try {
      final ok = await channel.invokeMethod<bool>('begin', {
        'line': line,
        'color': color.toARGB32(),
        'width': width,
        'scale': scale,
        'pixelRatio': pixelRatio,
        'sensitivity': sensitivity,
        'curve': curve,
        'tilt': tilt,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// The line with the number [line] is over and the frame with what it became is built: once that frame is drawn too, native is told,
  /// which takes its drawing away when the frame has had time to reach the screen.
  static Future<void> end(int line) async {
    await rastered();
    try {
      await channel.invokeMethod<void>('end', {'line': line});
    } catch (_) {}
  }

  /// The line was dropped or cancelled before it finished: native takes its drawing away immediately.
  static Future<void> cancel() async {
    try {
      await channel.invokeMethod<void>('cancel');
    } catch (_) {}
  }
}
