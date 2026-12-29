import 'dart:typed_data';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../graph/concept_model.dart';
import '../util/whole_number.dart';

/// What `ConceptExtractor` found in the notes, the kept answers to which names are one concept, and the relations the person took
/// out. Derived from the notes as facts
/// are: not synced, not shared, not in backups, and gone with the note or its locking.
class ConceptRepository {
  final Database _db;

  ConceptRepository(this._db);

  Future<({int textHash, String model, String extractor})?> state(String id) async {
    final rows = await _db.query('concept_state', where: 'note_id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return (textHash: wholeNumber(rows.single['text_hash']), model: rows.single['model'] as String, extractor: rows.single['extractor'] as String);
  }

  /// Puts what was just read of note [id] in the place of what was kept of it. Nothing is written when the note is gone or was locked
  /// while it was being read.
  Future<void> replaceNote(String id, int textHash, String model, String extractor, List<ConceptMention> mentions, List<ConceptRelationRow> relations) => _db.transaction((txn) async {
        if ((await txn.query('notes', columns: ['id'], where: 'id = ? AND lock_mode = 0', whereArgs: [id])).isEmpty) return;
        await txn.delete('concept_mentions', where: 'note_id = ?', whereArgs: [id]);
        await txn.delete('concept_relations', where: 'note_id = ?', whereArgs: [id]);
        final batch = txn.batch();
        for (final m in mentions) {
          batch.insert('concept_mentions', {
            'note_id': id,
            'page': m.page,
            'name': m.name,
            'norm': m.norm,
            'kind': m.kind.name,
            'definition': m.definition,
            'quote': m.quote,
            'vector': m.vector == null ? null : Uint8List.view(m.vector!.buffer, m.vector!.offsetInBytes, m.vector!.lengthInBytes),
          });
        }
        for (final r in relations) {
          batch.insert('concept_relations', {'note_id': id, 'page': r.page, 'from_name': r.from, 'kind': r.kind.name, 'to_name': r.to, 'quote': r.quote});
        }
        await batch.commit(noResult: true);
        await txn.insert('concept_state', {'note_id': id, 'text_hash': textHash, 'model': model, 'extractor': extractor}, conflictAlgorithm: ConflictAlgorithm.replace);
      });

  Future<int> mentionCount(String id) async => wholeNumber((await _db.rawQuery('SELECT COUNT(*) AS n FROM concept_mentions WHERE note_id = ?', [id])).single['n']);

  static Float32List? _vector(Object? blob) => blob == null ? null : Uint8List.fromList(blob as Uint8List).buffer.asFloat32List();

  static ConceptMention _mention(Map<String, Object?> r) => ConceptMention(
        noteId: r['note_id'] as String,
        page: r['page'] as int?,
        name: r['name'] as String,
        kind: ConceptKind.of(r['kind'] as String),
        definition: r['definition'] as String,
        quote: r['quote'] as String,
        vector: _vector(r['vector']),
      );

  static ConceptRelationRow _relation(Map<String, Object?> r) => ConceptRelationRow(
        noteId: r['note_id'] as String,
        page: r['page'] as int?,
        from: r['from_name'] as String,
        kind: ConceptRelation.of(r['kind'] as String),
        to: r['to_name'] as String,
        quote: r['quote'] as String,
      );

  Future<List<ConceptMention>> mentionsOf(String id) async => [for (final r in await _db.query('concept_mentions', where: 'note_id = ?', whereArgs: [id], orderBy: 'id')) _mention(r)];

  Future<List<ConceptRelationRow>> relationsOf(String id) async => [for (final r in await _db.query('concept_relations', where: 'note_id = ?', whereArgs: [id], orderBy: 'id')) _relation(r)];

  /// The mentions of the notes that are not in the trash and not locked.
  Future<List<ConceptMention>> allMentions() async {
    final rows = await _db.rawQuery('''
      SELECT c.* FROM concept_mentions c JOIN notes n ON n.id = c.note_id
       WHERE n.deleted_at IS NULL AND n.lock_mode = 0 ORDER BY c.note_id, c.id
    ''');
    return [for (final r in rows) _mention(r)];
  }

  /// The relations of the notes that are not in the trash and not locked.
  Future<List<ConceptRelationRow>> allRelations() async {
    final rows = await _db.rawQuery('''
      SELECT c.* FROM concept_relations c JOIN notes n ON n.id = c.note_id
       WHERE n.deleted_at IS NULL AND n.lock_mode = 0 ORDER BY c.note_id, c.id
    ''');
    return [for (final r in rows) _relation(r)];
  }

  Future<List<ConceptAnswer>> answers() async => [
        for (final r in await _db.query('concept_same', orderBy: 'name_a, scope_a, name_b, scope_b'))
          ConceptAnswer(r['name_a'] as String, r['scope_a'] as String, r['name_b'] as String, r['scope_b'] as String, r['same'] == 1),
      ];

  /// Keeps the yes and no answers, a later one in the place of an earlier one. One about a name that no unlocked note uses any more
  /// (a note was locked while the model was asked) is not kept.
  Future<void> keepAnswers(List<ConceptAnswer> answers) => _db.transaction((txn) async {
        for (final a in answers) {
          await txn.insert('concept_same', {'name_a': a.nameA, 'scope_a': a.scopeA, 'name_b': a.nameB, 'scope_b': a.scopeB, 'same': a.same ? 1 : 0}, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await forgetUnusedNames(txn);
      });

  static const _whereAnswer = 'name_a = ? AND scope_a = ? AND name_b = ? AND scope_b = ?';

  /// What is kept about the two names of [a]; null: nothing.
  Future<bool?> answerFor(ConceptAnswer a) async {
    final rows = await _db.query('concept_same', where: _whereAnswer, whereArgs: [a.nameA, a.scopeA, a.nameB, a.scopeB]);
    return rows.isEmpty ? null : rows.single['same'] == 1;
  }

  /// Keeps [same] about the two names of [a], or forgets what was kept (null).
  Future<void> setAnswer(ConceptAnswer a, bool? same) async {
    if (same == null) {
      await _db.delete('concept_same', where: _whereAnswer, whereArgs: [a.nameA, a.scopeA, a.nameB, a.scopeB]);
    } else {
      await keepAnswers([ConceptAnswer(a.nameA, a.scopeA, a.nameB, a.scopeB, same)]);
    }
  }

  /// The relations the person took out.
  Future<List<ConceptWrong>> wrong() async => [
        for (final r in await _db.query('concept_wrong', orderBy: 'from_name, from_scope, to_name, to_scope, kind'))
          (from: r['from_name'] as String, fromScope: r['from_scope'] as String, kind: ConceptRelation.of(r['kind'] as String), to: r['to_name'] as String, toScope: r['to_scope'] as String),
      ];

  static const _whereWrong = 'from_name = ? AND from_scope = ? AND kind = ? AND to_name = ? AND to_scope = ?';

  static List<Object> _wrongArgs(ConceptWrong w) => [w.from, w.fromScope, w.kind.name, w.to, w.toScope];

  Future<bool> isWrong(ConceptWrong w) async => (await _db.query('concept_wrong', where: _whereWrong, whereArgs: _wrongArgs(w))).isNotEmpty;

  /// Keeps that [w] was taken out, or forgets it. One about a name that no unlocked note uses is not kept.
  Future<void> setWrong(ConceptWrong w, bool wrong) async {
    if (!wrong) {
      await _db.delete('concept_wrong', where: _whereWrong, whereArgs: _wrongArgs(w));
      return;
    }
    await _db.transaction((txn) async {
      await txn.insert('concept_wrong', {'from_name': w.from, 'from_scope': w.fromScope, 'kind': w.kind.name, 'to_name': w.to, 'to_scope': w.toScope}, conflictAlgorithm: ConflictAlgorithm.replace);
      await forgetUnusedNames(txn);
    });
  }

  /// Takes out every kept answer and taken-out relation that names something no unlocked note mentions: the names in it came from
  /// notes, and those of a locked one must not stay behind. To be called in the transaction that takes a note's mentions out.
  static Future<void> forgetUnusedNames(DatabaseExecutor db) async {
    const used = 'SELECT m.norm FROM concept_mentions m JOIN notes n ON n.id = m.note_id WHERE n.lock_mode = 0';
    await db.execute('DELETE FROM concept_same WHERE name_a NOT IN ($used) OR name_b NOT IN ($used)');
    await db.execute('DELETE FROM concept_wrong WHERE from_name NOT IN ($used) OR to_name NOT IN ($used)');
  }
}
