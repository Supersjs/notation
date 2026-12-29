import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/document_index.dart';
import 'package:notes/ai/ai_prompt.dart';
import 'package:notes/ai/ai_service.dart';
import 'package:notes/ai/assistant_chat.dart';
import 'package:notes/ai/note_agent.dart';
import 'package:notes/ai/text_provider.dart';
import 'package:notes/extensions/extension_host.dart';
import 'package:notes/screens/assistant_panel.dart';
import 'package:notes/screens/assistant_steps.dart';
import 'package:notes/screens/web_settings.dart';
import 'package:notes/screens/web_view.dart';
import 'package:notes/web_search/web_search.dart';
import 'package:notes/web_search/web_search_settings.dart';

class _Model extends ChangeNotifier implements TextModelProvider {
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
  Future<String> complete(AiPrompt prompt, {int maxTokens = 256, void Function(String partial)? onPartial, AiCancel? cancel}) async => 'An answer.';
}

class _Api extends ExtensionApi {}

/// A model that takes tools and has room: with it, a conversation may use the web.
class _ToolModel extends _Model implements ToolCalling, ContextSized {
  @override
  int get contextChars => 48000;
  @override
  Future<AiToolReply> completeWithTools(AiPrompt prompt, List<AiToolSpec> tools, {int maxTokens = 256, void Function(String partial)? onPartial, AiCancel? cancel}) async => const AiToolReply('An answer.');
}

class _Search extends WebSearch {
  @override
  String get name => 'Wikipedia';
  @override
  bool get costs => false;
  @override
  Future<List<WebHit>> search(String words, {AiCancel? cancel}) async => const [];
  @override
  Future<WebPage> read(WebHit hit, {AiCancel? cancel}) async => WebPage(hit, '', DateTime(2026));
}

/// Settings whose reading ends when the test says so.
class _Settings extends WebSearchSettings {
  bool read = false;

  @override
  WebSearch? get current => read && offered ? _Search() : null;

  void finishReading() {
    read = true;
    notifyListeners();
  }
}

/// A conversation whose state of the web is set by the test.
class _Chat extends AssistantChat {
  _Chat() : super(ai: AiService(providers: [_Model()]), index: () async => DocumentIndex(chunkText('Page 1', 0, 'Eigenvalues.')), agent: NoteAgent(api: _Api(), tools: const []));

  bool offers = true, on = false, working = false;
  WebAsk? card;
  WebProgress? reading;

  @override
  bool get canUseWeb => offers;
  @override
  bool get webOnce => on && offers;
  @override
  set webOnce(bool v) {
    on = v;
    notifyListeners();
  }

  @override
  bool get busy => working;
  @override
  WebAsk? get webAsk => card;
  @override
  WebProgress? get webProgress => reading;

  void changed() => notifyListeners();
}

class _Sent {
  final words = <(String, bool)>[];
  int skipped = 0;

  WebAsk ask({String proposed = 'PageRank eigenvector', String goesTo = 'Wikipedia', bool costs = false, bool nothing = false, String? problem, bool fallback = false, bool freely = false, String? instead}) => WebAsk(
        words: proposed,
        goesTo: goesTo,
        costs: costs,
        nothingFound: nothing,
        problem: problem,
        fallback: fallback,
        canSearchFreely: freely,
        instead: instead,
        searchWeb: (w, {freely = false}) => words.add((w, freely)),
        skipWeb: () => skipped++,
      );
}

Finder _key(String key) => find.byKey(ValueKey(key));

final _source = WebSource(number: 1, title: 'PageRank', site: 'en.wikipedia.org', url: Uri.parse('https://en.wikipedia.org/wiki/PageRank'), readAt: DateTime(2026, 12, 27, 14, 32), used: true);

Future<void> _panel(WidgetTester tester, AssistantChat chat, {Size size = const Size(400, 900), double scale = 1, ThemeData? theme}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: theme,
    builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
    home: Scaffold(body: AssistantPanel(ai: chat.ai, chat: chat, flashcards: false)),
  ));
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tap(_key(key));
  await tester.pump(const Duration(milliseconds: 300));
}

