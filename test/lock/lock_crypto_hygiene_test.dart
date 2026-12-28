import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart' show DartPbkdf2;
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/lock_repository.dart';
import 'package:notes/data/note_file_service.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/lock/lock_crypto.dart';
import 'package:notes/lock/note_lock_service.dart';
import 'package:notes/lock/pbkdf2_native_io.dart';
import 'package:notes/web/web_tab_guard.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/temp_dir.dart';

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

class _RecordingAuth implements DeviceAuth {
  final List<String> events;
  bool allow = true;

  _RecordingAuth(this.events);

  @override
  Future<bool> available() async => true;

  @override
  Future<bool> authenticate(String reason) async {
    events.add('auth');
    return allow;
  }
}

class _RecordingVault implements PassphraseVault {
  final List<String> events;
  final Map<String, String> kept = {};

  _RecordingVault(this.events);

  @override
  Future<String?> read(String noteId) async {
    events.add('read');
    return kept[noteId];
  }

  @override
  Future<void> write(String noteId, String secret) async {
    events.add('write');
    kept[noteId] = secret;
  }

  @override
  Future<void> delete(String noteId) async {
    events.add('delete');
    kept.remove(noteId);
  }
}

class _RecordingPresenceVault extends _RecordingVault implements PresenceCheckableVault {
  _RecordingPresenceVault(super.events);

  @override
  Future<bool> has(String noteId) async {
    events.add('has');
    return kept.containsKey(noteId);
  }

  @override
  Future<String?> readUnprompted(String noteId) async => null;
}

