import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../data/app_secure_storage.dart';
import 'device_trust.dart';
import 'sync_diag.dart';
import 'sync_keys.dart' show DeviceIdentity;

/// A device that is part of the profile: the other devices accept it because its public key is on their list, and it proves it
/// owns the matching private key (its *device secret*) each time it connects.
class PairedDevice {
  final String id;
  final String name;
  final Uint8List publicKey;

  /// When it was added to the profile (ms since the epoch).
  final int addedAt;

  /// When it was taken out of the profile, if it was. A device that is put back later has a later [addedAt].
  final int? removedAt;

  /// When the device was given its [name] (0: when it was added): of two names for one device, the later one is its name.
  final int namedAt;

  /// The device on the list that said yes to this one, and its signature (see [DeviceApproval]); null for a device that was added on
  /// this device itself or before approvals existed.
  final String? approvedBy;
  final Uint8List? approval;

  /// This device signed in with the recovery key (nobody said yes on a device of the profile); it is *pending* for a week, until a device
  /// of the profile approves it (see `CloudSignIn.pending`).
  final bool recovery;

  /// A browser on a computer that may not be the person's, connected for a while only: it is never given the cloud accounts.
  final bool visitor;

  /// This device does not count the entry as one of the profile until a person says yes (see [DeviceBook.held]). Only kept here, never
  /// told to other devices nor taken from them.
  final bool held;

  const PairedDevice({required this.id, required this.name, required this.publicKey, required this.addedAt, this.removedAt, this.namedAt = 0, this.approvedBy, this.approval, this.recovery = false, this.visitor = false, this.held = false});

  /// It was taken out of the profile (and not added again since).
  bool get takenOut => removedAt != null && addedAt <= removedAt!;

  bool get active => !takenOut && !held;

  PairedDevice _with({String? name, int? removedAt, int? namedAt, int? addedAt, String? approvedBy, Uint8List? approval, bool? recovery, bool? visitor, bool? held}) => PairedDevice(
        id: id,
        name: name ?? this.name,
        publicKey: publicKey,
        addedAt: addedAt ?? this.addedAt,
        removedAt: removedAt ?? this.removedAt,
        namedAt: namedAt ?? this.namedAt,
        approvedBy: approvedBy ?? this.approvedBy,
        approval: approval ?? this.approval,
        recovery: recovery ?? this.recovery,
        visitor: visitor ?? this.visitor,
        held: held ?? this.held,
      );

  PairedDevice removed(int at) => _with(removedAt: at);

  /// This device with [approver]'s approval on it.
  Future<PairedDevice> approvedWith(DeviceIdentity approver) async => _with(approvedBy: approver.id, approval: await DeviceApproval.sign(approver, id, publicKey, addedAt));

  /// The same device marked as one that signed in with the recovery key.
  PairedDevice asRecovery() => _with(recovery: true);

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'key': base64.encode(publicKey),
        'added': addedAt,
        if (removedAt != null) 'removed': removedAt,
        if (namedAt != 0) 'named': namedAt,
        if (approvedBy != null && approval != null) 'by': approvedBy,
        if (approvedBy != null && approval != null) 'ok': base64.encode(approval!),
        if (recovery) 'rec': true,
        if (visitor) 'visit': true,
      };

  static PairedDevice? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'], key = j['key'], added = j['added'];
    if (id is! String || name is! String || key is! String || added is! int) return null;
    try {
      final bytes = base64.decode(key);
      if (bytes.length != 32) return null;
      return PairedDevice(id: id, name: name, publicKey: Uint8List.fromList(bytes), addedAt: added, removedAt: j['removed'] as int?, namedAt: j['named'] is int ? j['named'] as int : 0, approvedBy: j['by'] is String && j['ok'] is String ? j['by'] as String : null, approval: j['by'] is String && j['ok'] is String ? Uint8List.fromList(base64.decode(j['ok'] as String)) : null, recovery: j['rec'] == true, visitor: j['visit'] == true);
    } on FormatException {
      return null;
    }
  }
}

