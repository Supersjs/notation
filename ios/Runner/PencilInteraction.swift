import Flutter
import UIKit

/// Attaches `UIPencilInteraction` to the root Flutter view and forwards Apple Pencil double-tap (Pencil 2 / USB-C / Pro)
/// and squeeze (Pencil Pro, iOS 17.5+) gestures over the `notation/pencil` method channel.
final class PencilInteractionHandler: NSObject, UIPencilInteractionDelegate {
  private weak var view: UIView?
  private var interaction: UIPencilInteraction?
  private let channel: FlutterMethodChannel

  private var lastTapTimestamp: TimeInterval = 0
  private let duplicateTapWindow: TimeInterval = 0.05

  init(messenger: FlutterBinaryMessenger) {
    self.channel = FlutterMethodChannel(name: "notation/pencil", binaryMessenger: messenger)
    super.init()
  }

  deinit {
    detach()
  }

  /// Attaches a `UIPencilInteraction` to [view]. Safe to call repeatedly for the same view.
  func attach(to view: UIView) {
    if self.view === view && interaction != nil {
      return
    }
    detach()
    let pencil = UIPencilInteraction()
    pencil.delegate = self
    view.addInteraction(pencil)
    self.view = view
    self.interaction = pencil
  }

  /// Removes the installed interaction from its view.
  func detach() {
    if let interaction = interaction, let view = view {
      view.removeInteraction(interaction)
    }
    interaction = nil
    view = nil
  }

  // MARK: - UIPencilInteractionDelegate (iOS 16.0 - 17.4)

  func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
    sendTap(action: UIPencilInteraction.preferredTapAction)
  }

  // MARK: - UIPencilInteractionDelegate (iOS 17.5+)

  @available(iOS 17.5, *)
  func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
    sendTap(action: UIPencilInteraction.preferredTapAction)
  }

  @available(iOS 17.5, *)
  func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
    guard squeeze.phase == .ended else { return }
    channel.invokeMethod("squeeze", arguments: [
      "action": Self.actionName(UIPencilInteraction.preferredSqueezeAction),
    ])
  }

  private func sendTap(action: UIPencilPreferredAction) {
    let now = ProcessInfo.processInfo.systemUptime
    if now - lastTapTimestamp < duplicateTapWindow {
      return
    }
    lastTapTimestamp = now
    channel.invokeMethod("doubleTap", arguments: [
      "action": Self.actionName(action),
    ])
  }

  private static func actionName(_ action: UIPencilPreferredAction) -> String {
    if #available(iOS 17.5, *) {
      switch action {
      case .showContextualPalette:
        return "showColorPalette"
      case .runSystemShortcut:
        return "ignore"
      default:
        break
      }
    }
    switch action {
    case .ignore:
      return "ignore"
    case .switchEraser:
      return "switchEraser"
    case .switchPrevious:
      return "switchPrevious"
    case .showColorPalette:
      return "showColorPalette"
    case .showInkAttributes:
      return "showInkAttributes"
    default:
      return "default"
    }
  }
}
