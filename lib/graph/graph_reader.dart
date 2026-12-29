import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ai/ai_prompt.dart';
import '../ai/openai_provider.dart';
import '../ai/text_provider.dart';
import '../data/knowledge_repository.dart' show NoteStamp;
import '../search/background_ink_reader.dart' show UserActivity, backgroundReadingMayRun;
import '../util/request_meter.dart';
import 'concept_extractor.dart';
import 'fact_extractor.dart' show LexicalEmbedder;
import 'graph_model.dart';
import 'graph_service.dart';

/// Whether changed notes are read for the graph of concepts while the app is idle ('1': yes; off unless turned on).
const graphReadingSetting = 'graph_background_reading';

/// The most requests a day that reading sends.
const graphReadingLimitSetting = 'graph_background_limit';
const graphReadingDefaultLimit = 50;

/// What was sent today: `yyyy-mm-dd|count`, by the date here. (None of the three settings travels to other devices.)
const graphReadingUsedSetting = 'graph_background_used';

/// Where the person said the notes may go: [graphReadingOnDevice], or the destination of a service elsewhere.
const graphReadingAgreedSetting = 'graph_background_destination';
const graphReadingOnDevice = 'this device';

/// Where [provider] sends what it is given now: nowhere else, or to whom (of an OpenAI-compatible service the host of its address:
/// the services the person set up share one provider).
String graphReadingDestination(TextModelProvider provider) {
  if (provider is! OffDevice) return graphReadingOnDevice;
  final off = provider as OffDevice;
  if (!off.sendsOffDevice) return graphReadingOnDevice;
  return provider is OpenAiProvider ? (Uri.tryParse(provider.config.baseUrl.trim())?.host ?? '').toLowerCase() : off.destination;
}

/// Whether notes may be read with [provider] when [agreed] is what the person said yes to.
bool graphReadingAllowed(TextModelProvider provider, String? agreed) {
  final to = graphReadingDestination(provider);
  return to == graphReadingOnDevice || to == agreed;
}

/// Reads the concepts of notes that changed, for the kept graphs of concepts, while the app is left alone: one note at a time, only
/// notes that were not edited for [leftAlone], and no more requests a day than the person allows - each one counted before it goes out,
/// those a provider or the extractor makes again included. It only refreshes what is kept of the notes; no graph is made again by it.
///
/// The yes is for where the notes go: this device, or one service. While another service elsewhere is chosen nothing is read.
///
/// It asks the provider that is chosen (the one that would make the graph) and no other, and gives way at once when the setting or the
/// AI is switched off, the app goes out of sight, a graph is being made, or the model is not ready. After a failure it waits longer
/// each time. It uses the power only when the other background readers would (see [backgroundReadingMayRun]).
class GraphReading {
  final GraphService service;
  final DateTime Function() _now;
  final Future<bool> Function() onPower;
  final UserActivity activity;
  final Duration leftAlone, quiet;

  /// What may tell that it has to stop (the switch of the AI, the service of the AI).
  final List<Listenable> _watched;
  late final StreamSubscription<String> _settingChanges;

  GraphReading(this.service, {DateTime Function()? now, Future<bool> Function()? onPower, UserActivity? activity, List<Listenable?> watch = const [], this.leftAlone = const Duration(minutes: 10), this.quiet = const Duration(minutes: 1)})
      : _now = now ?? DateTime.now,
        onPower = onPower ?? backgroundReadingMayRun,
        activity = activity ?? UserActivity(now: now),
        _watched = [service.making, ?service.ai, ...watch.nonNulls] {
    for (final w in _watched) {
      w.addListener(_look);
    }
    _settingChanges = service.notes.settings.changedBySync.listen((key) {
      if (key == graphReadingSetting || key == graphReadingAgreedSetting) interrupt();
      if (key == graphReadingSetting || key == graphReadingLimitSetting) {
        _notBefore = null;
        _unusable.clear();
      }
    });
  }

  bool _inFront = true;

  /// Whether the app is in sight; told by the window.
  set inFront(bool value) {
    _inFront = value;
    _look();
  }

