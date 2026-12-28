import 'package:flutter/foundation.dart';

/// No-op cross-tab conflict/leader guard for native (non-web) platforms.
class WebTabGuard extends ChangeNotifier {
  /// Whether another tab has explicitly taken over leadership from this tab.
  bool get takenOver => false;

  /// Whether another tab on the same origin appears to be active.
  bool get anotherTabActive => false;

  /// Starts listening for other tabs (no-op on native platforms).
  Future<void> start() async {}

  /// Claims leadership from any other active tab (no-op on native platforms).
  void takeOver() {}
}
