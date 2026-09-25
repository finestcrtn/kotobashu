import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/sentence_split.dart';

void main() {
  group('SentenceSplitter', () {
    test('splits on Japanese terminators', () {
      expect(
        SentenceSplitter.split('こんにちは。今日はいい天気ですね！明日は雨かも。'),
        ['こんにちは。', '今日はいい天気ですね！', '明日は雨かも。'],
      );
    });

    test('splits on Latin terminators and newlines, keeping inter-sentence '
        'spaces so rejoining is byte-exact', () {
      const input = 'Hi there. How are you?\nI am fine.';
      final parts = SentenceSplitter.split(input);
      // The gaps stay attached to the sentence they close (trailing), never
      // silently trimmed away.
      expect(parts, ['Hi there. ', 'How are you?\n', 'I am fine.']);
      expect(parts.join(''), input);
    });

    test('empty / whitespace input yields no sentences', () {
      expect(SentenceSplitter.split(''), isEmpty);
      expect(SentenceSplitter.split('   '), isEmpty);
    });

    test('consecutive terminators merge into one sentence', () {
      expect(
        SentenceSplitter.split('本当に！？すごい。'),
        ['本当に！？', 'すごい。'],
      );
    });

    test('long unpunctuated Latin run-ons are cut at a space', () {
      const long = 'This is an extremely long sentence without any punctuation '
          'at all it just keeps going and going and going forever and ever';
      final parts = SentenceSplitter.split(long);
      expect(parts.length, greaterThan(1));
      for (final p in parts) {
        expect(p.length, lessThanOrEqualTo(90));
      }
      // Byte-exact round trip: the cut points keep the separator space.
      expect(parts.join(''), long);
    });

    test('long CJK run-ons are cut at the char cap (no spaces needed)', () {
      final long = '日本語の句読点がないとても長い文が続くケースが発生した場合には'
          '文字数の上限で分割されることを確認するテストです'
          'さらに追加で続く日本語テキストをここにもう一度並べて長さを八十字以上'
          'にするために十分な分量を用意しておく必要があります';
      final parts = SentenceSplitter.split(long);
      expect(parts.length, greaterThan(1));
      for (final p in parts) {
        expect(p.length, lessThanOrEqualTo(90));
      }
      expect(parts.join(''), long);
    });

    test('keeps decimal points out of sentence splits is not required; periodic '
        'word stays together when followed by a space', () {
      const input = 'It costs 3.5 dollars. Really 42. Nice.';
      final parts = SentenceSplitter.split(input);
      // "3.5" contains a '.' but the splitter only cuts on terminator runs —
      // "3.5" is kept, "dollars." ends a sentence only on the final dot.
      expect(parts, ['It costs 3.5 dollars. ', 'Really 42. ', 'Nice.']);
      expect(parts.join(''), input);
    });

    test('REG: space between sentences survives the split ("I guess.Are you" '
        'must stay "I guess. Are you")', () {
      const input = 'えぇ、ペットか。Fish are kinda chill pets, I guess. Are you';
      final parts = SentenceSplitter.split(input);
      expect(parts, [
        'えぇ、ペットか。',
        'Fish are kinda chill pets, I guess. ',
        'Are you',
      ]);
      expect(parts.join(''), input);
    });

    test('REG: multi-space and mixed-language runs rejoin byte-exact', () {
      for (final input in [
        'はい。   Really? Then let us try.  面白いですね。',
        'Great work! Let us review.  I think it is fine.',
        'It was fun. It was fun, was it not? We should do it again sometime. '
            'I want to go again.',
        '本当に？えぇ、ペットか。Fish are kinda chill pets, I guess. Are you '
            'getting one too?',
      ]) {
        expect(SentenceSplitter.split(input).join(''), input,
            reason: 'byte-exact round trip for: $input');
      }
    });
  });
}