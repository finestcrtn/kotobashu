// TextTutor chunks must be small enough to study: one or two average sentences
// (three very small ones max), one lyric line per chunk, and never a cut word.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_chunk.dart';

void main() {
  test('short sentences are grouped into a tiny 2-3 sentence chunk', () {
    const text = 'One. Two. Three. Four.';
    final chunks = splitIntoTextTutorChunks(text, minChars: 10);
    expect(chunks.map((c) => c.text).toList(), ['One. Two.', 'Three. Four.']);
    expect(chunks.first.index, 0);
    expect(chunks.last.index, 1);
  });

  test(
    'every lyric line becomes its own chunk (newline is a hard boundary)',
    () {
      const lyrics =
          '嫌われないように\n'
          'ビクビク下ばかり見ていたって\n'
          '何も変わんないさ\n'
          '迷わずに突き進め step & step';
      final chunks = splitIntoTextTutorChunks(lyrics);
      expect(chunks.map((c) => c.text).toList(), [
        '嫌われないように',
        'ビクビク下ばかり見ていたって',
        '何も変わんないさ',
        '迷わずに突き進め step & step',
      ]);
    },
  );

  test(
    'a Japanese paragraph splits into 1-2 sentence chunks, not one block',
    () {
      const paragraph =
          '「お兄さんが私達を捨てた事を、非難はしませんし責める権利もありません。'
          '以前はお兄さんを咎めたりしてごめんなさいね。'
          '私、自分でも感じますもの、もしそのような大きな悲しみあったなら、私も同じ様に誰からも遠ざかるでしょう。'
          'お母様にはこの事は何も話さないつもりだけど、お兄さんの事はいつも噂します。'
          'そして、すぐ帰ってくると言ってたように話しておきますわ」';
      final chunks = splitIntoTextTutorChunks(paragraph);
      expect(chunks.length, greaterThanOrEqualTo(3));
      for (final c in chunks) {
        expect(c.text.length, lessThanOrEqualTo(kTextTutorMaxChunkChars));
        // Each chunk has at most 3 sentence-ending marks.
        final marks = RegExp(r'[。！？!?]').allMatches(c.text).length;
        expect(marks, inInclusiveRange(1, 3));
      }
      expect(chunks.first.text, contains('ありません。'));
      expect(chunks.first.text, contains('ごめんなさいね。'));
      expect(chunks.first.text, isNot(contains('自分でも感じます')));
    },
  );

  test('a long sentence breaks at commas and each piece stays small', () {
    final sentence = '${'これはとても長い文章です、' * 12}終わり。';
    final chunks = splitIntoTextTutorChunks(sentence);
    expect(chunks.length, greaterThanOrEqualTo(2));
    for (final c in chunks) {
      expect(c.text.length, lessThanOrEqualTo(kTextTutorMaxChunkChars));
      // Never cut mid-clause: every chunk ends with a comma or full stop.
      expect(
        RegExp(r'[、。]$').hasMatch(c.text),
        isTrue,
        reason: 'mid-clause cut in «${c.text}»',
      );
    }
  });

  test('a long English sentence breaks at word gaps, never mid-word', () {
    final sentence = List.filled(30, 'wonderful').join(' ') + '.';
    final chunks = splitIntoTextTutorChunks(sentence);
    expect(chunks.length, greaterThan(1));
    for (final c in chunks) {
      expect(c.text.length, lessThanOrEqualTo(kTextTutorMaxChunkChars + 9));
      for (final word in c.text.replaceAll('.', '').split(' ')) {
        expect(word, anyOf('wonderful', isEmpty));
      }
    }
  });

  test('a single sentence longer than the minimum is never cut', () {
    final long = '${'a' * 50}.';
    final chunks = splitIntoTextTutorChunks('$long Next.', minChars: 10);
    expect(chunks.first.text, long);
    expect(chunks.last.text, 'Next.');
  });

  test('question marks, exclamations and closing quotes end sentences', () {
    const text = '元気ですか？はい！「そうですか。」次。';
    final chunks = splitIntoTextTutorChunks(text, minChars: 1);
    expect(chunks.map((c) => c.text).toList(), [
      '元気ですか？',
      'はい！',
      '「そうですか。」',
      '次。',
    ]);
  });

  test('decimal points do not split a sentence', () {
    final chunks = splitIntoTextTutorChunks(
      'It costs 3.5 dollars. Done.',
      minChars: 1,
    );
    expect(chunks.first.text, 'It costs 3.5 dollars.');
  });

  test('an unbreakable CJK run longer than the max stays whole', () {
    final run = '${'あ' * 150}。';
    final chunks = splitIntoTextTutorChunks(run);
    expect(chunks, hasLength(1));
    expect(chunks.single.text, run);
  });

  test('empty input produces no chunks', () {
    expect(splitIntoTextTutorChunks('   \n\n  '), isEmpty);
  });
}