void main() {
  setUpAll(AppDatabase.initFfi);

  late NoteRepository repo;
  late NoteFileService files;
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lock_crypto_hygiene');
    repo = NoteRepository(await AppDatabase.open(path: inMemoryDatabasePath));
    files = NoteFileService(repo, supportDirectory: () async => dir);
  });

  tearDown(() => deleteTree(dir));

  Future<String> createSampleNote({String text = 'Secret body'}) async {
    final id = await repo.createNote(title: 'Private');
    final n = (await repo.loadNote(id))!;
    n.documentText = text;
    await repo.saveNote(n);
    return id;
  }

  group('lock_crypto AAD', () {
    test('encrypt and decrypt succeed with matching AAD and fail with mismatched or empty AAD', () async {
      final key = randomBytes(32);
      final clear = Uint8List.fromList(utf8.encode('hello world'));
      final aadA = NoteLockService.lockAad('payload', 'note-a');
      final aadB = NoteLockService.lockAad('payload', 'note-b');
      final aadWrap = NoteLockService.lockAad('wrap', 'note-a');

      final sealed = await encrypt(key, clear, aad: aadA);
      expect(await decrypt(key, sealed.nonce, sealed.data, aad: aadA), clear);
      expect(await decrypt(key, sealed.nonce, sealed.data, aad: aadB), isNull);
      expect(await decrypt(key, sealed.nonce, sealed.data, aad: aadWrap), isNull);
      expect(await decrypt(key, sealed.nonce, sealed.data), isNull);
    });

    test('default empty AAD remains backward compatible with legacy ciphertexts', () async {
      final key = randomBytes(32);
      final clear = Uint8List.fromList(utf8.encode('legacy payload'));

      final sealed = await encrypt(key, clear);
      expect(await decrypt(key, sealed.nonce, sealed.data), clear);
      expect(await decrypt(key, sealed.nonce, sealed.data, aad: const []), clear);
      expect(await decrypt(key, sealed.nonce, sealed.data, aad: NoteLockService.lockAad('payload', 'n1')), isNull);
    });
  });

  group('NoteLockService AAD fallback and cross-note swap rejection', () {
    const light = LockKdf.argon2id(memoryKiB: 64, iterations: 1, parallelism: 1);

    test('unlocks AAD-bound lock for owning noteId and rejects swapped lock on another noteId', () async {
      final locks = NoteLockService(
        repo,
        files,
        deviceAuth: _RecordingAuth([]),
        vault: _RecordingVault([]),
        kdf: light,
      );
      final noteA = await createSampleNote(text: 'Note A secret');
      final noteB = await createSampleNote(text: 'Note B secret');

      await locks.lockEncrypted(noteA, 'passphrase');
      await locks.lockEncrypted(noteB, 'other');

      // Re-seal noteA's row using note-bound v2 AAD for both wrapped key and payload.
      final rowA = (await repo.locks.lockRow(noteA))!;
      final kek = await deriveKeyWithKdf('passphrase', rowA.salt, light);
      final unwrappedKey = await decrypt(
        kek,
        Uint8List.sublistView(rowA.wrappedKey!, 0, 12),
        Uint8List.sublistView(rowA.wrappedKey!, 12),
        aad: const [],
      );
      expect(unwrappedKey, isNotNull);
      final payload = await decrypt(unwrappedKey!, rowA.nonce!, rowA.data!, aad: const []);
      expect(payload, isNotNull);

      final aadWrapped = await encrypt(kek, unwrappedKey, aad: NoteLockService.lockAad('wrap', noteA));
      final aadPayload = await encrypt(unwrappedKey, payload!, aad: NoteLockService.lockAad('payload', noteA));
      final aadRow = LockRow(
        mode: rowA.mode,
        salt: rowA.salt,
        iterations: rowA.iterations,
        nonce: aadPayload.nonce,
        data: aadPayload.data,
        open: false,
        wrappedKey: Uint8List.fromList([...aadWrapped.nonce, ...aadWrapped.data]),
        kdf: rowA.kdf,
      );

      // Matching noteId succeeds.
      await repo.locks.putLock(noteA, aadRow);
      expect(await locks.unlock(noteA, 'passphrase'), isTrue);
      expect((await repo.loadNote(noteA))!.documentText, 'Note A secret');

      // Transplanting noteA's AAD-bound lock row onto noteB fails.
      await repo.locks.putLock(noteB, aadRow);
      expect(await locks.unlock(noteB, 'passphrase'), isFalse);
      expect(locks.isOpen(noteB), isFalse);
    });

    test('legacy empty-AAD locks remain unlockable via fallback', () async {
      final locks = NoteLockService(
        repo,
        files,
        deviceAuth: _RecordingAuth([]),
        vault: _RecordingVault([]),
        kdf: light,
      );
      final id = await createSampleNote(text: 'Compat body');
      await locks.lockEncrypted(id, 'secret');
      expect(locks.isOpen(id), isFalse);
      expect(await locks.unlock(id, 'secret'), isTrue);
      expect((await repo.loadNote(id))!.documentText, 'Compat body');
    });
  });

  group('unlockWithDevice ordering', () {
    const light = LockKdf.argon2id(memoryKiB: 64, iterations: 1, parallelism: 1);

    test('runs deviceAuth.authenticate before reading non-biometric PassphraseVault', () async {
      final events = <String>[];
      final auth = _RecordingAuth(events);
      final vault = _RecordingVault(events);
      final locks = NoteLockService(repo, files, deviceAuth: auth, vault: vault, kdf: light);
      final id = await createSampleNote();
      await locks.lockEncrypted(id, 'pw', allowDevice: true);

      // Auth denied -> vault.read must never be called.
      events.clear();
      auth.allow = false;
      expect(await locks.unlockWithDevice(id, 'Unlock'), isFalse);
      expect(events, ['auth']);

      // Auth allowed -> auth happens strictly before read.
      events.clear();
      auth.allow = true;
      expect(await locks.unlockWithDevice(id, 'Unlock'), isTrue);
      expect(events, ['auth', 'read']);
    });

    test('checks has() first on PresenceCheckableVault and skips auth when absent', () async {
      final events = <String>[];
      final auth = _RecordingAuth(events);
      final vault = _RecordingPresenceVault(events);
      final locks = NoteLockService(repo, files, deviceAuth: auth, vault: vault, kdf: light);
      final id = await createSampleNote();
      await locks.lockEncrypted(id, 'pw', allowDevice: false);

      events.clear();
      expect(await locks.unlockWithDevice(id, 'Unlock'), isFalse);
      expect(events, ['has']);
    });
  });

  group('key buffer zeroing', () {
    const light = LockKdf.argon2id(memoryKiB: 64, iterations: 1, parallelism: 1);

    bool isAllZero(Uint8List bytes) => bytes.every((b) => b == 0);

    test('zeroes cached key buffer on seal, removeLock, lockReplacedBySync, changeSecret, and dispose', () async {
      final locks = NoteLockService(
        repo,
        files,
        deviceAuth: _RecordingAuth([]),
        vault: _RecordingVault([]),
        kdf: light,
      );

      // 1. seal
      final idSeal = await createSampleNote();
      await locks.lockWithPasscode(idSeal, '1111');
      final sealKey = locks.debugKeyFor(idSeal)!;
      expect(isAllZero(sealKey), isFalse);
      await locks.seal(idSeal);
      expect(locks.debugKeyFor(idSeal), isNull);
      expect(isAllZero(sealKey), isTrue);

      // 2. removeLock
      final idRemove = await createSampleNote();
      await locks.lockWithPasscode(idRemove, '2222');
      final removeKey = locks.debugKeyFor(idRemove)!;
      expect(isAllZero(removeKey), isFalse);
      expect(await locks.removeLock(idRemove), isTrue);
      expect(locks.debugKeyFor(idRemove), isNull);
      expect(isAllZero(removeKey), isTrue);

      // 3. lockReplacedBySync
      final idSync = await createSampleNote();
      await locks.lockWithPasscode(idSync, '3333');
      final syncKey = locks.debugKeyFor(idSync)!;
      expect(isAllZero(syncKey), isFalse);
      await locks.lockReplacedBySync(idSync);
      expect(locks.debugKeyFor(idSync), isNull);
      expect(isAllZero(syncKey), isTrue);

      // 4. changeSecret zeroes the old key and caches a distinct non-zero key
      final idChange = await createSampleNote();
      await locks.lockWithPasscode(idChange, '4444');
      final oldKey = locks.debugKeyFor(idChange)!;
      expect(isAllZero(oldKey), isFalse);
      expect(await locks.changeSecret(idChange, '5555'), isTrue);
      final newKey = locks.debugKeyFor(idChange)!;
      expect(identical(oldKey, newKey), isFalse);
      expect(isAllZero(oldKey), isTrue);
      expect(isAllZero(newKey), isFalse);

      // 5. dispose zeroes all remaining cached keys
      locks.dispose();
      expect(isAllZero(newKey), isTrue);
    });
  });

  group('pbkdf2Native buffer hygiene', () {
    test(
      'returns identical RFC 6070 / PBKDF2-HMAC-SHA256 vectors after zeroing native buffers',
      () async {
        expect(
          _hex(pbkdf2Native('password', Uint8List.fromList(utf8.encode('salt')), 1, 32)!),
          '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
        );
        expect(
          _hex(pbkdf2Native('password', Uint8List.fromList(utf8.encode('salt')), 4096, 32)!),
          'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
        );
        final emptyDart = await DartPbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: 1,
          bits: 256,
        ).deriveKeyFromPassword(password: '', nonce: Uint8List(0));
        expect(
          _hex(pbkdf2Native('', Uint8List(0), 1, 32)!),
          _hex(await emptyDart.extractBytes()),
        );
      },
      skip: pbkdf2IsNative ? false : 'no OpenSSL on this machine',
    );
  });

  group('WebTabGuard IO no-op', () {
    test('reports single active tab and ignores lifecycle calls on IO', () async {
      final guard = WebTabGuard();
      var notifications = 0;
      guard.addListener(() => notifications++);

      expect(guard.takenOver, isFalse);
      expect(guard.anotherTabActive, isFalse);

      await guard.start();
      expect(guard.takenOver, isFalse);
      expect(guard.anotherTabActive, isFalse);

      guard.takeOver();
      expect(guard.takenOver, isFalse);
      expect(guard.anotherTabActive, isFalse);
      expect(notifications, 0);

      guard.dispose();
    });
  });
}
