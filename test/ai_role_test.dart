import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/settings_repository.dart';
import 'package:notes/devicesync/sync_library.dart' show syncedSetting;
import 'package:notes/nativeshare/shared_extras.dart';
import 'package:notes/review/ai_role.dart';
import 'package:notes/review/course.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(AppDatabase.initFfi);

  late Database db;
  late SettingsRepository settings;

  setUp(() async {
    db = await AppDatabase.open(path: inMemoryDatabasePath);
    await db.delete('settings');
    settings = SettingsRepository(db);
  });
  tearDown(() => db.close());

  test('the role is the default until one is chosen, and is kept in the settings', () async {
    final roles = AiRoleRepository(settings);
    await roles.load();
    expect(roles.roleOf('f1'), AiRole.youFirst);
    expect(roles.roleOf(null), AiRole.youFirst);
    await roles.save('f1', AiRole.draftFirst);
    expect(roles.roleOf('f1'), AiRole.draftFirst);
    final again = AiRoleRepository(settings);
    await again.load();
    expect(again.roleOf('f1'), AiRole.draftFirst);
    expect(again.roleOf('f2'), AiRole.youFirst);
    roles.dispose();
    again.dispose();
  });

  test('broken or unknown values are the default; fields of a newer version stay', () async {
    await settings.set('course_ai:broken', '{"role":');
    await settings.set('course_ai:list', '[1]');
    await settings.set('course_ai:unknown', '{"role":"somethingNew"}');
    await settings.set('course_ai:number', '{"role":3}');
    await settings.set('course_ai:more', '{"role":"draftFirst","later":1}');
    final roles = AiRoleRepository(settings);
    await roles.load();
    for (final id in ['broken', 'list', 'unknown', 'number']) {
      expect(roles.roleOf(id), AiRole.youFirst, reason: id);
    }
    expect(roles.roleOf('more'), AiRole.draftFirst);
    await roles.save('more', AiRole.youFirst);
    expect(jsonDecode((await settings.get('course_ai:more'))!), {'role': 'youFirst', 'later': 1});
    await roles.save('broken', AiRole.draftFirst);
    expect(roles.roleOf('broken'), AiRole.draftFirst);
    roles.dispose();
  });

  test('a role that came by sync is read, and listeners hear of it', () async {
    final roles = AiRoleRepository(settings);
    await roles.load();
    var heard = 0;
    roles.addListener(() => heard++);
    await settings.setFromSync('course_ai:f1', '{"role":"draftFirst"}', DateTime.now().millisecondsSinceEpoch);
    settings.announceChanged('course_ai:f1');
    for (var i = 0; i < 100 && heard == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(heard, greaterThan(0));
    expect(roles.roleOf('f1'), AiRole.draftFirst);
    roles.dispose();
  });

  test('a note has the role of the nearest course around its folder', () async {
    const parents = <String, String?>{'maths': null, 'sheets': 'maths', 'week1': 'sheets', 'other': null, 'seminar': 'maths', 'a': 'b', 'b': 'a'};
    const courses = {'maths', 'seminar'};
    expect(courseFolderOf('maths', parents, courses), 'maths');
    expect(courseFolderOf('week1', parents, courses), 'maths');
    expect(courseFolderOf('seminar', parents, courses), 'seminar', reason: 'the nearest');
    expect(courseFolderOf('other', parents, courses), isNull);
    expect(courseFolderOf(null, parents, courses), isNull);
    expect(courseFolderOf('a', parents, courses), isNull, reason: 'folders in a circle');
    expect(courseFolderOf('a', parents, {'b'}), 'b');

    final roles = AiRoleRepository(settings);
    await roles.save('maths', AiRole.draftFirst);
    // (a role kept for a folder that is no course does not count)
    await roles.save('other', AiRole.draftFirst);
    expect(roles.roleIn('week1', parents, courses), AiRole.draftFirst);
    expect(roles.roleIn('seminar', parents, courses), AiRole.youFirst);
    expect(roles.roleIn('other', parents, courses), AiRole.youFirst);
    roles.dispose();
  });

  test('the role travels to the person\'s devices, not to those a course is shared with', () async {
    expect(syncedSetting('course_ai:f1'), isTrue);
    final courses = CourseRepository(settings);
    await courses.save(const Course(folderId: 'f1', term: 'Autumn 2026'));
    final roles = AiRoleRepository(settings);
    await roles.save('f1', AiRole.draftFirst);
    final owner = SharedExtras(db: db, settings: settings, root: 'f1', gives: true);
    expect((await owner.outgoing()).map((s) => s.key), ['courseshare:f1']);
    expect(owner.accepts('course_ai:f1'), isFalse);
    expect(SharedExtras(db: db, settings: settings, root: 'f1', gives: false).accepts('course_ai:f1'), isFalse);
    courses.dispose();
    roles.dispose();
  });
}
