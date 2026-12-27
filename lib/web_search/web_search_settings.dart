import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../ai/ai_service.dart';
import '../ai/openai_provider.dart';
import '../data/settings_repository.dart';
import 'service_search.dart';
import 'web_search.dart';
import 'wikipedia_search.dart';

/// Whether the assistant offers Web, and where it searches. Kept on this device only; one for the app.
class WebSearchSettings extends ChangeNotifier {
  static const key = 'web_search';

  final SettingsRepository? _settings;
  final AiService? _ai;

  WebSearchSettings({SettingsRepository? settings, AiService? ai, WebSearch? wikipedia})
      : _settings = settings,
        _ai = ai,
        _wikipedia = wikipedia ?? WikipediaSearch() {
    _ai?.addListener(notifyListeners);
  }

  final WebSearch _wikipedia;

  bool _offered = true;
  WebChoice _choice = WebChoice.automatic;
  bool _loaded = false;
  Future<void>? _loading;

  /// Whether the assistant has the Web button at all.
  bool get offered => _offered;
  set offered(bool value) {
    if (value == _offered) return;
    _offered = value;
    _save();
  }

  WebChoice get choice => _choice;
  set choice(WebChoice value) {
    if (value == _choice) return;
    _choice = value;
    _save();
  }

  ServiceSearch? get _service {
    final provider = _ai?.provider;
    return provider is OpenAiProvider ? ServiceSearch.of(provider, fallback: _wikipedia) : null;
  }

  /// Whether the AI service in use can search.
  bool get serviceCanSearch => _service != null;

  /// What a question is looked up with now; null when Web is not offered (also until the settings were read).
  WebSearch? get current => !_loaded || !_offered ? null : (_choice == WebChoice.wikipedia ? null : _service) ?? _wikipedia;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final kept = jsonDecode(await _settings?.get(key) ?? '{}') as Map;
      _offered = kept['offered'] != false;
      _choice = WebChoice.values.where((c) => c.name == kept['choice']).firstOrNull ?? WebChoice.automatic;
    } catch (e) {
      debugPrint('reading the web search settings failed: $e');
    }
    _loaded = true;
    notifyListeners();
  }

  void _save() {
    notifyListeners();
    _settings?.set(key, jsonEncode({'offered': _offered, 'choice': _choice.name}));
  }

  @override
  void dispose() {
    _ai?.removeListener(notifyListeners);
    super.dispose();
  }
}
