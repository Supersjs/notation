# Fast ink on iOS (test): comparing on the iPad

A test of a lower-latency way to draw the line while you write on iPadOS. Off by default. It only changes how the line is shown **while the Apple Pencil is down**; the saved line is exactly the same.

How it works, in short: a see-through native Metal overlay (`FastInkMetalView` backed by `CAMetalLayer`, using an inline capsule SDF shader) sits above the Flutter view. `NotationWindow.sendEvent(_:)` passes every raw `UIEvent` to `FastInkOverlay.watch(_:in:)` first and then to `super.sendEvent(_:)` (nothing is consumed), so Flutter receives every touch unchanged. It collects `coalescedTouches` into committed points and renders `predictedTouches` ephemerally during moves (discarded on every move and omitted at lift/cancel). When a line of the plain round pen begins, Flutter sends colour, width, and pressure/tilt settings over `notation/fastink`, and does not paint that wet line itself. After pen-up, once Flutter has drawn the frame with the finished line, it calls `end`, and the overlay clears and hides (`isHidden = true`) three screen refreshes later. A line begun before that does not clear the one before it. On cancel/drop or app backgrounding, the overlay clears and hides immediately without submitting Metal command buffers while inactive.

Also included on iOS:
- **120 Hz ProMotion `InkPredictor`**: `InkPredictor` derives the display frame duration from `View.of(context).display.refreshRate` (clamped to `30..240 Hz`, fallback `60 Hz`) so 120 Hz iPads do not over-predict 2×.
- **Apple Pencil hardware gestures** (`PencilInteraction.swift` / `lib/ink/apple_pencil.dart`): `UIPencilInteraction` forwards double-tap (Pencil 2 / Pro, iOS 16+) and squeeze (Pencil Pro, iOS 17.5+) over `notation/pencil`.
- **Zoom writing box guard**: synthetic events dispatched from `_ZoomStrip` set `ZoomBoxController.sending = true` so `FastInk` bypasses them.

## Switch it on

Settings → Stylus → "Fast ink on iOS (test)". Turn "Predict ink" off while testing this (the Metal layer uses iOS `predictedTouches`), and compare against "Predict ink" on with fast ink off.

The first line after switching on is still drawn by Flutter (the availability check and Metal shader compilation happen then); the second line onward is rendered by Metal.

## Physical-iPad checklist

Use the plain round pen, black first, in a normal note page. Compare each item with the setting off, then on.

1. **Slow writing**: small letters, slow strokes. Does the line stay under the Pencil tip? Any gap, jitter, or flicker?
2. **Fast writing and quick scribbles**: compare lag against Flutter-only mode (especially on a 120 Hz ProMotion iPad). Does `predictedTouches` overshoot at tight turns or disappear cleanly at lift?
3. **Colour**: write with black, then a light colour, then a dark blue. At pen-up the colour must match with no flash or darker double-draw.
4. **Width, pressure, and tilt**: write lightly, firmly, and tilted flat (checking `altitudeAngle` mapping). Test changing "Response" (pressure curve) and "Tilt thickens". Note any jump in width at pen-up.
5. **No jump at pen-up**: watch the end of the stroke closely during the handoff from Metal to Flutter.
6. **Zoom and scrolling**: zoomed in (200%+), zoomed out, after scrolling, and on pages other than page 1.
7. **Palm rejection**: rest your palm on the screen while writing. Only Apple Pencil draws; scrolling/pinching behaves as before.
8. **Fast successive strokes**: dotting i's, crossing t's, rapid tapping. No missing stroke, no stale line left on screen.
9. **Bypassed tools**: highlighter, textured brushes, ruler/guides, symmetry, stabiliser, shapes, tape, eraser, and zoom writing box all stay on the Flutter path.
10. **Rotation and Split View / Stage Manager**: rotate the iPad and resize the window (also mid-stroke if possible). Overlay resizes cleanly (`drawableSize` + `contentsScale`) with no stretched ink or stale buffer.
11. **Backgrounding mid-stroke**: swipe up to home / switch apps while touching or right after lifting. No stuck line on return and no GPU background execution error in Xcode console.
12. **Apple Pencil 2 double-tap**: in Draw mode, verify double-tap honours Settings → Apple Pencil (`switchEraser`, `switchPrevious`, `showColorPalette`, `showInkAttributes`, `ignore`). Confirm it ignores gestures outside Draw mode and does not double-fire on iOS 17.5+.
13. **Apple Pencil Pro squeeze**: on iOS 17.5+ with Pencil Pro, verify squeeze fires once on `.ended` and performs the configured action without duplicate triggers.
14. **ProMotion 120 Hz prediction**: with "Fast ink" **off** and "Predict ink" **on**, confirm predicted tail length feels balanced at 120 Hz (not 2× too long).

## What to report

Xcode build warnings/errors (if any), latency impression (better, same, worse) for items 1–2, any visual jump at items 3–5, rotation/backgrounding behavior (items 10–11), and Pencil 2/Pro gesture results (items 12–13).
