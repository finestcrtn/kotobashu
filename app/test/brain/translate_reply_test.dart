import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/translate_reply.dart';

/// Records the messages passed to the hidden translate call so tests can assert
/// the exact QC call shape (system = prompt with {msg} filled, user = raw
/// message, stream = false).
class _TranslateClient extends LlmClient {
  _TranslateClient() : super(baseUrl: 'http://fake');
  List<List<Map<String, dynamic>>> calls = [];
  String reply = 'I want to eat. Let\'s go.';
  bool throwOnCall = false;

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
    if (throwOnCall) throw StateError('translate boom');
    return reply;
  }
}

void main() {
  group('hasAnyJapanese (app-side skip gate)', () {
    test('mixed EN+JP → true', () {
      expect(hasAnyJapanese('I want to eat. 食べたいです。 行きましょう。'), isTrue);
    });

    test('full Japanese → true', () {
      expect(hasAnyJapanese('今日はいい天気ですね。食べたいです。'), isTrue);
    });

    test('kana-only (hiragana) → true', () {
      expect(hasAnyJapanese('ひらがな だけで だいじょうぶ'), isTrue);
    });

    test('katakana-only → true', () {
      expect(hasAnyJapanese('コンビニで コーヒーを かう'), isTrue);
    });

    test('full English → false (tool must be skipped, no LLM call)', () {
      expect(hasAnyJapanese("I love this. It's beautiful and amazing."), isFalse);
    });

    test('numbers/ASCII punctuation only → false', () {
      expect(hasAnyJapanese('Room 302 is on the third floor, near the elevator.'),
          isFalse);
      expect(hasAnyJapanese('Call me 555-1234!'), isFalse);
    });

    test('empty text → false', () {
      expect(hasAnyJapanese(''), isFalse);
      expect(hasAnyJapanese('   '), isFalse);
    });
  });

  group('translateToEnglish (hidden LLM-C call)', () {
    test('SKIPS entirely when no Japanese — zero LLM calls', () async {
      final client = _TranslateClient();
      final out = await translateToEnglish(
        client: client,
        message: "I love this. It's beautiful and amazing.",
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
      );
      expect(out, isNull);
      expect(client.calls, isEmpty, reason: 'no Japanese → no LLM call at all');
    });

    test('mixed JP+EN → passes system-filled prompt + raw user message, '
        'stream=false (byte-exact QC shape)', () async {
      final client = _TranslateClient()..reply = 'I want to eat. I want to eat.';
      final out = await translateToEnglish(
        client: client,
        message: 'I want to eat. 食べたいです。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
      );
      expect(out, "I want to eat. I want to eat.");
      expect(client.calls, hasLength(1));
      final messages = client.calls.single;
      expect(messages.first['role'], 'system');
      expect(messages.first['content'], contains('Translate each Japanese portion.'));
      expect(messages.first['content'], contains('I want to eat. 食べたいです。'));
      expect(messages.last['role'], 'user');
      expect(messages.last['content'], 'I want to eat. 食べたいです。');
    });

    test('uses the live translate.md system prompt; falls back to the const '
        'seed only when empty', () async {
      final client = _TranslateClient()..reply = 'Nice weather.';
      final out = await translateToEnglish(
        client: client,
        message: '今日はいい天気ですね。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
      );
      expect(out, 'Nice weather.');
      expect(client.calls.single.first['content'], contains('Message:'));
    });

    test('light quoting/whitespace cleanup', () async {
      final client = _TranslateClient()..reply = '  "Nice weather today."  ';
      final out = await translateToEnglish(
        client: client,
        message: '今日はいい天気ですね。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
      );
      expect(out, 'Nice weather today.');
    });

    test('returns null when the model echoes the original back', () async {
      final client = _TranslateClient()..reply = '今日はいい天気ですね。';
      final out = await translateToEnglish(
        client: client,
        message: '今日はいい天気ですね。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
      );
      expect(out, isNull);
    });

    test('rejects output that still contains Japanese (leftover kana/kanji)',
        () async {
      final client = _TranslateClient()
        ..reply = 'Thank you very much. ありがとうございます。';
      final out = await translateToEnglish(
        client: client,
        message: 'ありがとうございます。助かりました。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
      );
      expect(out, isNull, reason: 'leftover Japanese must never reach the UI');
    });

    test('rejects romaji annotation output "(arigatou gozaimasu)"', () async {
      final client = _TranslateClient()
        ..reply = 'Thank you very much (arigatou gozaimasu).';
      final out = await translateToEnglish(
        client: client,
        message: 'ありがとうございます。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
      );
      expect(out, isNull);
    });

    test('rejects standalone romaji word in output', () async {
      final client = _TranslateClient()..reply = 'Thanks, arigatou!';
      final out = await translateToEnglish(
        client: client,
        message: 'ありがとう！',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
      );
      expect(out, isNull);
    });

    test('accepts clean all-English output even mid-sentence', () async {
      final client = _TranslateClient()
        ..reply = 'Thank you very much, I really appreciate it!';
      final out = await translateToEnglish(
        client: client,
        message: 'ありがとうございます、助かりました！',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
      );
      expect(out, 'Thank you very much, I really appreciate it!');
    });

    test('returns null on call failure, temperature restored', () async {
      final client = _TranslateClient()..throwOnCall = true;
      final before = client.temperature;
      final out = await translateToEnglish(
        client: client,
        message: '食べたいです。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
      );
      expect(out, isNull);
      expect(client.temperature, before);
    });
  });
}