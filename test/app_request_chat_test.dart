import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/ai_prompt.dart';
import 'package:notes/ai/ai_service.dart';
import 'package:notes/ai/assistant_chat.dart';
import 'package:notes/ai/document_index.dart';
import 'package:notes/ai/note_agent.dart';
import 'package:notes/ai/text_provider.dart';
import 'package:notes/extensions/extension_host.dart';
import 'package:notes/extensions/extension_manifest.dart';

/// Answers with [replies], one a request, and keeps which tools it was given.
class _Model extends ChangeNotifier implements TextModelProvider, ContextSized, ToolCalling {
  _Model(this.replies);
  final List<AiToolReply> replies;
  final prompts = <AiPrompt>[];
  final given = <Set<String>>[];

  @override
  int get contextChars => 48000;
  @override
  String get id => 'fake';
  @override
  String get label => 'Fake';
  @override
  String get description => '';
  @override
  ProviderState get state => ProviderState.ready;
  @override
  String? get reason => null;
  @override
  Future<void> prepare() async {}
  @override
  Future<String> complete(AiPrompt prompt, {int maxTokens = 256, void Function(String partial)? onPartial, AiCancel? cancel}) async => 'Done.';
  @override
  Future<AiToolReply> completeWithTools(AiPrompt prompt, List<AiToolSpec> tools, {int maxTokens = 256, void Function(String partial)? onPartial, AiCancel? cancel}) async {
    prompts.add(prompt);
    given.add({for (final t in tools) t.name});
    return replies.isEmpty ? const AiToolReply('Done.') : replies.removeAt(0);
  }
}

class _Api extends ExtensionApi {
  final did = <String>[];

  @override
  Future<Map<String, Object?>> note() async => {'title': 'Cells', 'text': 'A cell is small.'};
  @override
  Future<void> addTags(List<String> tags) async => did.add('tag ${tags.join(',')}');
  @override
  Future<String> addReminder(String text, String at, {String repeat = 'once', bool aboutNote = false}) async {
    did.add('remind $text $at');
    return 'r';
  }

  @override
  Future<String?> noteName(String id) async => const {'id-old': 'Old draft', 'id-cells': 'Cells'}[id];
  @override
  Future<void> trashNote(String id) async => did.add('trash $id');
  @override
  Future<void> restoreNote(String id) async => did.add('restore $id');

  @override
  Future<void> addTask(String title, {String? due}) async => did.add('task $title');
}

AiToolReply _c(String name, [Map<String, Object?> args = const {}]) => AiToolReply('', [AiToolCall('1', name.replaceAll('.', '_'), args)]);

(AssistantChat, _Api, _Model) _chat(List<AiToolReply> replies) {
  final model = _Model(replies), api = _Api();
  final chat = AssistantChat(
    ai: AiService(providers: [model]),
    index: () async => DocumentIndex(chunkText('Page 1', 0, 'A cell is small.')),
    agent: NoteAgent(api: api),
    openNote: 'open',
    granted: const {ExtensionPermission.remindersManage, ExtensionPermission.tasks, ExtensionPermission.tasksManage, ExtensionPermission.noteWrite, ExtensionPermission.calendarManage, ExtensionPermission.notesManage, ExtensionPermission.notesDelete},
  );
  return (chat, api, model);
}

void main() {
  test('what the request names is at hand from the first round; the rest stays in its group', () async {
    final (chat, api, model) = _chat([_c('reminders.add', {'text': 'Lab coat', 'at': '2030-01-02T08:00'})]);
    await chat.ask('Remind me tomorrow at 8 to bring my lab coat.');
    expect(model.given.first, contains('reminders_add'));
    expect(model.given.last, isNot(contains('pages_delete')));
    expect(model.given.last, isNot(contains('clipboard_write')), reason: 'using it does not open the whole group');
    expect(api.did, ['remind Lab coat 2030-01-02T08:00']);
  });

  test('a task is not taken for the reminder that was asked for', () async {
    final (chat, api, _) = _chat([
      _c('tasks.add', {'title': 'Lab coat', 'due': '2030-01-02'}),
      _c('reminders.add', {'text': 'Lab coat', 'at': '2030-01-02T08:00'}),
    ]);
    await chat.ask('Remind me tomorrow at 8 to bring my lab coat.');
    expect(api.did, ['remind Lab coat 2030-01-02T08:00']);
  });

  test('of two things, the one that was forgotten is done after all', () async {
    final (chat, api, model) = _chat([
      _c('note.addTags', {'tags': ['exam']}),
      const AiToolReply('Done.'),
      _c('reminders.add', {'text': 'Go through it', 'at': '2030-01-02T17:00'}),
      const AiToolReply('The note is tagged and the reminder is set.'),
    ]);
    await chat.ask('Tag this note with exam, and remind me on Friday at 5 pm to go through it.');
    expect(api.did, hasLength(2));
    expect(model.prompts[2].user, contains('reminders.add'));
    expect(chat.messages.last.text, 'The note is tagged and the reminder is set.');
  });

  test('a question about the own tasks and calendar has the tools that read them', () async {
    final (chat, _, model) = _chat([const AiToolReply('Nothing.')]);
    await chat.ask('What is in my calendar tomorrow?');
    expect(model.given.first, contains('calendar_events'));
    final (other, _, plain) = _chat([const AiToolReply('Small.')]);
    await other.ask('What is a cell?');
    expect(plain.given.first, isNot(contains('calendar_events')));
  });

  test('a task goes to the tasks of the app, not twice', () async {
    final (chat, api, _) = _chat([
      _c('note.insertText', {'text': '- [ ] buy pens', 'at': 'end'}),
      _c('tasks.add', {'title': 'buy pens'}),
      _c('note.insertText', {'text': '- [ ] buy pens', 'at': 'end'}),
    ]);
    await chat.ask('Add a task to buy pens.');
    expect(api.did, ['task buy pens']);
    expect(chat.messages.last.steps.where((s) => s.state == AgentStepState.done), hasLength(1));
  });

  test('"bring it back" is the note that was put away, and the step says its name', () async {
    final (chat, api, model) = _chat([
      _c('notes.trash', {'id': 'id-old'}),
      const AiToolReply('It is in the trash.'),
      _c('notes.restore', {'id': 'id-cells'}),
      _c('notes.restore', {'id': 'id-old'}),
      const AiToolReply('It is back.'),
    ]);
    await chat.ask('Delete my note called Old draft.');
    expect(chat.messages.last.steps.single.action.summary, 'Put the note "Old draft" in the trash');
    await chat.ask('Oh no, I still need it. Bring it back.');
    expect(model.prompts.last.history.map((t) => t.text).join(), contains('(id id-old)'));
    expect(api.did, ['trash id-old', 'restore id-old']);
  });
}
