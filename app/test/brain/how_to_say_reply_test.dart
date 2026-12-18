// The "How to say that" tool: two INDEPENDENT calls with universal prompts.
// These tests pin the call shape (no conversation context), that both calls
// share one cancel token, that every slot is filled from the active pair, and
// that cancellation never becomes a visible result.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/how_to_say_reply.dart';
import 'package:kotoba/src/core/brain/how_to_say_reply_parser.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/prompts/how_to_say_prompt.dart';

class _Call {
  _Call(this.messages, this.stream, this.temperature, this.cancelToken);

  final List<Map<String, dynamic>> messages;
  final bool stream;
  final double? temperature;
  final CancelToken? cancelToken;
}

class _HowToSayClient extends LlmClient {
  _HowToSayClient() : super(baseUrl: 'http://fake');

  final calls = <_Call>[];
  String translationReply = '今日は鍋を作りたいです。';
  String explanationReply = '今日は = today; は marks the topic. 鍋 = hot pot.';

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    calls.add(_Call(messages, stream, temperature, cancelToken));
    if (cancelToken?.isCancelled ?? false) {
      throw const LlmCancelledException();
    }
    return calls.length == 1 ? translationReply : explanationReply;
  }
}

void main() {
  group('the universal prompts', () {
    for (final entry in {
      'translate': howToSayTranslatePrompt,
      'explain': howToSayExplainPrompt,
    }.entries) {
      test('${entry.key} fills every slot for any pair', () {
        final filled = fillHowToSayPrompt(
          entry.value,
          nativeLanguage: 'Russian',
          targetLanguage: 'Japanese',
          phrase: 'I want to cook hot pot today.',
          translation: '今日は鍋を作りたいです。',
        );
        for (final slot in [
          '{native}',
          '{target}',
          '{phrase}',
          '{translation}',
        ]) {
          expect(
            filled,
            isNot(contains(slot)),
            reason: '$slot in ${entry.key}',
          );
        }
        expect(filled, contains('Russian'));
        expect(filled, contains('Japanese'));
      });
    }

    test('user braces are inserted verbatim, not treated as slots', () {
      final filled = fillHowToSayPrompt(
        'Phrase: {phrase}',
        nativeLanguage: 'English',
        targetLanguage: 'German',
        phrase: 'Say {native} literally',
      );
      expect(filled, 'Phrase: Say {native} literally');
    });
  });

  group('the two calls are independent', () {
    test(
      'translate, then explain — each exactly two contextless turns',
      () async {
        final client = _HowToSayClient();
        final phrase = 'I want to cook hot pot today.';
        final translation = '今日は鍋を作りたいです。';
        final token = CancelToken();

        final first = await translateHowToSayPhrase(
          client: client,
          phrase: phrase,
          systemPrompt: howToSayTranslatePrompt,
          nativeLang: 'en',
          targetLang: 'ja',
          cancelToken: token,
        );
        final second = await explainHowToSayTranslation(
          client: client,
          phrase: phrase,
          translation: first!,
          systemPrompt: howToSayExplainPrompt,
          nativeLang: 'en',
          targetLang: 'ja',
          cancelToken: token,
        );

        expect(first, translation);
        expect(second, contains('今日は = today'));
        expect(client.calls, hasLength(2));
        for (final call in client.calls) {
          expect(call.stream, isFalse);
          expect(call.cancelToken, same(token), reason: 'one harness token');
          expect(call.messages, hasLength(2));
          expect(call.messages.first['role'], 'system');
          expect(call.messages.last['role'], 'user');
          expect(call.messages.first['content'], contains('English'));
          expect(call.messages.first['content'], contains('Japanese'));
        }
        // The first call's user turn is the native phrase; the second call's is
        // the translation. Neither includes the other call's output as history.
        expect(client.calls.first.messages.last['content'], phrase);
        expect(client.calls.last.messages.last['content'], translation);
        expect(
          client.calls.last.messages.first['content'],
          isNot(contains('today; は marks')),
          reason: 'the explanation is not fed back into the model',
        );
      },
    );

    test('a cancelled token yields no result from either call', () async {
      final client = _HowToSayClient();
      final token = CancelToken()..cancel();
      expect(
        await translateHowToSayPhrase(
          client: client,
          phrase: 'hello',
          systemPrompt: howToSayTranslatePrompt,
          nativeLang: 'en',
          targetLang: 'de',
          cancelToken: token,
        ),
        isNull,
      );
      expect(
        await explainHowToSayTranslation(
          client: client,
          phrase: 'hello',
          translation: 'hallo',
          systemPrompt: howToSayExplainPrompt,
          nativeLang: 'en',
          targetLang: 'de',
          cancelToken: token,
        ),
        isNull,
      );
    });
  });

  group('the output guards', () {
    test('translation is one line, unquoted, and never an echo', () {
      expect(
        cleanHowToSayTranslation(' "Hallo!" ', original: 'Hello!'),
        'Hallo!',
      );
      expect(
        cleanHowToSayTranslation('```\nHallo\n```', original: 'Hello'),
        'Hallo',
      );
      expect(cleanHowToSayTranslation('Hello', original: 'Hello'), isNull);
      expect(cleanHowToSayTranslation('', original: 'Hello'), isNull);
    });

    test('explanation keeps a real breakdown but rejects a bare echo', () {
      expect(
        cleanHowToSayExplanation('は marks the topic.', original: '今日は'),
        'は marks the topic.',
      );
      expect(cleanHowToSayExplanation('今日は', original: '今日は'), isNull);
    });
  });
}
