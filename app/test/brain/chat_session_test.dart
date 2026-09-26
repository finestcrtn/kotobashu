import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/chat_session.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';

class FakeClient extends LlmClient {
  FakeClient() : super(baseUrl: 'http://fake');
  final List<List<Map<String, dynamic>>> calls = [];
  List<String> streamChunks = ['Hel', 'lo ', 'world'];
  List<ChatStep> steps = const [];
  bool shouldThrowOnStream = false;
  bool throwAfterFirstChunk = false;

  @override
  Future<ChatStep> step({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    void Function(String textDelta)? onText,
  }) async {
    calls.add(messages);
    final step =
        steps.isEmpty ? const ChatStep(text: 'Hello world', toolCalls: []) : steps.first;
    if (step.text.isNotEmpty && onText != null) onText(step.text);
    return step;
  }

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    calls.add(messages);
    return 'Hello world';
  }

  @override
  Stream<String> chatCompletionStream({
    required List<Map<String, dynamic>> messages,
    String? modelOverride,
  }) async* {
    calls.add(messages);
    if (shouldThrowOnStream) {
      throw StateError('stream boom');
    }
    for (var i = 0; i < streamChunks.length; i++) {
      if (throwAfterFirstChunk && i >= 1) {
        throw StateError('mid-stream boom');
      }
      yield streamChunks[i];
    }
  }
}

void main() {
  test('send appends user and assistant messages; system preserved', () async {
    final client = FakeClient();
    final session = ChatSession(
      client: client,
      systemPrompt: 'teacher',
    );

    final reply = await session.send('hello');

    expect(reply, 'Hello world');
    expect(client.calls, hasLength(1));
    final sent = client.calls.single;
    expect(sent.first, {'role': 'system', 'content': 'teacher'});
    expect(sent[1], {'role': 'user', 'content': 'hello'});
    // assistant not included at request time
    expect(sent, hasLength(2));

    expect(session.messages, hasLength(2));
    expect(session.messages[1], {'role': 'assistant', 'content': 'Hello world'});
  });

  test('reset clears history but keeps client', () async {
    final client = FakeClient();
    final session = ChatSession(client: client, systemPrompt: 'teacher');
    await session.send('hello');
    session.reset();
    expect(session.messages, isEmpty);

    await session.send('again');
    expect(client.calls, hasLength(2));
    // second request only has the new user message
    expect(client.calls[1].where((m) => m['role'] == 'user').toList(), [
      {'role': 'user', 'content': 'again'}
    ]);
  });

  test('stream persists full reply after consumption', () async {
    final client = FakeClient();
    final session = ChatSession(client: client);

    final chunks = <String>[];
    await for (final chunk in session.sendStream('hi')) {
      chunks.add(chunk);
    }

    expect(chunks.join(), 'Hello world');
    final assistant = session.messages.last;
    expect(assistant['role'], 'assistant');
    expect(assistant['content'], 'Hello world');
  });

  test('stream error leaves no partial assistant message', () async {
    final client = FakeClient()..shouldThrowOnStream = true;
    final session = ChatSession(client: client);

    await expectLater(
      session.sendStream('hi').toList(),
      throwsA(isA<StateError>()),
    );

    // user message stored, no partial assistant
    expect(session.messages, [
      {'role': 'user', 'content': 'hi'}
    ]);
  });

  test('mid-stream error after chunks leaves no partial assistant', () async {
    final client = FakeClient()
      ..streamChunks = ['Hel', 'lo ', 'world']
      ..throwAfterFirstChunk = true;
    final session = ChatSession(client: client);

    await expectLater(
      session.sendStream('hi').toList(),
      throwsA(isA<StateError>()),
    );

    // the buffer was never committed because the stream never completed
    expect(session.messages, [
      {'role': 'user', 'content': 'hi'}
    ]);
  });

  group('step (tool loop)', () {
    test('sendStep appends the user message and runs exactly one step',
        () async {
      final client = FakeClient()..steps = [
        const ChatStep(text: 'こんにちは', toolCalls: []),
      ];
      final session = ChatSession(client: client, systemPrompt: 'teacher');

      final step = await session.sendStep('hello');

      expect(step.text, 'こんにちは');
      expect(client.calls, hasLength(1));
      final sent = client.calls.single;
      expect(sent.first, {'role': 'system', 'content': 'teacher'});
      expect(sent[1], {'role': 'user', 'content': 'hello'});
      expect(session.messages, [
        {'role': 'user', 'content': 'hello'},
      ]);
    });

    test('preload is folded into the request user message, not history',
        () async {
      final client = FakeClient()..steps = [
        const ChatStep(text: 'こんにちは', toolCalls: []),
      ];
      final session = ChatSession(client: client, systemPrompt: 'teacher');

      await session.sendStep('zebra', preload: '<b>zebra data</b>');

      final sent = client.calls.single;
      expect(sent.last['content'], '<b>zebra data</b>\n\nzebra');
      // History keeps the clean text (no preload leak into later requests).
      expect(session.messages.last, {'role': 'user', 'content': 'zebra'});
    });

    test('continueStep adds no user message', () async {
      final client = FakeClient()..steps = [
        const ChatStep(text: '', toolCalls: []),
      ];
      final session = ChatSession(client: client);

      await session.sendStep('hello');
      await session.continueStep();

      expect(client.calls, hasLength(2));
      // The follow-up request contains system + the single user message.
      expect(client.calls[1].where((m) => m['role'] == 'user'), hasLength(1));
    });

    test('recordToolTurn appends an assistant tool_calls + tool pair', () async {
      final client = FakeClient();
      final session = ChatSession(client: client, systemPrompt: 'teacher');
      await session.sendStep('hello');

      session.recordToolTurn(
        const [
          ChatToolCall(id: 'c1', name: 'lookup_grammar', arguments: '{"q":"は"}'),
        ],
        const ['RESULT'],
      );

      expect(session.messages, hasLength(3));
      expect(session.messages[1]['role'], 'assistant');
      expect((session.messages[1]['tool_calls'] as List), hasLength(1));
      expect(session.messages[2], {
        'role': 'tool',
        'tool_call_id': 'c1',
        'content': 'RESULT',
      });
    });

    test('recordReply appends the final assistant message', () async {
      final client = FakeClient();
      final session = ChatSession(client: client);
      await session.sendStep('hello');

      session.recordReply('おはようございます。');

      expect(session.messages.last, {
        'role': 'assistant',
        'content': 'おはようございます。',
      });
    });

    test('truncateTo rolls a turn back and is a no-op at messageCount', () {
      final client = FakeClient();
      final session = ChatSession(client: client);
      session.loadContext([
        {'role': 'user', 'content': 'a'},
        {'role': 'assistant', 'content': 'b'},
      ]);
      final before = session.messageCount;

      session.loadContext([
        ...session.messages,
        {'role': 'user', 'content': 'c'},
        {'role': 'assistant', 'content': 'd'},
      ]);
      expect(session.messageCount, before + 2);

      session.truncateTo(before);
      expect(session.messageCount, before);
      expect(session.messages.map((m) => m['content']).toList(), ['a', 'b']);

      session.truncateTo(before); // idempotent
      expect(session.messageCount, before);
    });
  });
}