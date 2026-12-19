// TextTutor chunk sizing: Small = one sentence whatever its length;
// Normal/Big/Huge = max characters per chunk, grouping whole sentences and
// never cutting a sentence (an over-long sentence stays whole).
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_chunk.dart';

void main() {
  test('Small gives exactly one sentence per chunk, however long', () {
    final long = '${'あ' * 150}。';
    final chunks = splitIntoTextTutorChunks(
      '$long これは二番目です。',
      size: TextTutorChunkSize.small,
    );
    expect(chunks.map((c) => c.text).toList(), [
      long,
      'これは二番目です。',
    ]);
  });

  test('Normal groups whole sentences up to 90 chars, never cutting one', () {
    final a = '${'A' * 40}.';
    final b = '${'B' * 40}.';
    final c = '${'C' * 40}.';
    final chunks = splitIntoTextTutorChunks(
      '$a $b $c',
      size: TextTutorChunkSize.normal,
    );
    expect(chunks.map((c) => c.text).toList(), ['$a $b', c]);
    expect(chunks.every((c) => c.text.length <= 90), isTrue);
  });

  test('Big/Huge fit more sentences per chunk than Normal', () {
    final a = '${'A' * 70}.';
    final b = '${'B' * 70}.';
    final c = '${'C' * 70}.';
    final text = '$a $b $c';

    List<String> texts(TextTutorChunkSize size) =>
        splitIntoTextTutorChunks(text, size: size)
            .map((ch) => ch.text)
            .toList();

    expect(texts(TextTutorChunkSize.small), hasLength(3));
    expect(texts(TextTutorChunkSize.normal), hasLength(3));
    expect(texts(TextTutorChunkSize.big), hasLength(2));
    expect(texts(TextTutorChunkSize.huge), hasLength(1));
  });

  test('every lyric line becomes its own chunk (newline is a hard boundary)', () {
    const lyrics =
        '嫌われないように\n'
        'ビクビク下ばかり見ていたって\n'
        '何も変わんないさ\n'
        '迷わずに突き進め step & step';
    for (final size in TextTutorChunkSize.values) {
      final chunks = splitIntoTextTutorChunks(lyrics, size: size);
      expect(chunks.map((c) => c.text).toList(), [
        '嫌われないように',
        'ビクビク下ばかり見ていたって',
        '何も変わんないさ',
        '迷わずに突き進め step & step',
      ], reason: 'failed for size ${size.id}');
    }
  });

  test('a Japanese paragraph splits into short chunks, not one block', () {
    const paragraph =
        '「お兄さんが私達を捨てた事を、非難はしませんし責める権利もありません。'
        '以前はお兄さんを咎めたりしてごめんなさいね。'
        '私、自分でも感じますもの、もしそのような大きな悲しみあったなら、私も同じ様に誰からも遠ざかるでしょう。'
        'お母様にはこの事は何も話さないつもりだけど、お兄さんの事はいつも噂します。'
        'そして、すぐ帰ってくると言ってたように話しておきますわ」';
    final chunks = splitIntoTextTutorChunks(
      paragraph,
      size: TextTutorChunkSize.normal,
    );
    expect(chunks.length, greaterThanOrEqualTo(3));
    for (final c in chunks) {
      expect(c.text.length, lessThanOrEqualTo(90));
    }
    expect(chunks.first.text, contains('ありません。'));
    expect(chunks.first.text, contains('ごめんなさいね。'));
    expect(chunks.first.text, isNot(contains('自分でも感じます')));
  });

  test('a sentence over the size limit is kept whole (never split)', () {
    final sentence = '${'これはとても長い文章です、' * 12}終わり。';
    final chunks = splitIntoTextTutorChunks(
      sentence,
      size: TextTutorChunkSize.normal,
    );
    expect(chunks, hasLength(1));
    expect(chunks.single.text, sentence);
  });

  test('question marks, exclamations and closing quotes end sentences', () {
    const text = '元気ですか？はい！「そうですか。」次。';
    final chunks = splitIntoTextTutorChunks(
      text,
      size: TextTutorChunkSize.small,
    );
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
      size: TextTutorChunkSize.small,
    );
    expect(chunks.map((c) => c.text).toList(), [
      'It costs 3.5 dollars.',
      'Done.',
    ]);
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

  test('size presets expose stable ids for persistence', () {
    expect(TextTutorChunkSize.fromId('small'), TextTutorChunkSize.small);
    expect(TextTutorChunkSize.fromId('big'), TextTutorChunkSize.big);
    expect(TextTutorChunkSize.fromId('huge'), TextTutorChunkSize.huge);
    expect(TextTutorChunkSize.fromId('nonsense'), TextTutorChunkSize.normal);
  });
}
