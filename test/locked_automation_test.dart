import 'package:flutter_test/flutter_test.dart';
import 'package:notes/automations/automation.dart';
import 'package:notes/automations/automation_service.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/data/task_repository.dart';
import 'package:notes/events/event_bus.dart';

class _Editor implements NoteEditorHandle {
  final String title;
  final List<String> lines;
  bool readLines = false;
  _Editor(this.title, this.lines);

  @override
  Future<void> get ready async {}
  @override
  Future<void> saveNow() async {}
  @override
  String get noteTitle => title;
  @override
  Future<List<String>> pdfTextLines() async {
    readLines = true;
    return lines;
  }

  @override
  Future<String?> exportPdfTo(String path) async => null;
}

void main() {
  setUpAll(AppDatabase.initFfi);

  test('automations suppress onEvent, scanTodos, scanForDates, and RuleRunner.run for locked notes', () async {
    final db = await AppDatabase.open(path: ':memory:');
    addTearDown(db.close);
    final notes = NoteRepository(db);
    final tasks = TaskRepository(db);
    final bus = EventBus();
    final service = AutomationService(notes, tasks, bus: bus, now: () => DateTime(2026, 5, 1, 9));
    await service.load();

    await service.add(const Automation(
      id: 'r-open',
      event: AutomationEvent.noteOpened,
      action: AutomationAction.starNote,
    ));
    await service.add(const Automation(
      id: 'r-close',
      event: AutomationEvent.noteClosed,
      action: AutomationAction.starNote,
    ));
    await service.add(const Automation(
      id: 'r-trigger',
      event: AutomationEvent.triggerPressed,
      action: AutomationAction.starNote,
      params: {'trigger': '1'},
    ));
    await service.add(const Automation(
      id: 'r-todo',
      event: AutomationEvent.todoFound,
      action: AutomationAction.addTask,
      params: {'text': '{todo}'},
    ));
    await service.add(const Automation(
      id: 'r-date',
      event: AutomationEvent.dateFound,
      action: AutomationAction.addTask,
      params: {'text': '{date}'},
    ));

    final lockedId = await notes.createNote(title: 'Locked Note');
    final data = (await notes.loadNote(lockedId))!;
    data.documentText = 'TODO: secret task\n- [ ] another secret';
    await notes.saveNote(data);
    await db.update('notes', {'lock_mode': 1}, where: 'id = ?', whereArgs: [lockedId]);

    final editor = _Editor('Locked Note', const ['Deadline: 2026-06-15']);

    await bus.emit(AppEvent(AutomationEvent.noteOpened.name, noteId: lockedId, title: 'Locked Note', editor: editor));
    await bus.emit(AppEvent(AutomationEvent.noteClosed.name, noteId: lockedId, title: 'Locked Note', editor: editor));
    await bus.emit(AppEvent(AutomationEvent.triggerPressed.name, noteId: lockedId, title: 'Locked Note', editor: editor, data: const {'trigger': 1}));

    expect(await service.runner.run(AutomationEvent.noteOpened, noteId: lockedId, title: 'Locked Note', editor: editor), isEmpty);
    expect(await service.scanTodos(lockedId, title: 'Locked Note'), isEmpty);

    final report = await service.scanForDates(editor, noteId: lockedId);
    expect(report.found, 0);
    expect(report.results, isEmpty);
    expect(editor.readLines, isFalse);

    final row = (await db.query('notes', columns: ['favorite'], where: 'id = ?', whereArgs: [lockedId])).single;
    expect(row['favorite'], 0);
    expect(await tasks.listTasks(), isEmpty);
    for (final id in ['r-open', 'r-close', 'r-trigger', 'r-todo', 'r-date']) {
      expect(service.log.runsOf(id), isEmpty);
    }

    // Confirm an unlocked note still runs normally.
    final openId = await notes.createNote(title: 'Open Note');
    await bus.emit(AppEvent(AutomationEvent.noteOpened.name, noteId: openId, title: 'Open Note'));
    final openRow = (await db.query('notes', columns: ['favorite'], where: 'id = ?', whereArgs: [openId])).single;
    expect(openRow['favorite'], 1);
  });
}