/// The devices of the profile, as this device knows them. It is kept in the settings and is itself synced: a device that joins is
/// told of the others by the one that let it in, and the others hear of it at their next sync.
class DeviceBook {
  static const settingKey = 'sync_devices';

  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String value) _write;

  DeviceBook(this._read, this._write);

  final Map<String, PairedDevice> _devices = {};

  /// Everything on the list, also devices that were removed (the removal is told to the others).
  List<PairedDevice> get all => List.unmodifiable(_devices.values);

  /// What other devices are told of the list: everything but the devices that are [held] here (the removal of one is told).
  List<PairedDevice> get published => [for (final d in _devices.values) if (!d.held || d.takenOut) d];

  /// The devices that wait for a person's yes on this device: they came in on the word of a device that has since been taken out, and a
  /// device that knows of that removal does not have them on its list. (Someone who holds a stolen device can add another one with it, on
  /// a device that has not heard of the removal yet.) Until the yes ([approve]) they are not met, synced with or given a new secret.
  List<PairedDevice> get held => [for (final d in _devices.values) if (d.held && !d.takenOut) d];

  /// The devices that are part of the profile.
  List<PairedDevice> get active => [for (final d in _devices.values) if (d.active) d];

  PairedDevice? find(String id) {
    final d = _devices[id];
    return d != null && d.active ? d : null;
  }

  Future<void> load() async {
    _devices.clear();
    final text = await _read(settingKey);
    if (text == null) return;
    try {
      for (final j in jsonDecode(text) as List) {
        final d = PairedDevice.fromJson(j);
        if (d != null) _devices[d.id] = (j as Map)['held'] == true ? d._with(held: true) : d;
      }
      syncDiag('book loaded: ${describe()}');
    } on FormatException {
      syncDiag('book unreadable, treated as empty');
      // an unreadable list is an empty one: the devices are paired again
    }
  }

  Future<void> _save() => _write(settingKey, jsonEncode([for (final d in _devices.values) {...d.toJson(), if (d.held) 'held': true}]));

  /// One line with every device on the list: id, name, start of the key, active or removed.
  String describe() => [
    for (final d in _devices.values)
      '${d.id}(${d.name},${keyTag(d.publicKey)},${d.active ? 'on' : d.takenOut ? 'removed' : 'held'})',
  ].join(' ');

  Future<void> add(PairedDevice device) async {
    final old = _devices[device.id];
    syncDiag(
      'book add ${device.id} (${device.name}) key ${keyTag(device.publicKey)}${old == null
          ? ''
          : old.publicKey.length == device.publicKey.length && _same(old.publicKey, device.publicKey)
          ? ' (same key as before)'
          : ' REPLACES key ${keyTag(old.publicKey)}'}',
    );
    _devices[device.id] = device;
    await _save();
  }

  Future<void> remove(String id, int at) async {
    final d = _devices[id];
    if (d == null) return;
    syncDiag('book remove $id (${d.name})');
    _devices[id] = d.removed(at);
    await _save();
  }

  /// The device [id] has a new name (given at [at]): the others take it at the next merge of the lists.
  Future<void> rename(String id, String name, int at) async {
    final d = _devices[id];
    if (d == null || d.name == name) return;
    _devices[id] = d._with(name: name, namedAt: at);
    await _save();
  }

  Future<void> clear() async {
    syncDiag('book cleared (had: ${describe()})');
    _devices.clear();
    await _save();
  }

  /// Whether the entry [t] carries the approval of a device that is on this list (see [DeviceApproval]).
  Future<bool> _approved(PairedDevice t) async {
    final by = t.approvedBy, sig = t.approval;
    if (by == null || sig == null || by == t.id) return false;
    final approver = find(by);
    if (approver == null) return false;
    return DeviceApproval.verify(approver.publicKey, t.id, t.publicKey, t.addedAt, sig);
  }

  /// Why the device [d] on this list has nobody left to stand for it: the id of the device that was taken out and on whose word it came
  /// in (itself, or the device that approved the one that approved it, and so on), '' when the approvals only lead in a circle, or null
  /// when there is nothing to doubt: an approver that is this device, or that the device [from] is or has on its list [theirs], stands.
  String? _doubt(PairedDevice d, Map<String, PairedDevice> theirs, String from, String? self) {
    final seen = {d.id};
    var at = d;
    while (true) {
      final by = at.approvedBy;
      final next = by == null ? null : _devices[by];
      if (next == null) return null; // (added by a person here, before approvals existed, or by one this device never knew)
      if (next.takenOut) return next.id;
      if (next.id == self || next.id == from || (theirs[next.id]?.active ?? false)) return null;
      if (!seen.add(next.id)) return '';
      at = next;
    }
  }

  /// Looks at the devices here with the whole list [theirs] of the device [from], after it was merged: one whose approval leads to a device
  /// that was taken out is held when [from] knows of that removal and does not list the device. The device that took the other one out has
  /// every device the person can see there on its list (and signs for them anew, see [vouchFor]). Returns whether anything changed.
  Future<bool> _holdDoubtful(Map<String, PairedDevice> theirs, String from, String? self) async {
    var changed = false;
    for (final d in _devices.values.toList()) {
      if (d.takenOut || d.id == from || d.id == self) continue;
      final t = theirs[d.id];
      if (d.held || (_devices[d.approvedBy]?.takenOut ?? false)) {
        // (another device stands for it now: the one that took its approver out, or one where a person said yes)
        if (t != null && t.active && t.addedAt == d.addedAt && t.approvedBy != d.approvedBy && _same(t.publicKey, d.publicKey) && await _approved(t)) {
          _devices[d.id] = d._with(approvedBy: t.approvedBy, approval: t.approval, held: false);
          changed = true;
          continue;
        }
      }
      if (d.held || t != null) continue;
      final cause = _doubt(d, theirs, from, self);
      if (cause == null || (cause.isNotEmpty && !(theirs[cause]?.takenOut ?? false))) continue;
      syncDiag('book merge: HOLDING ${d.id} (${d.name}): it came in through ${cause.isEmpty ? 'devices that only approved each other' : '$cause, which was taken out'}, and $from does not list it');
      _devices[d.id] = d._with(held: true);
      changed = true;
    }
    return changed;
  }

  /// This device took [removed] out: it signs for the devices that [removed] had approved and that stay on the list here, where the
  /// person sees them, so that the others do not doubt them (see [held]).
  Future<void> vouchFor(String removed, DeviceIdentity me) async {
    var changed = false;
    for (final d in _devices.values.toList()) {
      if (d.approvedBy != removed || !d.active || d.id == me.id) continue;
      _devices[d.id] = await d.approvedWith(me);
      changed = true;
    }
    if (changed) await _save();
  }

  /// Takes in the list of another device of the profile: a removal that is later than the addition is followed, and a device it knows
  /// of that this one does not is added only when it carries the approval of a device that is on this list - a peer that lists a
  /// device is not enough (see [DeviceApproval]). [trusted] is for a list that comes with the person's yes (the device that let this one
  /// in, the devices a recovery key vouched for): there the entries are taken as they are. [from] is the device whose whole list this is
  /// (null: only some entries), [self] this device: what a removal on it leaves in doubt is [held]. Returns whether anything changed.
  Future<bool> merge(Iterable<PairedDevice> theirs, {bool trusted = false, String? from, String? self}) async {
    var changed = false;
    if (from != null) theirs = theirs.toList();
    for (final t in theirs) {
      final mine = _devices[t.id];
      if (mine == null) {
        if (!trusted && t.active && !await _approved(t)) {
          syncDiag('book merge: NOT adding ${t.id} (${t.name}) key ${keyTag(t.publicKey)}: no approval of a device on this list');
          continue;
        }
        syncDiag(
          'book merge: new ${t.id} (${t.name}) key ${keyTag(t.publicKey)}',
        );
        _devices[t.id] = t;
        changed = true;
      } else if (mine.publicKey.length == t.publicKey.length && _same(mine.publicKey, t.publicKey)) {
        // (a device that is put back - it was removed and added again, later - is a new addition like any other)
        final readded = t.addedAt > mine.addedAt && (trusted || !t.active || await _approved(t));
        if (t.addedAt > mine.addedAt && !readded) syncDiag('book merge: NOT taking the later addition of ${t.id} (${t.name}): no approval of a device on this list');
        final newer = readded || (t.removedAt ?? 0) > (mine.removedAt ?? 0) || t.namedAt > mine.namedAt;
        if (newer) {
          final renamed = t.namedAt > mine.namedAt;
          _devices[t.id] = PairedDevice(
            id: t.id,
            name: renamed ? t.name : mine.name,
            publicKey: t.publicKey,
            addedAt: readded ? t.addedAt : mine.addedAt,
            removedAt: (t.removedAt ?? 0) > (mine.removedAt ?? 0) ? t.removedAt : mine.removedAt,
            namedAt: renamed ? t.namedAt : mine.namedAt,
            approvedBy: readded ? t.approvedBy : mine.approvedBy,
            approval: readded ? t.approval : mine.approval,
            recovery: readded ? t.recovery : mine.recovery,
            visitor: mine.visitor || t.visitor,
            held: !readded && mine.held,
          );
          changed = true;
        } else if (mine.approval == null && t.approval != null && t.addedAt == mine.addedAt && await _approved(t)) {
          // (the approval of a device that is on the list already: a recovery device that a device of the profile confirmed)
          _devices[t.id] = mine._with(approvedBy: t.approvedBy, approval: t.approval);
          changed = true;
        }
        if (t.visitor && !_devices[t.id]!.visitor) {
          _devices[t.id] = _devices[t.id]!._with(visitor: true);
          changed = true;
        }
      } else {
        syncDiag(
          'book merge: NOT taking ${t.id} (${t.name}): key ${keyTag(t.publicKey)} offered, key ${keyTag(mine.publicKey)} is the one on the list',
        );
      }
      // another key under a known id is not taken over: the id is already someone's
    }
    if (from != null && await _holdDoubtful({for (final t in theirs) t.id: t}, from, self)) changed = true;
    if (changed) await _save();
    return changed;
  }

  /// Puts the approval of [approver] on the device [id] that is on the list (a device that signed in with the recovery key, or one that is
  /// [held], which a device of the profile confirms): the other devices take the approval at their next merge.
  Future<bool> approve(String id, DeviceIdentity approver) async {
    final d = _devices[id];
    if (d == null || d.takenOut || id == approver.id) return false;
    _devices[id] = (await d.approvedWith(approver))._with(held: false);
    await _save();
    return true;
  }

  static bool _same(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Where the two secrets of this device are kept: the secret of the profile and the device secret. Both stay on the device, in
/// the secure storage of the system.
abstract class SyncKeyStore {
  Future<Uint8List?> profileSecret();
  Future<void> setProfileSecret(Uint8List? value);

  /// The secret the profile had before a device was taken out (see [RotationState]): kept until the devices that were not told of the
  /// new one are, to find them in the old room.
  Future<Uint8List?> previousSecret();
  Future<void> setPreviousSecret(Uint8List? value);
  Future<Uint8List?> deviceSeed();
  Future<void> setDeviceSeed(Uint8List? value);

  /// Who this device is: its id and its secret half together, in ONE entry. (They used to be kept in two places - the seed here,
  /// the id in the settings - and a write that got lost in one of them left an id that another device had accepted with a key that
  /// was not the one it had accepted: every meeting was then refused, for ever.)
  Future<({String id, Uint8List seed})?> deviceIdentity();
  Future<void> setDeviceIdentity(({String id, Uint8List seed})? value);
}

class KeystoreSyncKeys implements SyncKeyStore {
  final FlutterSecureStorage _storage;

  const KeystoreSyncKeys([this._storage = appSecureStorage]);

  /// An entry the keystore cannot open (the browser's one throws when what was written with another key is read) is an absent one: the
  /// device then makes a new identity, and the write replaces the broken entry.
  Future<String?> _read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (e) {
      syncDiag('keystore: $key cannot be read ($e); treated as absent');
      return null;
    }
  }

  Future<Uint8List?> _get(String key) async {
    final v = await _read( key);
    if (v == null) return null;
    try {
      return Uint8List.fromList(base64.decode(v));
    } on FormatException {
      return null;
    }
  }

  Future<void> _put(String key, Uint8List? value) =>
      value == null ? _storage.delete(key: key) : _storage.write(key: key, value: base64.encode(value));

  @override
  Future<Uint8List?> profileSecret() => _get('sync_profile_secret');

  @override
  Future<void> setProfileSecret(Uint8List? value) => _put('sync_profile_secret', value);

  @override
  Future<Uint8List?> previousSecret() => _get('sync_profile_secret_previous');

  @override
  Future<void> setPreviousSecret(Uint8List? value) => _put('sync_profile_secret_previous', value);

  @override
  Future<Uint8List?> deviceSeed() => _get('sync_device_seed');

  @override
  Future<void> setDeviceSeed(Uint8List? value) => _put('sync_device_seed', value);

  @override
  Future<({String id, Uint8List seed})?> deviceIdentity() async {
    final v = await _read('sync_device_identity');
    final dot = v?.indexOf('.') ?? -1;
    if (v == null || dot <= 0) return null;
    try {
      return (
        id: v.substring(0, dot),
        seed: Uint8List.fromList(base64.decode(v.substring(dot + 1))),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> setDeviceIdentity(({String id, Uint8List seed})? value) =>
      value == null
      ? _storage.delete(key: 'sync_device_identity')
      : _storage.write(
          key: 'sync_device_identity',
          value: '${value.id}.${base64.encode(value.seed)}',
        );
}

/// For tests: the same in memory.
class MemorySyncKeys implements SyncKeyStore {
  Uint8List? _secret, _seed, _previous;

  @override
  Future<Uint8List?> previousSecret() async => _previous;

  @override
  Future<void> setPreviousSecret(Uint8List? value) async => _previous = value;

  @override
  Future<Uint8List?> profileSecret() async => _secret;

  @override
  Future<void> setProfileSecret(Uint8List? value) async => _secret = value;

  @override
  Future<Uint8List?> deviceSeed() async => _seed;

  @override
  Future<void> setDeviceSeed(Uint8List? value) async => _seed = value;

  ({String id, Uint8List seed
})? _identity;

  @override
  Future<({String id, Uint8List seed})?> deviceIdentity() async => _identity;

  @override
  Future<void> setDeviceIdentity(({String id, Uint8List seed})? value) async =>
      _identity = value;
}
