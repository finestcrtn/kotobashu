import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/translate_reply.dart';

import '../support/language_model.dart';

/// Records the messages passed to the hidden translate call so tests can assert
/// the exact QC call shape (system = prompt with {msg} filled, user = raw
/// message, stream = false).
class _TranslateClient extends LlmClient {
  _TranslateClient() : super(baseUrl: 'http://fake');
  List<List<Map<String, dynamic>>> calls = [];
  String reply = 'I want to eat. Let\'s go.';
  List<String> queuedReplies = [];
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
    if (queuedReplies.isNotEmpty) return queuedReplies.removeAt(0);
    return reply;
  }
}

void main() {
  ensureLanguageModelLoaded();
  group('hasAnyTarget (app-side skip gate, target=ja)', () {
    test('mixed EN+JP → true', () {
      expect(hasAnyTarget('I want to eat. 食べたいです。 行きましょう。', 'ja'), isTrue);
    });

    test('full Japanese → true', () {
      expect(hasAnyTarget('今日はいい天気ですね。食べたいです。', 'ja'), isTrue);
    });

    test('kana-only (hiragana) → true', () {
      expect(hasAnyTarget('ひらがな だけで だいじょうぶ', 'ja'), isTrue);
    });

    test('katakana-only → true', () {
      expect(hasAnyTarget('コンビニで コーヒーを かう', 'ja'), isTrue);
    });

    test('full English → false (tool must be skipped, no LLM call)', () {
      expect(
        hasAnyTarget("I love this. It's beautiful and amazing.", 'ja'),
        isFalse,
      );
    });

    test('numbers/ASCII punctuation only → false', () {
      expect(
        hasAnyTarget(
          'Room 302 is on the third floor, near the elevator.',
          'ja',
        ),
        isFalse,
      );
      expect(hasAnyTarget('Call me 555-1234!', 'ja'), isFalse);
    });

    test('empty text → false', () {
      expect(hasAnyTarget('', 'ja'), isFalse);
      expect(hasAnyTarget('   ', 'ja'), isFalse);
    });
  });

  group('translateToEnglish (hidden LLM-C call)', () {
    test('SKIPS entirely when no Japanese — zero LLM calls', () async {
      final client = _TranslateClient();
      final out = await translateToEnglish(
        client: client,
        message: "I love this. It's beautiful and amazing.",
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(out, isNull);
      expect(client.calls, isEmpty, reason: 'no Japanese → no LLM call at all');
    });

    test('mixed JP+EN → passes system-filled prompt + raw user message, '
        'stream=false (byte-exact QC shape)', () async {
      final client = _TranslateClient()
        ..reply = 'I want to eat. I want to eat.';
      final out = await translateToEnglish(
        client: client,
        message: 'I want to eat. 食べたいです。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(out, "I want to eat. I want to eat.");
      expect(client.calls, hasLength(1));
      final messages = client.calls.single;
      expect(messages.first['role'], 'system');
      expect(
        messages.first['content'],
        contains('Translate each Japanese portion.'),
      );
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
        targetLang: 'ja',
        nativeLang: 'en',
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
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(out, 'Nice weather today.');
    });

    test('returns null when the model echoes the original back', () async {
      final client = _TranslateClient()..reply = '今日はいい天気ですね。';
      final out = await translateToEnglish(
        client: client,
        message: '今日はいい天気ですね。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(out, isNull);
    });

    test(
      'shows a leftover-Japanese translation after retry instead of blank',
      () async {
        final client = _TranslateClient()
          ..reply = 'Thank you very much. ありがとうございます。';
        final out = await translateToEnglish(
          client: client,
          message: 'ありがとうございます。助かりました。',
          systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
          targetLang: 'ja',
          nativeLang: 'en',
        );
        expect(out, 'Thank you very much. ありがとうございます。');
        expect(client.calls.length, 2, reason: 'one corrective retry is made');
      },
    );

    test('keeps romaji annotation output instead of blank', () async {
      final client = _TranslateClient()
        ..reply = 'Thank you very much (arigatou gozaimasu).';
      final out = await translateToEnglish(
        client: client,
        message: 'ありがとうございます。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(out, 'Thank you very much (arigatou gozaimasu).');
    });

    test('accepts parenthetical names/sounds in English translation', () async {
      final client = _TranslateClient()
        ..reply = "(Taiki) There's someone I want to see.";
      final out = await translateToEnglish(
        client: client,
        message: '会いたい人が',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(out, "(Taiki) There's someone I want to see.");
    });

    test('keeps standalone romaji word instead of returning blank', () async {
      final client = _TranslateClient()..reply = 'Thanks, arigatou!';
      final out = await translateToEnglish(
        client: client,
        message: 'ありがとう！',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(out, 'Thanks, arigatou!');
    });

    test('accepts clean all-English output even mid-sentence', () async {
      final client = _TranslateClient()
        ..reply = 'Thank you very much, I really appreciate it!';
      final out = await translateToEnglish(
        client: client,
        message: 'ありがとうございます、助かりました！',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(out, 'Thank you very much, I really appreciate it!');
    });

    test(
      'retries once when a target-language word is left untranslated',
      () async {
        final client = _TranslateClient()
          ..queuedReplies = [
            'On the バド, your grades are so-so...',
            'On badminton, your grades are so-so...',
          ];
        final out = await translateToEnglish(
          client: client,
          message: '一方 お前は バドの成績は\nまあ そこそこだけど…',
          systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
          targetLang: 'ja',
          nativeLang: 'en',
        );
        expect(out, 'On badminton, your grades are so-so...');
        expect(client.calls.length, 2);
        expect(client.calls.last.length, 4);
        expect(
          client.calls.last.last['content'] as String,
          contains('Translate EVERY Japanese part into English'),
        );
      },
    );

    test('returns null on call failure, temperature restored', () async {
      final client = _TranslateClient()..throwOnCall = true;
      final before = client.temperature;
      final out = await translateToEnglish(
        client: client,
        message: '食べたいです。',
        systemPrompt: 'Translate each Japanese portion.\n\nMessage: {msg}',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(out, isNull);
      expect(client.temperature, before);
    });
  });
}
