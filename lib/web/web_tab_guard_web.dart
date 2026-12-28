import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

/// Lightweight cross-tab conflict/leader guard backed by `BroadcastChannel('notation-tabs')`.
///
/// When a second tab opens on the same origin, [anotherTabActive] becomes `true` so the UI can warn the user.
/// Calling [takeOver] broadcasts a takeover signal that sets [takenOver] to `true` on the older tab so it can pause saves/sync.
class WebTabGuard extends ChangeNotifier {
  static const _channelName = 'notation-tabs';
  static const _heartbeatInterval = Duration(seconds: 5);
  static const _peerTimeout = Duration(seconds: 15);
  static const _settleWindow = Duration(milliseconds: 120);

  final String _tabId = _makeTabId();
  final Map<String, DateTime> _peers = {};

  web.BroadcastChannel? _channel;
  JSFunction? _pageHideListener;
  Timer? _heartbeat;
  bool _started = false;
  bool _disposed = false;
  bool _takenOver = false;

  /// Whether another tab has explicitly taken over leadership from this tab.
  bool get takenOver => _takenOver;

  /// Whether another tab on the same origin appears to be active.
  bool get anotherTabActive => !_takenOver && _peers.isNotEmpty;

  static String _makeTabId() {
    final rng = Random.secure();
    return List.generate(16, (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  /// Opens the broadcast channel, announces this tab, and starts periodic heartbeats.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    try {
      final ch = web.BroadcastChannel(_channelName);
      ch.onmessage = (web.MessageEvent event) {
        _onMessage(event.data);
      }.toJS;
      _channel = ch;
    } catch (_) {
      // (BroadcastChannel unavailable in this browser context: behave as a single tab)
      return;
    }

    try {
      final listener = (web.Event _) {
        _post('bye');
      }.toJS;
      _pageHideListener = listener;
      web.window.addEventListener('pagehide', listener);
    } catch (_) {}

    _post('hello');
    _startHeartbeat();
    await Future<void>.delayed(_settleWindow);
  }

  /// Claims leadership from any other open tab, instructing it to mark itself [takenOver].
  void takeOver() {
    if (_disposed) return;
    final changed = _takenOver || _peers.isNotEmpty;
    _takenOver = false;
    _peers.clear();
    _post('takeover');
    if (_started && _channel != null) _startHeartbeat();
    if (changed) notifyListeners();
  }

  void _startHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(_heartbeatInterval, (_) {
      if (_disposed) return;
      _pruneStalePeers();
      if (!_takenOver) _post('here');
    });
  }

  void _pruneStalePeers() {
    if (_peers.isEmpty) return;
    final cutoff = DateTime.now().subtract(_peerTimeout);
    final wasActive = anotherTabActive;
    _peers.removeWhere((_, lastSeen) => lastSeen.isBefore(cutoff));
    if (wasActive != anotherTabActive) notifyListeners();
  }

  void _post(String type) {
    final ch = _channel;
    if (ch == null || _disposed) return;
    try {
      ch.postMessage(jsonEncode({'type': type, 'id': _tabId}).toJS);
    } catch (_) {}
  }

  void _onMessage(JSAny? raw) {
    if (_disposed || raw == null || !raw.isA<JSString>()) return;
    final String type;
    final String peerId;
    try {
      final decoded = jsonDecode((raw as JSString).toDart);
      if (decoded is! Map) return;
      final t = decoded['type'];
      final id = decoded['id'];
      if (t is! String || id is! String || id.isEmpty || id == _tabId) return;
      type = t;
      peerId = id;
    } catch (_) {
      return;
    }

    switch (type) {
      case 'hello':
        final wasActive = anotherTabActive;
        _peers[peerId] = DateTime.now();
        if (!_takenOver) _post('here');
        if (wasActive != anotherTabActive) notifyListeners();
      case 'here':
        final wasActive = anotherTabActive;
        _peers[peerId] = DateTime.now();
        if (wasActive != anotherTabActive) notifyListeners();
      case 'takeover':
        if (!_takenOver) {
          _takenOver = true;
          _peers.clear();
          _heartbeat?.cancel();
          _heartbeat = null;
          notifyListeners();
        }
      case 'bye':
        final wasActive = anotherTabActive;
        _peers.remove(peerId);
        if (wasActive != anotherTabActive) notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _heartbeat?.cancel();
    _heartbeat = null;
    final listener = _pageHideListener;
    if (listener != null) {
      try {
        web.window.removeEventListener('pagehide', listener);
      } catch (_) {}
      _pageHideListener = null;
    }
    final ch = _channel;
    if (ch != null) {
      try {
        ch.postMessage(jsonEncode({'type': 'bye', 'id': _tabId}).toJS);
        ch.close();
      } catch (_) {}
      _channel = null;
    }
    super.dispose();
  }
}
