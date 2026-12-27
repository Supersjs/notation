import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

/// A touch whose contact is this wide (the radius of its ellipse, in logical pixels, as the screen reports it; 0 when it cannot tell) is
/// a resting palm or the flat of a hand, not a fingertip: it does not write, and it is no finger of a two-finger gesture.
const palmRadius = 50.0;

/// The radius of the contact of [e]. Android has no radius to give: Flutter passes on `MotionEvent.getToolMajor`, which is the whole
/// width of the finger, under the name of a radius.
double contactRadius(PointerEvent e) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android ? e.radiusMajor / 2 : e.radiusMajor;

/// Tells palms from fingers by the size of their contact (a pen and a mouse never are one).
///
/// What a touch is, is decided once, as it comes down. A finger flattens while it moves: judged again at every event it became a palm
/// in the middle of its line, which then neither went on nor let go of the page (0.3.0 on phones: no drawing and no scrolling).
class PalmFilter {
  final Set<int> _palms = {};

  /// Whether [e] belongs to a palm. Only where a pen is used ([penUsed]) is there a hand resting beside it; without one the finger is all
  /// there is to write with, and no size a screen reports (they differ a lot between devices) may take that away.
  bool isPalm(PointerEvent e, {required bool penUsed}) {
    if (e.kind != PointerDeviceKind.touch) return false;
    if (e is PointerDownEvent) {
      if (penUsed && contactRadius(e) > palmRadius) {
        _palms.add(e.pointer);
      } else {
        _palms.remove(e.pointer);
      }
    }
    return _palms.contains(e.pointer);
  }

  /// The touch [pointer] is over.
  void forget(int pointer) => _palms.remove(pointer);
}
