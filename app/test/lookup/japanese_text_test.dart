import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/japanese_text.dart';

void main() {
  group('JapaneseText', () {
    test('run detection: kanji, kana, mixed, pauses at Latin/digits', () {
      expect(containsJapanese('東京タワー'), isTrue);
      expect(containsJapanese('hello'), isFalse);
      expect(containsJapanese('42'), isFalse);
      expect(japaneseRunContaining('ABC東京タワー!', 4), [3, 8]);
      expect(japaneseRunContaining('ABC東京タワー!', 3), [3, 8]);
      expect(japaneseRunContaining('ABC東京タワー!', 7), [3, 8]);
      expect(japaneseRunContaining('ABC東京タワー!', 8), isNull); // '!'
      expect(japaneseRunContaining('ABC東京タワー!', 1), isNull); // latin
      expect(japaneseRunContaining('こんにちは', 3), [0, 5]);
    });

    test('long-vowel mark binds run: スリーエム is one run', () {
      expect(japaneseRunContaining('スリーエム', 1), [0, 5]);
    });

    test('katakana→hiragana conversion', () {
      expect(convertKatakanaToHiragana('スリーエム'), 'すりーえむ');
      expect(convertKatakanaToHiragana('カタカナ'), 'かたかな');
      expect(convertKatakanaToHiragana('ひらがな'), 'ひらがな'); // passthrough
      expect(convertKatakanaToHiragana('ー・'), 'ー・'); // long vowel/middle dot
    });

    test('getKanaMorae: small kana attaches to previous mora', () {
      expect(getKanaMorae('とうきょう'), ['と', 'う', 'きょ', 'う']);
      expect(getKanaMorae('きゃく'), ['きゃ', 'く']);
      expect(getKanaMorae('ラーメン'), ['ラ', 'ー', 'メ', 'ン']);
      expect(getKanaMorae('ゃ'), ['ゃ']); // small kana alone starts its own
    });

    test('furigana: kana term has no ruby', () {
      expect(distributeFurigana('すずき', 'すずき'),
          [const FuriganaSegment('すずき', '')]);
    });

    test('furigana: kanji compound gets whole-word ruby', () {
      expect(distributeFurigana('東京', 'とうきょう'),
          [const FuriganaSegment('東京', 'とうきょう')]);
      // Trailing katakana reads as a kana suffix: ruby lands on the kanji part.
      expect(distributeFurigana('東京タワー', 'とうきょうタワー'),
          [const FuriganaSegment('東京', 'とうきょう'),
           const FuriganaSegment('タワー', '')]);
    });

    test('furigana: okurigana splits stem reading', () {
      expect(distributeFurigana('山田太郎', 'やまだたろう'),
          [const FuriganaSegment('山田太郎', 'やまだたろう')]);
      // 食べる-style: trailing kana consumes the reading tail.
      expect(distributeFurigana('食べる', 'たべる'),
          [const FuriganaSegment('食', 'た'), const FuriganaSegment('べる', '')]);
    });

    test('furigana: irregular reading still returns one valid segment '
        '(whole-term fallback, never wrong)', () {
      final seg = distributeFurigana('今日', 'きょう');
      expect(seg, [const FuriganaSegment('今日', 'きょう')]);
      expect(distributeFurigana('一日', 'ついたち'),
          [const FuriganaSegment('一日', 'ついたち')]);
    });
  });
}