// The tutor sees the chunk only in the FIRST user message of a chunk's
// conversation; follow-ups are plain text and rely on retained context.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/prompts/prompt_system.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_session.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_chat.dart';

class FakeClient extends LlmClient {
  FakeClient(this.reply) : super(online: true, streaming: false);
  final String reply;
  final List<List<Map<String, dynamic>>> calls = [];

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
    return reply;
  }
}

void main() {
  test('first message includes chunk; follow-up does not repeat it', () async {
    final client = FakeClient('The particle は marks the topic.');
    final tutor = TextTutorChat(
      client,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      systemPrompt: PromptRegistry.textTutorChatBase.replaceAll('{target}', 'Japanese').replaceAll('{native}', 'English'),
    );

    await tutor.ask('What does は do?', chunk: '私は学生です。', initial: true);
    expect(client.calls, hasLength(1));
    final firstMessages = client.calls.first;
    expect(firstMessages.first['role'], 'system');
    expect(firstMessages.first['content'], contains('English'));
    expect(firstMessages.first['content'], contains('Japanese'));
    final firstUser = firstMessages.last['content'] as String;
    expect(firstUser, contains('私は学生です。'));
    expect(firstUser, contains('What does は do?'));
    // No unstamped slot survived.
    expect(firstUser, isNot(contains('{chunk}')));

    await tutor.ask('And です?', chunk: '私は学生です。', initial: false);
    final secondMessages = client.calls[1];
    final secondUser = secondMessages.last['content'] as String;
    expect(secondUser, 'And です?');
    expect(secondUser, isNot(contains('私は学生です。')));
    // The earlier message is still in history, so the model keeps the chunk.
    expect(
      secondMessages.any((m) => (m['content'] as String).contains('私は学生です。')),
      isTrue,
    );
  });

  test(
    'restored context puts the chunk back into the first user turn',
    () async {
      final client = FakeClient('ok');
      final tutor = TextTutorChat(
        client,
        nativeLanguage: 'English',
        targetLanguage: 'Japanese',
        targetCode: 'ja',
        systemPrompt: PromptRegistry.textTutorChatBase.replaceAll('{target}', 'Japanese').replaceAll('{native}', 'English'),
      );
      tutor.restoreContext(const [
        TextTutorTurn(role: 'user', text: 'What is this?'),
        TextTutorTurn(role: 'assistant', text: 'It says hello.'),
        TextTutorTurn(role: 'user', text: 'Why は?'),
        TextTutorTurn(role: 'assistant', text: 'It marks the topic.'),
      ], chunk: 'こんにちは。');
      expect(tutor.isEmpty, isFalse);

      await tutor.ask('More?', chunk: 'こんにちは。', initial: false);
      final messages = client.calls.single;
      final firstUser =
          messages.firstWhere((m) => m['role'] == 'user')['content'] as String;
      expect(firstUser, contains('こんにちは。'));
      expect(firstUser, contains('What is this?'));
      expect(messages.last['content'], 'More?');
    },
  );

  test('Japanese tutor replies strip bracketed romaji readings', () async {
    final client = FakeClient('変えて (kaete) means to change.');
    final tutor = TextTutorChat(
      client,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      systemPrompt: PromptRegistry.textTutorChatBase.replaceAll('{target}', 'Japanese').replaceAll('{native}', 'English'),
    );
    final reply = await tutor.ask(
      'What does 変えて mean?',
      chunk: '変えて',
      initial: true,
    );
    expect(reply, '変えて means to change.');
  });

  test('Japanese tutor replies strip curly braces around pieces', () async {
    final client = FakeClient('{私} - I; pronoun.');
    final tutor = TextTutorChat(
      client,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      systemPrompt: PromptRegistry.textTutorChatBase.replaceAll('{target}', 'Japanese').replaceAll('{native}', 'English'),
    );
    final reply = await tutor.ask('Explain', chunk: '私', initial: true);
    expect(reply, '私 - I; pronoun.');
  });

  test('failures do not pollute the chunk context', () async {
    final failing = _FailingClient();
    final tutor = TextTutorChat(
      failing,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      systemPrompt: PromptRegistry.textTutorChatBase.replaceAll('{target}', 'Japanese').replaceAll('{native}', 'English'),
    );
    await expectLater(
      tutor.ask('question', chunk: 'sentence', initial: true),
      throwsA(isA<Exception>()),
    );
    expect(tutor.isEmpty, isTrue);
  });
}

class _FailingClient extends LlmClient {
  _FailingClient() : super(online: true, streaming: false);
  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    throw Exception('offline');
  }
}
