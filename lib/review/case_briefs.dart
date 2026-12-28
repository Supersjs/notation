/// Case briefs (facts, issue, rule, holding, reasoning) and the outline that is built from them: under each topic the rule and the
/// holding of its cases, as embeds, so that the outline follows the briefs.
library;

import '../data/note_repository.dart';
import '../l10n/language.dart';
import 'brief_headings.dart';

export 'brief_headings.dart';

const _topicWords = {'topic', 'thema', 'thème', 'sujet', 'tema', 'argomento'};

typedef Brief = ({String id, String title, String topic, String rule, String holding});

/// The outline of [briefs] under [title]: topics in the order of the alphabet, cases without one last.
String briefOutline(List<Brief> briefs, {required String title, required String noTopic}) {
  final by = <String, List<Brief>>{};
  for (final b in briefs) {
    (by[b.topic.trim()] ??= []).add(b);
  }
  final topics = by.keys.toList()..sort((a, b) => a.isEmpty || b.isEmpty ? (a.isEmpty ? 1 : -1) : a.toLowerCase().compareTo(b.toLowerCase()));
  final out = StringBuffer('# $title\n');
  for (final topic in topics) {
    out.write('\n## ${topic.isEmpty ? noTopic : topic}\n');
    for (final b in by[topic]!..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()))) {
      final name = b.title.replaceAll(RegExp(r'[\[\]|#\n]'), ' ').trim();
      out.write('\n### $name\n\n![[note:${b.id}#${b.rule}|$name]]\n\n![[note:${b.id}#${b.holding}|$name]]\n');
    }
  }
  return out.toString();
}

/// Makes a note in the folder [folderId] with the outline of the case briefs in it and in the folders inside it. Returns its id; null
/// when there is no brief (nothing is made). Locked notes are not read.
Future<String?> buildBriefOutline(NoteRepository repository, String folderId) async {
  final folders = await repository.listFolders();
  final ids = {folderId};
  for (var grown = true; grown;) {
    grown = false;
    for (final f in folders) {
      if (ids.contains(f.parentId) && ids.add(f.id)) grown = true;
    }
  }
  final rows = await repository.database.query('notes',
      columns: ['id', 'title', 'document_text'], where: 'folder_id IN (${List.filled(ids.length, '?').join(',')}) AND lock_mode = 0 AND deleted_at IS NULL', whereArgs: ids.toList());
  final briefs = <Brief>[];
  for (final r in rows) {
    final headings = briefHeadings(r['document_text'] as String);
    if (headings == null) continue;
    final id = r['id'] as String;
    final topic = (await repository.properties.forNote(id)).where((p) => _topicWords.contains(p.key.toLowerCase())).firstOrNull?.value ?? '';
    briefs.add((id: id, title: r['title'] as String, topic: topic, rule: headings.rule, holding: headings.holding));
  }
  if (briefs.isEmpty) return null;
  final title = tr('Outline from briefs');
  final made = await repository.createNote(title: title, folderId: folderId);
  final note = (await repository.loadNote(made))!;
  note.documentText = briefOutline(briefs, title: title, noTopic: tr('No topic'));
  await repository.saveNote(note);
  return made;
}
