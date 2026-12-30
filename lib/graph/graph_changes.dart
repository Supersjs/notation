import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../data/locked_graphs.dart' show graphSourcesPrefix;
import '../data/settings_repository.dart';

/// What changed since a kept graph was made, and what it was made of (see `GraphService.changesOf`).

/// How the notes of a graph differ from those it was made of.
class GraphChanges {
  /// Notes that are new in its folder, that say something else now, and that are gone from it (deleted, in the trash, moved away).
  final int added, changed, removed;

  /// About how many requests to the AI model an update takes (answers that have to be asked for again not counted).
  final int requests;

  /// It is not known on this device what the graph was made of: it was made before this was kept, on another device, or an earlier
  /// picture was brought back. It can be updated all the same.
  final bool unknown;

  /// Made by hand: there is nothing to update it from.
  final bool byHand;

  const GraphChanges({this.added = 0, this.changed = 0, this.removed = 0, this.requests = 0, this.unknown = false, this.byHand = false});

  int get notes => added + changed + removed;

  bool get upToDate => !unknown && notes == 0;
}

/// What each kept graph was made of, note by note: the stamp of the note then (see `KnowledgeRepository.noteStamps`) and the hash of
/// the text that was read. Kept on this device only (a setting that does not sync): another device reads its notes itself.
class GraphSources {
  final Database _db;
  final SettingsRepository _settings;
  GraphSources(this._db) : _settings = SettingsRepository(_db);

  static const prefix = graphSourcesPrefix;

  /// Null: not known for the picture made at [builtAt].
  Future<Map<String, ({String stamp, int hash})>?> read(String uid, DateTime builtAt) async {
    try {
      final j = jsonDecode(await _settings.get('$prefix$uid') ?? '') as Map;
      if (j['at'] != builtAt.millisecondsSinceEpoch) return null;
      return {for (final e in (j['notes'] as Map).entries) e.key as String: (stamp: (e.value as List)[0] as String, hash: ((e.value as List)[1] as num).toInt())};
    } catch (_) {
      return null;
    }
  }

  /// Nothing is written of a note that was locked while the graph was made or looked at, and no hash of one that was deleted meanwhile.
  Future<void> write(String uid, DateTime builtAt, Map<String, ({String stamp, int hash})> notes) => _db.transaction((txn) async {
        final locked = {for (final r in await txn.query('notes', columns: ['id', 'lock_mode'])) r['id'] as String: r['lock_mode'] != 0};
        final kept = {
          for (final e in notes.entries)
            if (locked[e.key] != true) e.key: locked.containsKey(e.key) ? [e.value.stamp, e.value.hash] : ['', 0],
        };
        await txn.insert('settings', {'key': '$prefix$uid', 'value': jsonEncode({'at': builtAt.millisecondsSinceEpoch, 'notes': kept}), 'changed_at': builtAt.millisecondsSinceEpoch},
            conflictAlgorithm: ConflictAlgorithm.replace);
      });

  Future<void> forget(String uid) => _settings.remove('$prefix$uid');
}