_Chat _asking(WebAsk ask) {
  final chat = _Chat()
    ..messages.addAll([ChatMessage(true, 'Where is this used?'), ChatMessage(false, '')])
    ..working = true
    ..card = ask;
  addTearDown(chat.dispose);
  return chat;
}

void main() {
  testWidgets('words that do not fit the question: a tap puts those of the question in the field, and sends nothing', (tester) async {
    final sent = _Sent();
    await _panel(tester, _asking(sent.ask(proposed: 'SELECT (SQL)', instead: 'greek history')), scale: 2);
    expect(find.text('These words do not seem to fit your question.'), findsOneWidget);
    await _tap(tester, 'web-use-instead');
    expect(tester.widget<TextField>(_key('web-words')).controller!.text, 'greek history');
    expect(_key('web-instead'), findsNothing);
    expect(sent.words, isEmpty);
    await _tap(tester, 'web-search');
    expect(sent.words, [('greek history', false)]);
  });

  testWidgets('the switch: shown when Web can be used, toggled for a screen reader, with its line; else no space for it', (tester) async {
    final semantics = tester.ensureSemantics();
    final chat = _Chat();
    addTearDown(chat.dispose);
    await _panel(tester, chat);
    expect(_key('assistant-web-note'), findsNothing);
    await _tap(tester, 'assistant-web');
    expect(chat.on, isTrue);
    expect(_key('assistant-web-note'), findsOneWidget);
    expect(tester.getSemantics(_key('assistant-web')), isSemantics(isButton: true, hasToggledState: true, isToggled: true));
    chat
      ..offers = false
      ..changed();
    await tester.pump();
    expect(_key('assistant-web'), findsNothing);
    expect(_key('assistant-web-note'), findsNothing);
    semantics.dispose();
  });

  testWidgets('the button comes when the settings are read, and goes when Web is no longer offered', (tester) async {
    final settings = _Settings();
    addTearDown(settings.dispose);
    final chat = AssistantChat(ai: AiService(providers: [_ToolModel()]), index: () async => DocumentIndex(chunkText('Page 1', 0, 'Eigenvalues.')), agent: NoteAgent(api: _Api(), tools: const []))
      ..web = () => settings.current;
    addTearDown(chat.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistantPanel(ai: chat.ai, chat: chat, flashcards: false, webSettings: settings))));
    await tester.pump();
    expect(_key('assistant-web'), findsNothing);
    settings.finishReading();
    await tester.pump();
    await _tap(tester, 'assistant-web');
    expect(chat.webOnce, isTrue);
    settings.offered = false;
    await tester.pump();
    expect(_key('assistant-web'), findsNothing);
    expect(chat.webOnce, isFalse);
  });

  testWidgets('while the card waits no line says the search runs, and Stop is reachable on a phone with the keyboard open', (tester) async {
    final chat = _asking(_Sent().ask());
    final tool = AgentTool(name: 'web.search', usage: 'x', describe: (args) => const AgentAction('Search the web'), run: (api, args) async => '');
    chat.messages.last.steps = [AgentStep(tool, const AgentAction('Search the web'), AgentStepState.running)];
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await _panel(tester, chat, size: const Size(360, 640));
    expect(find.text('Search the web'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(_key('assistant-stop').hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(_key('assistant-stop')).dy, lessThanOrEqualTo(340));
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a narrow phone with large text in the dark: nothing overflows, the lock is a sign', (tester) async {
    final sent = _Sent();
    final chat = _asking(sent.ask(costs: true, goesTo: 'OpenRouter', freely: true))..on = true;
    await _panel(tester, chat, size: const Size(320, 700), scale: 2, theme: ThemeData.dark());
    expect(tester.takeException(), isNull);
    expect(tester.widget(_key('assistant-may-edit')), isA<IconButton>());
    await tester.ensureVisible(_key('web-freely-line'));
    expect(find.textContaining('Each one costs something at OpenRouter.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the words: nothing goes by itself, what stands in the field is sent once, edits stay', (tester) async {
    final sent = _Sent();
    final chat = _asking(sent.ask());
    await _panel(tester, chat);
    await tester.pump(const Duration(seconds: 5));
    expect(sent.words, isEmpty);
    // (Enter in the question field asks nothing of the web)
    await tester.tap(_key('assistant-input'));
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(sent.words, isEmpty);
    await tester.enterText(_key('web-words'), 'eigenvector  centrality');
    chat.changed();
    await tester.pump();
    expect(find.text('eigenvector  centrality'), findsOneWidget);
    await tester.tap(_key('web-search'));
    await tester.tap(_key('web-search'), warnIfMissed: false);
    await tester.pump();
    expect(sent.words, [('eigenvector  centrality', false)]);

    // (a new card shows its own words)
    chat
      ..card = sent.ask(proposed: 'other words', freely: true)
      ..changed();
    await tester.pump();
    expect(find.text('other words'), findsOneWidget);
    await _tap(tester, 'web-search-freely');
    expect(sent.words.last, ('other words', true));
  });

  testWidgets('Enter in the words field searches; an empty field and Don’t search send nothing', (tester) async {
    final sent = _Sent();
    final chat = _asking(sent.ask());
    await _panel(tester, chat);
    expect(_key('web-search-freely'), findsNothing);
    await _tap(tester, 'web-words-clear');
    expect(tester.widget<FilledButton>(_key('web-search')).onPressed, isNull);
    await tester.showKeyboard(_key('web-words'));
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(sent.words, isEmpty);
    await tester.enterText(_key('web-words'), 'a b');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(sent.words, [('a b', false)]);
    chat
      ..card = sent.ask()
      ..changed();
    await tester.pump();
    await _tap(tester, 'web-skip');
    expect(sent.skipped, 1);
    expect(sent.words, hasLength(1));
  });

  testWidgets('characters that cannot be seen are not put into the field', (tester) async {
    expect(visibleWords('page\u200brank\n\u{e0041}\u{e0042} eigen\u202evector'), 'pagerank eigenvector');
    final chat = _asking(_Sent().ask(proposed: 'a\u200b\u{e0073}b'));
    await _panel(tester, chat);
    expect(tester.widget<TextField>(_key('web-words')).controller!.text, 'ab');
  });

  testWidgets('a refusal offers Wikipedia; nothing found offers to search again', (tester) async {
    final sent = _Sent();
    final chat = _asking(sent.ask(problem: 'This model cannot search.', fallback: true));
    await _panel(tester, chat);
    expect(find.text('This model cannot search.'), findsOneWidget);
    expect(find.text('Search Wikipedia'), findsOneWidget);
    expect(sent.words, isEmpty);
    chat
      ..card = sent.ask(nothing: true)
      ..changed();
    await tester.pump();
    expect(find.text('Wikipedia has nothing for these words'), findsOneWidget);
    expect(find.text('Search again'), findsOneWidget);
    expect(find.text('Use my notes only'), findsOneWidget);
    expect(find.text('Web search settings'), findsOneWidget);
  });

  testWidgets('what is read is listed, the earlier search above', (tester) async {
    WebHit hit(String title) => WebHit(title: title, url: Uri.parse('https://example.org/$title'));
    final chat = _asking(_Sent().ask())
      ..card = null
      ..reading = WebProgress('second words', [(hit: hit('Two'), state: WebReadState.reading), (hit: hit('Three'), state: WebReadState.waiting)], [
        WebProgress('first words', [(hit: hit('One'), state: WebReadState.read)]),
      ]);
    chat.messages.last.webBy = 'Wikipedia';
    await _panel(tester, chat, size: const Size(320, 900), scale: 2);
    expect(find.text('Searched for “first words”'), findsOneWidget);
    expect(find.text('Searched Wikipedia for “second words”'), findsOneWidget);
    expect(find.textContaining('Not read yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an answer: notes and web apart, the words under the fold line, a link and a page only after the server is shown', (tester) async {
    final answer = ChatMessage(false, 'Ranks are an eigenvector [W1]. [elsewhere](https://evil.example/x) ![p](https://evil.example/p.png)')
      ..web = [_source]
      ..webBy = 'Wikipedia'
      ..webSearches = ['PageRank eigenvector'];
    final chat = _Chat()..messages.addAll([ChatMessage(true, 'Where?'), answer]);
    addTearDown(chat.dispose);
    await _panel(tester, chat);
    expect(find.text('From the web'), findsOneWidget);
    expect(find.text('Searched Wikipedia, read 1 page'), findsOneWidget);
    expect(find.text('“PageRank eigenvector”'), findsNothing);
    await _tap(tester, 'agent-fold-1');
    expect(find.text('“PageRank eigenvector”'), findsOneWidget);

    expect(_key('remote-image-kept'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    await _tap(tester, 'link-https://evil.example/x');
    expect(_key('open-link'), findsNothing, reason: 'a link of an answer that is no source does nothing');

    await _tap(tester, 'link-web:1');
    expect(find.text('Open en.wikipedia.org?'), findsOneWidget);
    await _tap(tester, 'open-link-cancel');
    await _tap(tester, 'web-open-1-1');
    expect(find.text('https://en.wikipedia.org/wiki/PageRank'), findsOneWidget);
    await _tap(tester, 'open-link-cancel');
  });

  testWidgets('copied and added to a note, a mark of the web says its server', (tester) async {
    final copied = <String>[], added = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final chat = _Chat()..messages.addAll([ChatMessage(true, 'Where?'), ChatMessage(false, 'Ranks [W1].')..web = [_source]]);
    addTearDown(chat.dispose);
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistantPanel(ai: chat.ai, chat: chat, flashcards: false, onAddToNote: (text, target, {title}) => added.add(text)))));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    expect(copied, ['Ranks (en.wikipedia.org).']);
    await _tap(tester, 'assistant-add-1');
    // (the menu grows as it opens)
    await tester.pumpAndSettle();
    await tester.tap(_key('add-target-document'));
    await tester.pumpAndSettle();
    expect(added, ['Ranks ([en.wikipedia.org](https://en.wikipedia.org/wiki/PageRank)).']);
  });

  testWidgets('an old conversation has nothing of the web', (tester) async {
    final chat = _Chat()..messages.addAll([ChatMessage.fromJson({'u': true, 't': 'Q'}), ChatMessage.fromJson({'u': false, 't': 'A'})]);
    addTearDown(chat.dispose);
    await _panel(tester, chat);
    expect(find.text('From the web'), findsNothing);
    expect(_key('agent-fold-1'), findsNothing);
  });

  testWidgets('a question that had Web on shows the button on while it is edited; cancelling puts it back', (tester) async {
    final question = ChatMessage(true, 'Where?')..askedWeb = true;
    final chat = _Chat()..messages.addAll([question, ChatMessage(false, 'There.')]);
    addTearDown(chat.dispose);
    await _panel(tester, chat);
    await _tap(tester, 'assistant-edit');
    expect(chat.on, isTrue);
    await tester.tap(_key('assistant-edit-cancel'));
    await tester.pump();
    expect(chat.on, isFalse);
  });

  testWidgets('a change after reading the web: once or not, with the reason, also for a tool without a permission', (tester) async {
    final chat = _Chat();
    addTearDown(chat.dispose);
    final tool = AgentTool(name: 'x.change', usage: 'x', describe: (args) => const AgentAction('Add a paragraph'), run: (api, args) async => '');
    final message = ChatMessage(false, '')..steps = [AgentStep(tool, const AgentAction('Add a paragraph'), AgentStepState.asking)..afterWeb = true];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistantSteps(chat: chat, message: message, index: 0, done: false, open: false, onToggle: () {}))));
    expect(_key('agent-web-note'), findsOneWidget);
    expect(find.text('Allow once'), findsOneWidget);
    expect(find.text('Don\'t allow'), findsOneWidget);
    expect(_key('agent-allow-chat'), findsNothing);
  });

  testWidgets('the settings: where it searches and whether the button is offered', (tester) async {
    final settings = WebSearchSettings();
    addTearDown(settings.dispose);
    tester.view.physicalSize = const Size(320, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)), child: child!),
      home: Scaffold(body: SingleChildScrollView(child: WebSearchSection(settings: settings))),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('Your AI service cannot search: Wikipedia is used'), findsOneWidget);
    await _tap(tester, 'web-choice-wikipedia');
    expect(settings.choice, WebChoice.wikipedia);
    await _tap(tester, 'web-offered');
    expect(settings.offered, isFalse);
  });
}