  AiCancel? _cancel;
  TextModelProvider? _asked;

  /// Gives up the note that is being read (nothing of it is kept).
  void interrupt() => _cancel?.cancel();

  String? _agreed;

  Future<void> _loadAgreed() async => _agreed = await service.notes.settings.get(graphReadingAgreedSetting);

  /// Whether a request may go out to [provider] as things stand (nothing is waited for: true holds until the next wait).
  bool _maySend(TextModelProvider provider) => _ready(provider) && graphReadingAllowed(provider, _agreed);

  bool _ready(TextModelProvider provider) =>
      !_disposed && _inFront && service.enabled() && service.making.value == 0 && identical(service.ai?.provider, provider) && provider.state == ProviderState.ready;

  void _look() {
    final provider = _asked;
    if (provider != null && !_maySend(provider)) interrupt();
  }

  /// The notes found read as they are: note -> the stamp then, so that their text is not read again.
  final _current = <String, String>{};

  /// The notes the model gave nothing usable for: not asked again until they change.
  final _unusable = <String, String>{};

  int _failures = 0;
  DateTime? _notBefore;
  static const _firstWait = Duration(minutes: 1), _longestWait = Duration(hours: 6);

  /// The most notes whose text one look reads to find one that changed.
  static const _looksPerTick = 20;

  String _today() {
    final d = _now();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<int> limit() async => int.tryParse(await service.notes.settings.get(graphReadingLimitSetting) ?? '') ?? graphReadingDefaultLimit;

  /// How many requests were sent today.
  Future<int> usedToday() async {
    final parts = (await service.notes.settings.get(graphReadingUsedSetting) ?? '').split('|');
    return parts.length == 2 && parts[0] == _today() ? int.tryParse(parts[1]) ?? 0 : 0;
  }

  Future<bool> _wanted() async => await service.notes.settings.get(graphReadingSetting) == '1';

  bool _running = false, _disposed = false;

  void _failed() {
    _failures++;
    final wait = _firstWait * (1 << (_failures - 1).clamp(0, 12));
    _notBefore = _now().add(wait > _longestWait ? _longestWait : wait);
  }

  /// One look: reads at most one note, when it is a good moment and one waits. Returns whether a note was read.
  Future<bool> tick() async {
    final provider = service.ai?.provider;
    if (_running || provider == null || !_ready(provider) || activity.since < quiet) return false;
    if (_notBefore case final until? when _now().isBefore(until)) return false;
    _running = true;
    final cancel = _cancel = AiCancel();
    try {
      if (!await _wanted() || !await onPower()) return false;
      await _loadAgreed();
      if (!_maySend(provider)) return false;
      _asked = provider;
      final room = await limit() - await usedToday();
      if (room <= 0) return false;
      final embedder = service.hasSentenceModel ? service.embedder! : const LexicalEmbedder();
      final extractor = ConceptExtractor(service.notes, embedder, asked: _Metered(provider, (count) => _send(provider, cancel, count: count)));
      for (final (id, stamp) in await _waiting()) {
        if (cancel.cancelled) return false;
        final requests = await extractor.pendingRequests(id);
        if (requests == null) {
          _current[id] = stamp;
          continue;
        }
        // (a note that does not fit what is left of today is not begun: what was sent for it would be lost)
        if (requests > room) {
          if (requests > await limit()) _unusable[id] = stamp; // (it never fits: not looked at again until it changes)
          continue;
        }
        _reading = id;
        await extractor.extract(id, cancel: cancel);
        if (cancel.cancelled) return false;
        if (extractor.readHashes.containsKey(id)) {
          _current[id] = stamp;
          _failures = 0;
          _notBefore = null;
          return true;
        }
        _unusable[id] = stamp;
        _failed();
        return false;
      }
      return false;
    } catch (e) {
      if (!cancel.cancelled) {
        debugPrint('[graph] reading a note in the background failed: $e');
        _failed();
      }
      return false;
    } finally {
      _running = false;
      _reading = null;
      _cancel = null;
      _asked = null;
    }
  }

  /// The notes of the kept graphs of concepts that may have changed and were left alone long enough, those edited last first.
  Future<List<(String, String)>> _waiting() async {
    await service.refresh();
    final scopes = [for (final g in service.graphs) if (GraphMode.of(g.mode) == GraphMode.concepts) g.folderId];
    if (scopes.isEmpty) return const [];
    final stamps = <String, NoteStamp>{};
    for (final scope in scopes) {
      stamps.addAll(await service.stampsIn(scope));
    }
    final before = _now().subtract(leftAlone).millisecondsSinceEpoch;
    final waiting = [
      for (final e in stamps.entries)
        if (!e.value.locked && e.value.editedAt <= before && _current[e.key] != e.value.text && _unusable[e.key] != e.value.text) e,
    ]..sort((a, b) => b.value.editedAt.compareTo(a.value.editedAt));
    return [for (final e in waiting.take(_looksPerTick)) (e.key, e.value.text)];
  }

  String? _reading;

  /// The requests being let through, one after the other.
  Future<void> _turn = Future.value();

  /// Before each request: whether it may still go out, and (with [count]) counted. Looking and counting are one step: several windows
  /// of a note are asked about at once.
  Future<void> _send(TextModelProvider provider, AiCancel cancel, {required bool count}) {
    final mine = _turn.then((_) => _letThrough(provider, cancel, count));
    _turn = mine.then((_) {}, onError: (_) {});
    return mine;
  }

  Future<void> _letThrough(TextModelProvider provider, AiCancel cancel, bool count) async {
    Never stop() {
      cancel.cancel();
      throw StateError('the background reading stopped');
    }

    final id = _reading;
    if (id == null || cancel.cancelled || !await _wanted() || !await onPower() || !await service.notes.knowledge.readable(id)) stop();
    if (count) {
      final used = await usedToday();
      if (used >= await limit()) stop();
      await service.notes.settings.set(graphReadingUsedSetting, '${_today()}|${used + 1}');
    }
    await _loadAgreed();
    // (looked at last, with nothing waited for after it: the service may have been changed meanwhile)
    if (cancel.cancelled || !_maySend(provider)) stop();
  }

  Timer? _timer;
  bool _stopped = true;

  /// Looks again and again while the app runs, as the passages of the notes are made: first after [first], then [gap] after a note was
  /// read and [rest] after a look that found none.
  void start({Duration first = const Duration(seconds: 40), Duration gap = const Duration(seconds: 5), Duration rest = const Duration(minutes: 2)}) {
    stop();
    _stopped = false;
    void next(Duration after) {
      _timer = Timer(after, () async {
        if (_stopped) return;
        final read = await tick();
        if (!_stopped) next(read ? gap : rest);
      });
    }

    next(first);
  }

  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    interrupt();
  }

