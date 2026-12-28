import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/ai_prompt.dart';
import 'package:notes/ai/openai_provider.dart';
import 'package:notes/sync/caldav_service.dart' show SecretStore;
import 'package:notes/util/request_meter.dart';

class _Secret implements SecretStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
  @override
  Future<void> delete() async => value = null;
}

const _prompt = AiPrompt(system: 'Be brief.', user: 'Summarize this.');
final _answer = 'data: ${jsonEncode({'choices': [{'delta': {'content': 'Done.'}}]})}\n\ndata: [DONE]\n\n';

void main() {
  test('a request made again after "too many" is told of again, and one that is stopped does not go out or get tried again', () async {
    var calls = 0, told = 0;
    final p = OpenAiProvider(
      secret: _Secret(),
      sleep: (_) async {},
      transport: (url, headers, body, cancel) => ++calls == 1 ? Stream.error(refusal('slow', status: 429, retryAfter: const Duration(seconds: 1))) : Stream.value(_answer),
    );
    await p.save(const OpenAiConfig(baseUrl: 'https://a.example/v1', model: 'm1'), 'sk-a');
    expect(await meteringRequests(() async => told++, () => p.complete(_prompt)), 'Done.');
    expect((calls, told), (2, 2));

    calls = told = 0;
    await expectLater(meteringRequests(() async => throw StateError('no more today ${told++}'), () => p.complete(_prompt)), throwsStateError);
    expect((calls, told), (0, 1));
  });

  test('a service changed while the meter waits gets its own key, at its own address', () async {
    final sent = <(String, String?)>[];
    late final OpenAiProvider p;
    p = OpenAiProvider(
      secret: _Secret(),
      transport: (url, headers, body, cancel) {
        sent.add((url.host, headers['Authorization']));
        return Stream.value(_answer);
      },
    );
    await p.save(const OpenAiConfig(baseUrl: 'https://a.example/v1', model: 'm1'), 'sk-a');
    await meteringRequests(() => p.save(const OpenAiConfig(baseUrl: 'https://b.example/v1', model: 'm2'), 'sk-b'), () => p.complete(_prompt));
    expect(sent, [('b.example', 'Bearer sk-b')]);
  });
}
