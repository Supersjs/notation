/// What the person says about quotes, kept in synced settings: what the colours mean in a course, the source of each PDF, the heading a
/// quote was put under, and the words typed where a scan could not be read.
library;

import 'dart:convert';

import '../data/settings_repository.dart';

class QuoteStore {
  /// What the colours mean, one key for each course (see [namesOf]).
  static const colorsPrefix = 'course_colors:';

  /// The source a PDF is cited as, one key for each file.
  static const sourcePrefix = 'quote_source:';

  /// The headings of a note that quotes were put under.
  static const headingsPrefix = 'quote_headings:';

  /// The words of a marked place that could not be read, one key for each place.
  static const textPrefix = 'quote_text:';

  static const syncedPrefixes = [colorsPrefix, sourcePrefix, headingsPrefix, textPrefix];

  final SettingsRepository settings;

  QuoteStore(this.settings);

  Future<Map<String, String>> _map(String key) async {
    try {
      final j = jsonDecode(await settings.get(key) ?? '{}');
      return j is Map ? {for (final e in j.entries) if (e.value is String) '${e.key}': e.value as String} : {};
    } on FormatException {
      return {};
    }
  }

  /// The names of the colours of the course in [folderId], by colour (see `quoteColor`).
  Future<Map<int, String>> namesOf(String folderId) async => {for (final e in (await _map('$colorsPrefix$folderId')).entries) ?int.tryParse(e.key): e.value};

  Future<void> saveNames(String folderId, Map<int, String> names) =>
      settings.set('$colorsPrefix$folderId', jsonEncode({for (final e in names.entries) if (e.value.trim().isNotEmpty) '${e.key}': e.value.trim()}));

  Future<String?> sourceOf(String fileKey) async {
    final key = await settings.get('$sourcePrefix$fileKey');
    return key == null || key.isEmpty ? null : key;
  }

  Future<void> saveSource(String fileKey, String key) => settings.set('$sourcePrefix$fileKey', key);

  Future<Map<String, String>> headingsOfNote(String noteId) => _map('$headingsPrefix$noteId');

  /// Puts the quote at [anchor] under [heading] of [noteId] (null: under none).
  Future<void> putUnder(String noteId, String anchor, String? heading) async {
    final all = await headingsOfNote(noteId);
    heading == null ? all.remove(anchor) : all[anchor] = heading;
    await settings.set('$headingsPrefix$noteId', jsonEncode(all));
  }

  Future<String?> typedText(String anchor) async {
    final t = await settings.get('$textPrefix$anchor');
    return t == null || t.isEmpty ? null : t;
  }

  Future<void> saveTypedText(String anchor, String text) => settings.set('$textPrefix$anchor', text.trim());
}
