import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/output/reply_parser.dart';

void main() {
  group('ReplyParser', () {
    test('parses a complete hybrid reply', () {
      const raw = '''
[[SPEAK]]
こんにちは。お元気ですか。
[[/SPEAK]]
[[META]]
{"corrections": ["お元気ですか。"], "translations": ["How are you?"], "notes": ["Genki means healthy/energetic."], "suggestions": ["元気です、ありがとう。"]}
[[/META]]
''';
      final turn = ReplyParser.parse(raw);
      expect(turn.speakText, 'こんにちは。お元気ですか。');
      expect(turn.meta.corrections, ['お元気ですか。']);
      expect(turn.meta.translations, ['How are you?']);
      expect(turn.meta.notes, ['Genki means healthy/energetic.']);
      expect(turn.meta.suggestions, ['元気です、ありがとう。']);
      expect(turn.raw, raw);
    });

    test('partial stream: speak usable before meta closes', () {
      const partial = '[[SPEAK]]難しいです';
      final turn = ReplyParser.parse(partial);
      expect(turn.speakText, '難しいです');
      expect(turn.meta.hasContent, isFalse);
    });

    test('stream: meta JSON still usable if [[/META]] not sent yet', () {
      const partial =
          '[[SPEAK]]お願いします[[/SPEAK]][[META]]{"notes": ["Polite request"]}';
      final turn = ReplyParser.parse(partial);
      expect(turn.speakText, 'お願いします');
      expect(turn.meta.notes, ['Polite request']);
    });

    test('meta JSON valid even with trailing text after [[/META]]', () {
      const raw =
          '[[SPEAK]]はい[[/SPEAK]][[META]]{"notes":["Yes"]}[[/META]]## rubbish';
      final turn = ReplyParser.parse(raw);
      expect(turn.speakText, 'はい');
      expect(turn.meta.notes, ['Yes']);
    });

    test('graceful degradation: plain reply is treated as speak text', () {
      const raw = 'これは日本語です。';
      final turn = ReplyParser.parse(raw);
      expect(turn.speakText, 'これは日本語です。');
      expect(turn.meta.hasContent, isFalse);
    });

    test('meta-only reply yields empty speak text but keeps content', () {
      const raw =
          '[[META]]{"corrections": ["正しい文です。"]}[[/META]]';
      final turn = ReplyParser.parse(raw);
      expect(turn.speakText, isEmpty);
      expect(turn.meta.corrections, ['正しい文です。']);
    });

    test('speak text before meta when SPEAK delimiters missing', () {
      const raw =
          'こんばんは。\n[[META]]{"translations":["Good evening."]}[[/META]]';
      final turn = ReplyParser.parse(raw);
      expect(turn.speakText, 'こんばんは。');
      expect(turn.meta.translations, ['Good evening.']);
    });

    test('malformed meta json is ignored', () {
      const raw = '[[SPEAK]]テスト[[/SPEAK]][[META]]not-json[[/META]]';
      final turn = ReplyParser.parse(raw);
      expect(turn.speakText, 'テスト');
      expect(turn.meta.hasContent, isFalse);
    });

    test('empty lists default to empty', () {
      const raw = '[[SPEAK]]こんにちは[[/SPEAK]][[META]]{ }[[/META]]';
      final turn = ReplyParser.parse(raw);
      expect(turn.speakText, 'こんにちは');
      expect(turn.meta.hasContent, isFalse);
    });

    test('single string values are coerced to lists', () {
      const raw =
          '[[SPEAK]]おはよう[[/SPEAK]][[META]]{"notes":"Morning greeting"}[[/META]]';
      final turn = ReplyParser.parse(raw);
      expect(turn.meta.notes, ['Morning greeting']);
    });
  });
}