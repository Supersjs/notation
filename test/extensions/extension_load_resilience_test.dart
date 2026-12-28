import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/extensions/extension_manifest.dart';
import 'package:notes/extensions/extension_service.dart';
import '../support/temp_dir.dart';

String _manifest(String id, {String version = '1.0.0', List<String> permissions = const ['note.read']}) => jsonEncode({
      'id': id,
      'name': 'Ext $id',
      'version': version,
      'permissions': permissions,
      'tools': [
        {'id': 't', 'title': 'Tool'},
      ],
    });

const _script = "notation.tool('t', (ctx) => ctx.text);";

void main() {
  late Directory dir;
  late Map<String, String> settings;

  ExtensionService make() => ExtensionService(
        (k) async => settings[k],
        (k, v) async => settings[k] = v,
        directory: () async => Directory('${dir.path}/extensions'),
      );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ext_resilience');
    settings = {};
  });

  tearDown(() => deleteTree(dir));

  test('corrupt stateKey keeps extensions disabled and refuses to overwrite saved state', () async {
    final s1 = make();
    await s1.installSource(_manifest('alpha'), _script);
    await s1.setEnabled('alpha', true);
    await s1.setGranted('alpha', ExtensionPermission.noteRead, true);

    const corrupt = '{not valid json';
    settings[ExtensionService.stateKey] = corrupt;

    final s2 = make();
    await s2.load();
    expect(s2.byId('alpha')!.enabled, isFalse);
    expect(s2.byId('alpha')!.granted, isEmpty);

    await s2.setEnabled('alpha', true);
    await s2.setGranted('alpha', ExtensionPermission.noteRead, true);
    await s2.installSource(_manifest('beta'), _script);
    expect(settings[ExtensionService.stateKey], corrupt);
  });

  test('malformed entries in revokedKey and originKey do not wipe valid entries', () async {
    final s1 = make();
    await s1.installSource(_manifest('alpha'), _script, fromStore: 'store.example');
    await s1.installSource(_manifest('beta'), _script, fromStore: 'store.example');
    await s1.setEnabled('alpha', true);
    await s1.setEnabled('beta', true);

    settings[ExtensionService.revokedKey] = jsonEncode({
      'bad.store': 'not-a-list',
      'store.example': [
        42,
        {'id': 'INVALID ID!'},
        {'id': 'alpha', 'versions': ['1.0.0']},
      ],
    });
    settings[ExtensionService.originKey] = jsonEncode({
      'alpha': 'store.example',
      'beta': 'store.example',
      'bad-num': 123,
    });

    final s2 = make();
    await s2.load();
    expect(s2.isRevoked('alpha'), isTrue);
    expect(s2.byId('alpha')!.enabled, isFalse);
    expect(s2.isRevoked('beta'), isFalse);
    expect(s2.byId('beta')!.enabled, isTrue);
    expect(s2.isFromStore('bad-num'), isFalse);
  });

  test('corrupt revokedKey fails closed for store extensions while keeping local extensions enabled', () async {
    final s1 = make();
    await s1.installSource(_manifest('store-ext'), _script, fromStore: 'store.example');
    await s1.installSource(_manifest('local-ext'), _script);
    await s1.setEnabled('store-ext', true);
    await s1.setEnabled('local-ext', true);

    settings[ExtensionService.revokedKey] = '{broken json';

    final s2 = make();
    await s2.load();
    expect(s2.byId('store-ext')!.enabled, isFalse);
    expect(s2.byId('local-ext')!.enabled, isTrue);

    await s2.setEnabled('store-ext', true);
    expect(s2.byId('store-ext')!.enabled, isFalse);
  });
}
