import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/quote_keys.dart';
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
    await store.putUnder('n', ['a'], 'One');
    await store.putUnder('n', ['b', 'c'], 'Two');
    await store.putUnder('n', ['a'], null);
    expect(await store.headingsOfNote('n'), {'b': 'Two'});
    await store.saveSource('n', 'k', 'kant', marks: {'a', 'b'});
    expect(await store.sourceFor('n', 'k'), 'kant');
    // (the file was written anew: its marks find the source; another file of the note does not)
    expect(await store.sourceFor('n', 'k2', marks: {'b'}), 'kant');
    expect(await store.sourceFor('n', 'other', marks: {'z'}), isNull);
    expect(await store.sourceFor('n', 'k3', onlyFile: true), 'kant');
    await store.saveTypedText('n', 'a', '  what it says ');
    expect(await store.typedText('n', ['x', 'a']), 'what it says');
    expect(quoteContentNote('quote_text:n/a'), 'n');
    expect(quoteContentNote('quote_headings:n'), 'n');
    expect(quoteContentNote('quote_source:k'), isNull);
    for (final prefix in QuoteStore.syncedPrefixes) {
      expect(syncedSetting('${prefix}x'), isTrue, reason: prefix);
    }
  });
}
