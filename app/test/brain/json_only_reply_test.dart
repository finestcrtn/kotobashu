import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/output/json_reply.dart';

/// JSON-only wire format: the model replies with ONE JSON object, the speech
/// lives in the "reply" key, and the app finds it there, stripping everything
/// after the closing brace (no special JSON characters reach TTS/UI).
void main() {
  group('JSON-only wire format (reply inside JSON)', () {
    test('plain JSON: reply is the speech, trailing text after } is dropped', () {
      final r = parseStructuredReply(
        '{"reply": "Hello! What shall we talk about?", "has_correction": false, '
        '"suggested_replies": ["How about food?", "Let\'s talk about travel."]}\n'
        'Hope you enjoyed that!',
      );
      expect(r.speechText, 'Hello! What shall we talk about?');
      expect(r.speechText, isNot(contains('Hope you enjoyed')));
      expect(r.speechText, isNot(contains('{')));
      expect(r.suggestedReplies, hasLength(2));
      expect(r.isValid, isTrue);
    });

    test('stub {} before the real reply JSON is ignored', () {
      final r = parseStructuredReply(
        '{} then {"reply":"はい","has_correction":false,'
        '"suggested_replies":["いいね","そうだね"]}',
      );
      expect(r.speechText, 'はい');
      expect(r.suggestedReplies, hasLength(2));
    });

    test('JSON wrapped in legacy <json> tags works', () {
      final r = parseStructuredReply(
        '<json>{"reply":"こんにちは！","has_correction":false,'
        '"suggested_replies":["元気？","どこ行く？"]}</json>',
      );
      expect(r.speechText, 'こんにちは！');
      expect(r.suggestedReplies, hasLength(2));
    });

    test('escaped quotes in reply come out as plain text (no JSON escapes)', () {
      final r = parseStructuredReply(
        '{"reply":"She said \\"hello\\" loudly.", "has_correction": false,'
        '"suggested_replies": ["A", "B"]}',
      );
      expect(r.speechText, 'She said "hello" loudly.');
      expect(r.speechText, isNot(contains('\\')));
    });

    test('mangled keys + duplicate key (real 22:19:25 failure) recovers reply', () {
      const raw =
          '{"reply": "I\'m doing well, thanks for asking!", "hascorrection": false, '
          '"suggestedreplies": ["Tell me about your day!", "Can you share a fun story?"], '
          '"explanation": "User didn\'t mention any errors; here\'s a friendly response.", '
          '"usermistake": "", "betterphrase": "Could you clarify that?", '
          '"explanation": "The user asked a simple question without needing correction."}';
      final r = parseStructuredReply(raw);
      expect(r.speechText, 'I\'m doing well, thanks for asking!');
      expect(r.speechText, isNot(contains('{')));
      expect(r.speechText, isNot(contains('}')));
      expect(r.speechText, isNot(contains('"')));
      expect(r.speechText, isNot(contains(r'\')));
      expect(r.suggestedReplies, hasLength(2));
    });

    test('singular suggested_reply string key → exactly one suggestion', () {
      final r = parseStructuredReply(
        '{"reply": "Hello! How\'s your day going?", '
        '"suggested_reply": "Pretty good, thanks!"}',
      );
      expect(r.speechText, 'Hello! How\'s your day going?');
      expect(r.suggestedReplies, hasLength(1));
      expect(r.suggestedReplies.first, 'Pretty good, thanks!');
    });

    test('exact example from the master prompt parses', () {
      final r = parseStructuredReply(
        '{"reply": "Hello, how do I say thanks in Japanese?", '
        '"suggested_reply": "What are other ways to say it?"}',
      );
      expect(r.speechText, 'Hello, how do I say thanks in Japanese?');
      expect(r.suggestedReplies, ['What are other ways to say it?']);
      expect(r.speechText, isNot(contains('suggested')));
    });

    test('underscore-less suggestedreply string key also works', () {
      final r = parseStructuredReply(
        '{"reply": "Sure thing!", "suggestedreply": "Tell me more."}',
      );
      expect(r.speechText, 'Sure thing!');
      expect(r.suggestedReplies, ['Tell me more.']);
    });

    test('no-JSON fallback pulls singular suggestion from noisy raw text', () {
      final r = parseStructuredReply(
        'sure, here is the json: suggested_reply: "Okay, let\'s do that!"',
      );
      expect(r.suggestedReplies, ['Okay, let\'s do that!']);
    });

    test('truncated JSON (no closing brace) still yields the speech via regex', () {
      final r = parseStructuredReply('{"reply": "Hi there! What do you want to chat about?"');
      expect(r.speechText, 'Hi there! What do you want to chat about?');
      expect(r.speechText, isNot(contains('{')));
      expect(r.isValid, isTrue);
    });

    test('reply cut off mid-string (EOS before closing quote) stays clean', () {
      // Real 22:58 failure: model stopped mid-generation:
      //   {"reply": "The ending really left me
      const raw = '{"reply": "The ending really left me';
      final r = parseStructuredReply(raw);
      expect(r.speechText, 'The ending really left me');
      expect(r.speechText, isNot(contains('{')));
      expect(r.speechText, isNot(contains('"')));
      expect(r.isValid, isTrue);
    });

    test('no JSON at all degrades to the raw text', () {
      final r = parseStructuredReply('ごめん、調子が悪い。');
      expect(r.speechText, 'ごめん、調子が悪い。');
      expect(r.isValid, isTrue);
    });

    test('suggestion is guaranteed even when the model omits the key', () {
      final r = parseStructuredReply('{"reply": "Sure, no problem!"}');
      expect(r.speechText, 'Sure, no problem!');
      expect(r.suggestedReplies, hasLength(1));
      expect(r.suggestedReplies.first.trim(), isNotEmpty);
      const pool = [
        'Can you tell me more?',
        'Really? How come?',
        'What do you think?',
        'That sounds interesting — what else?',
      ];
      expect(pool, contains(r.suggestedReplies.first));
      // The fallback suggestion never leaks into the speech.
      expect(r.speechText, isNot(contains(r.suggestedReplies.first)));
    });
  });
}