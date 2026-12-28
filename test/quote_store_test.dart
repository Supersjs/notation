import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/settings_repository.dart';
import 'package:notes/devicesync/sync_library.dart';
import 'package:notes/review/quote_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(AppDatabase.initFfi);

  test('colour names, sources, headings and typed words are kept, and go to the other devices', () async {
    final Database db = await AppDatabase.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    final store = QuoteStore(SettingsRepository(db));
    await store.saveNames('f', {1: 'Claim', 2: ' '});
    expect(await store.namesOf('f'), {1: 'Claim'});
    await store.putUnder('n', 'a', 'One');
    await store.putUnder('n', 'b', 'Two');
    await store.putUnder('n', 'a', null);
    expect(await store.headingsOfNote('n'), {'b': 'Two'});
    await store.saveSource('k', 'kant');
    expect(await store.sourceOf('k'), 'kant');
    await store.saveTypedText('a', '  what it says ');
    expect(await store.typedText('a'), 'what it says');
    for (final prefix in QuoteStore.syncedPrefixes) {
      expect(syncedSetting('${prefix}x'), isTrue, reason: prefix);
    }
  });
}
