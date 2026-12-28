/// What the person says about quotes, kept in synced settings: what the colours mean in a course, the source of each PDF, the heading a
/// quote was put under, and the words typed where a scan could not be read.
library;

import 'dart:convert';

import '../core/quote_keys.dart';
import '../data/settings_repository.dart';

class QuoteStore {
  /// What the colours mean, one key for each course (see [namesOf]).
  static const colorsPrefix = 'course_colors:';

  /// The source a PDF is cited as: one key for each file by its hash, and one for each note (`quote_source:note:<id>`), which finds it
  /// again when the file was rewritten (pages put in or moved) or replaced by a corrected one.
  static const sourcePrefix = 'quote_source:';

  /// The headings of a note that quotes were put under.
  static const headingsPrefix = quoteHeadingsPrefix;

  /// The words of a marked place that could not be read, one key for each mark.
  static const textPrefix = quoteTextPrefix;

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

  Future<List<({String file, String key, Set<String> marks})>> _sourcesOfNote(String noteId) async {
    try {
      final j = jsonDecode(await settings.get('${sourcePrefix}note:$noteId') ?? '[]');
      return [
        if (j is List)
          for (final e in j)
            if (e is Map && e['s'] is String && e['k'] is String && e['m'] is List) (file: e['s'] as String, key: e['k'] as String, marks: {...(e['m'] as List).whereType<String>()}),
      ];
    } on FormatException {
      return [];
    }
  }

  /// The key the file [fileKey] of note [noteId] is cited as. [marks] are the marks on it: they are the same after the file was written
  /// again. With [onlyFile] the note has one PDF, so the one source it was given is that PDF's.
  Future<String?> sourceFor(String noteId, String fileKey, {Set<String> marks = const {}, bool onlyFile = false}) async {
    final byFile = await settings.get('$sourcePrefix$fileKey');
    if (byFile != null && byFile.isNotEmpty) return byFile;
    final kept = await _sourcesOfNote(noteId);
    return (kept.where((e) => e.marks.any(marks.contains)).firstOrNull ?? kept.where((e) => e.file == fileKey).firstOrNull ?? (onlyFile && kept.length == 1 ? kept.single : null))?.key;
  }

  Future<void> saveSource(String noteId, String fileKey, String key, {Set<String> marks = const {}}) async {
    await settings.set('$sourcePrefix$fileKey', key);
    final others = [for (final e in await _sourcesOfNote(noteId)) if (e.file != fileKey && !e.marks.any(marks.contains)) e];
    await settings.set('${sourcePrefix}note:$noteId', jsonEncode([
      for (final e in [...others, (file: fileKey, key: key, marks: marks)]) {'s': e.file, 'k': e.key, 'm': e.marks.toList()},
    ]));
  }

  Future<Map<String, String>> headingsOfNote(String noteId) => _map('$headingsPrefix$noteId');

  /// Puts the quote with the marks [marks] under [heading] of [noteId] (null: under none).
  Future<void> putUnder(String noteId, List<String> marks, String? heading) async {
    final all = await headingsOfNote(noteId);
    marks.forEach(all.remove);
    if (heading != null) all[marks.first] = heading;
    await settings.set('$headingsPrefix$noteId', jsonEncode(all));
  }

  /// What was typed for one of the [marks] of note [noteId].
  Future<String?> typedText(String noteId, List<String> marks) async {
    for (final mark in marks) {
      final t = await settings.get('$textPrefix$noteId/$mark');
      if (t != null && t.isNotEmpty) return t;
    }
    return null;
  }

  Future<void> saveTypedText(String noteId, String mark, String text) => settings.set('$textPrefix$noteId/$mark', text.trim());
}