  void dispose() {
    _disposed = true;
    stop();
    _settingChanges.cancel();
    for (final w in _watched) {
      w.removeListener(_look);
    }
  }
}

/// [_inner] with each request told to [_sending] first.
class _Metered extends ChangeNotifier implements TextModelProvider, ContextSized {
  final TextModelProvider _inner;

  /// Told before each request: with true to count it, with false only to look again.
  final Future<void> Function(bool count) _sending;
  _Metered(this._inner, this._sending);

  @override
  String get id => _inner.id;
  @override
  String get label => _inner.label;
  @override
  String get description => _inner.description;
  @override
  ProviderState get state => _inner.state;
  @override
  String? get reason => _inner.reason;
  @override
  int get contextChars => _inner is ContextSized ? (_inner as ContextSized).contextChars : 3500;
  @override
  Future<void> prepare() => _inner.prepare();

  @override
  Future<String> complete(AiPrompt prompt, {int maxTokens = 256, void Function(String partial)? onPartial, AiCancel? cancel}) async {
    await _sending(true);
    // (a provider that tells of its requests tells of this first one too, which is counted already; it may have waited before it, so
    // whether it may go out is looked at again)
    var first = true;
    return meteringRequests(() async {
      final again = !first;
      first = false;
      await _sending(again);
    }, () => _inner.complete(prompt, maxTokens: maxTokens, onPartial: onPartial, cancel: cancel));
  }
}
