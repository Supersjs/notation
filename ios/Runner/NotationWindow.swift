import UIKit

/// Window subclass that lets `FastInkOverlay` observe raw Apple Pencil touch events before Flutter receives them,
/// without consuming, delaying, or altering any event.
final class NotationWindow: UIWindow {
  weak var fastInk: FastInkOverlay?

  override func sendEvent(_ event: UIEvent) {
    fastInk?.watch(event, in: self)
    super.sendEvent(event)
  }
}
