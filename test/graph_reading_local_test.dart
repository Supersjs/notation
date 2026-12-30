import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/cloudsync/folder_sync.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/devicesync/sync_devices.dart';
import 'package:notes/devicesync/sync_keys.dart';
import 'package:notes/devicesync/sync_library.dart';
import 'package:notes/export/library_backup.dart' show isSecretSetting;
import 'package:notes/graph/graph_changes.dart';
import 'package:notes/graph/graph_reader.dart';

import 'cloudsync/memory_cloud_folder.dart';
import 'devicesync/harness.dart';
import 'support/temp_dir.dart';

/// What says whether notes are read in the background, and what graphs were made of, belongs to one device.
const _keys = [graphReadingSetting, graphReadingLimitSetting, graphReadingUsedSetting, graphReadingAgreedSetting, '${GraphSources.prefix}abc'];

void main() {
  setUpAll(AppDatabase.initFfi);

  test('none of it is among the settings that sync, or in a backup', () {
    for (final key in _keys) {
      expect(syncedSetting(key), isFalse, reason: key);
      expect(isSecretSetting(key), isTrue, reason: key);
    }
  });

  test('it does not travel to another device, met directly or through a cloud folder', () async {
    final root = await Directory.systemTemp.createTemp('reading_local_');
    final secret = SyncSecret.create(Random(3));
    final room = (await secret.roomKeys()).room;
    final a = await Device.create('Laptop', root, profileId: 'aaaaaaaaaaaaaaaa');
    final b = await Device.create('Tablet', root, profileId: 'aaaaaaaaaaaaaaaa');
    final c = await Device.create('Phone', root, profileId: 'aaaaaaaaaaaaaaaa'); // (meets the others through the folder only)
    addTearDown(() async {
      await a.db.close();
      await b.db.close();
      await c.db.close();
      await deleteTree(root);
    });
    for (final d in [a, b, c]) {
      for (final other in [a, b, c]) {
        await d.book.add(PairedDevice(id: other.identity.id, name: other.name, publicKey: other.identity.publicKey, addedAt: 1));
      }
    }
    // (one that does travel, to see that settings arrive at all)
    for (final key in [..._keys, 'a11y_control']) {
      await a.settings.set(key, 'x');
    }
    final (c1, c2) = await pipe();
    final met = await Future.wait([a.session(c1, secret, room).run(), b.session(c2, secret, room).run()]);
    expect(met.every((r) => r.ok), isTrue);
    final cloud = MemoryCloudFolder();
    for (final d in [a, c]) {
      await FolderSync(folder: cloud, library: d.library, book: d.book, settings: d.settings, deviceId: d.identity.id, deviceName: d.name, key: secret.cloudKey, encrypted: false).run();
    }
    for (final d in [b, c]) {
      expect(await d.settings.get('a11y_control'), 'x', reason: d.name);
      for (final key in _keys) {
        expect(await d.settings.get(key), isNull, reason: '${d.name} $key');
      }
    }
  });
}
