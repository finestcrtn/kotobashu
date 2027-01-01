// The explain tool is contextless and visual-only. These tests pin the three
// things that can silently break it: the QC call shape, the app-side skip gate
// (which must understand same-script pairs), and the output guard/cap.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/explain_reply.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import '../support/language_model.dart';

class _ExplainClient extends LlmClient {
  _ExplainClient() : super(baseUrl: 'http://fake');

  final calls = <List<Map<String, dynamic>>>[];
  String reply = '今日 - today / noun\nKey points: は marks the topic.';
  bool fail = false;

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
    if (fail) throw StateError('explain boom');
    return reply;
  }
}

void main() {
  ensureLanguageModelLoaded();
  _ExplainClient client() => _ExplainClient();

  Future<String?> call(
    _ExplainClient c, {
    required String message,
    String target = 'ja',
    String native = 'en',
    String prompt = 'Break down: {msg}',
  }) => explainMessage(
    client: c,
    message: message,
    systemPrompt: prompt,
    targetLang: target,
    nativeLang: native,
  );

  group('the hidden call is exactly two contextless turns', () {
    test('system = filled prompt, user = raw message, no history', () async {
      final c = client();
      await call(c, message: '今日はいい天気ですね。');
      expect(c.calls, hasLength(1));
      final messages = c.calls.first;
      expect(messages, hasLength(2));
      expect(messages.first['role'], 'system');
      expect(messages.first['content'], 'Break down: 今日はいい天気ですね。');
      expect(messages.last['role'], 'user');
      expect(messages.last['content'], '今日はいい天気ですね。');
    });

    test('a failed call yields no bubble, not a crash', () async {
      final c = client()..fail = true;
      expect(await call(c, message: '今日は。'), isNull);
      expect(c.calls, hasLength(1));
    });
  });

  group('the app-side skip gate', () {
    test('no target-language text means no LLM call at all', () async {
      final c = client();
      expect(await call(c, message: 'What did you do yesterday?'), isNull);
      expect(c.calls, isEmpty);
    });

    test('native-only text is skipped for a Latin-script target too', () async {
      final c = client();
      expect(
        await call(
          c,
          message: 'What did you do yesterday?',
          target: 'de',
          native: 'en',
        ),
        isNull,
      );
      expect(c.calls, isEmpty);
    });

    test('target text makes the call, for both script families', () async {
      final ja = client();
      await call(ja, message: '今日は。');
      expect(ja.calls, hasLength(1));
      final de = client();
      await call(de, message: 'Ich gehe ins Kino.', target: 'de', native: 'en');
      expect(de.calls, hasLength(1));
    });
  });

  group('output cleaning', () {
    test('strips code fences and enclosing quotes', () {
      expect(
        cleanExplanation(
          '```\n今日 - today\nKey points: none.\n```',
          original: '今日',
        ),
        '今日 - today\nKey points: none.',
      );
      expect(cleanExplanation('"今日 - today"', original: '今日'), '今日 - today');
    });

    test('rejects empty, echoed and "nothing to explain" output', () {
      expect(cleanExplanation('   ', original: '今日'), isNull);
      expect(cleanExplanation('今日', original: '今日'), isNull);
      // A native-only reply must never produce a bubble, even if the app-side
      // gate was bypassed and the model produced its sentinel answer.
      expect(cleanExplanation('(none)', original: '今日'), isNull);
      expect(cleanExplanation(' (НЕТ) ', original: 'hello'), isNull);
    });

    test('caps runaway output at a line boundary', () {
      final raw = List.generate(
        80,
        (i) => 'word$i - meaning number $i',
      ).join('\n');
      final out = cleanExplanation(raw, original: '今日');
      expect(out, isNotNull);
      expect(out!.length, lessThanOrEqualTo(kMaxExplanationChars));
      expect(out.endsWith('…'), isTrue);
    });
  });

    test('normalizes Japanese chunk spacing and drops readings in the chunk', () {
      const raw = '今日 は - today; topic marked by は\n'
          '行っ たんですが (itta n desu ga) - went, but; past + んですが';
      final out = cleanExplanation(raw, original: '今日は行ったんですが');
      expect(out, contains('今日は - today; topic marked by は'));
      expect(out, contains('行ったんですが - went, but; past + んですが'));
      expect(out, isNot(contains('(itta')));
    });
}
