// Whether the other devices can read a lock made here is noted from what they say, and said where a note is locked and in the list of devices.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/devicesync/sync_devices.dart';
import 'package:notes/devicesync/sync_keys.dart';
import 'package:notes/devicesync/sync_library.dart';
import 'package:notes/lock/note_lock_service.dart';
import 'package:notes/screens/lock_dialogs.dart';

import '../support/temp_dir.dart';
import 'harness.dart';

class _NoDevice implements DeviceAuth {
  @override
  Future<bool> available() async => false;
  @override
  Future<bool> authenticate(String reason) async => false;
}

class _Vault implements PassphraseVault {
  final Map<String, String> kept = {};
  @override
  Future<String?> read(String id) async => kept[id];
  @override
  Future<void> write(String id, String s) async => kept[id] = s;
  @override
  Future<void> delete(String id) async => kept.remove(id);
}

void main() {
  setUpAll(AppDatabase.initFfi);

  late Directory root;
  late Device a, b;
  Future<void> open() async {
    root = await Directory.systemTemp.createTemp('peer_locks_');
    a = await Device.create('Laptop', root, profileId: 'aaaaaaaaaaaaaaaa');
    b = await Device.create('Tablet', root, profileId: 'aaaaaaaaaaaaaaaa');
  }

  Future<void> close() async {
    await a.db.close();
    await b.db.close();
    await deleteTree(root);
  }

  test('a device that says it reads the locks is known to, also after a restart; one that does not say is counted', () async {
    await open();
    addTearDown(close);
    for (final d in [a, b]) {
      for (final o in [a, b]) {
        await d.book.add(PairedDevice(id: o.identity.id, name: o.name, publicKey: o.identity.publicKey, addedAt: 1));
      }
    }
    final secret = SyncSecret.create();
    final room = (await secret.roomKeys()).room;
    final (c1, c2) = await pipe();
    final r = await Future.wait([a.session(c1, secret, room).run(), b.session(c2, secret, room).run()]);
    expect(r.every((x) => x.ok), isTrue);
    expect(a.library.peerLocks.value, {b.identity.id: true});
    a.library.peerLocks.value = const {};
    await a.library.loadPeerLocks();
    expect(a.library.peerLocks.value, {b.identity.id: true});

    final id = await a.note('Secret', 'words');
    final locks = NoteLockService(a.repo, a.files, deviceAuth: _NoDevice(), vault: _Vault());
    await locks.lockEncrypted(id, 'passphrase');
    const nothing = SyncManifest([], [], [], []);
    await a.library.rememberPeerLocks('old', false);
    expect(a.library.peerLocks.value['old'], false);
    await a.library.rememberPeerLocks('old', null, theirs: nothing); // (updated meanwhile, or not: it does not say)
    expect(a.library.peerLocks.value['old'], 1);
    await a.library.rememberPeerLocks('old', null, theirs: SyncManifest(const [], const [], const [], const [], lockedNotes: (await a.library.manifest()).lockedNotes));
    expect(a.library.peerLocks.value['old'], 0);
    await a.library.rememberPeerLocks('old', true);
    await a.library.rememberPeerLocks('old', null, theirs: nothing);
    expect(a.library.peerLocks.value['old'], true, reason: 'nobody goes back to an older version');
  });

  testWidgets('the dialog names the devices that may not read the lock, and says nothing when there are none', (tester) async {
    await tester.runAsync(open);
    addTearDown(() => tester.runAsync(close));
    final locks = NoteLockService(a.repo, a.files, deviceAuth: _NoDevice(), vault: _Vault());
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) => TextButton(onPressed: () => lockNoteDialog(context, locks, 'n'), child: const Text('go'))))));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lock-secret')), findsOneWidget);
    expect(find.byKey(const ValueKey('lock-old-devices')), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    locks.devicesWithoutLocks = () => ['Tablet', 'Phone'];
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tablet, Phone'), findsOneWidget);
  });
}
