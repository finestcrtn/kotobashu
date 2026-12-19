// TextTutor chunk sizing: Small = one sentence/lyric line whatever its length;
// Normal/Big/Huge = max characters per chunk, grouping whole sentences/lines
// and never cutting a sentence (an over-long sentence stays whole).
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_chunk.dart';

const _song = '''嫌われないように
ビクビク下ばかり見ていたって
何も変わんないさ
迷わずに突き進め step & step
奪われないように
コソコソして隠したがったって
「私らしさ」って
武器へと変えて切り開いていけ
文句があるなら
正面堂々とぶつかって
言い訳無用で
さぁ one, two, one, two, three, four
上等さ 取るに足んない
同情じゃ救えないから
You and I ガチの勝敗
革命を起こせ
同調は二束三文
堂々と立ち向かって
明日を笑え
膨れ上がっていく
しがらみや秘密が奪っていく
ならいっそどうだって
逃げも隠れもせず勝負して
「知らなくていい」なんて
物知り顔で嘲笑うような
偉そうな連中に
この中指立てて歩いていけ
上等さ チルじゃ足んない
衝動は燃やせないから
You and I タダじゃ絶対
終われない だから
頂上へ駆け抜けて
挑戦に立ち向かって
明日へ翔べ
Hey, hey, hey
声上げて
Whoa (whoa)
Hey, hey, hey
手を掲げ
Whoa (whoa)
Whoa-oh-oh-oh
Whoa-oh-oh-oh
Whoa, whoa
さぁ one, two, one, two, three, four
上等さ
取るに足んない
同情じゃ救えないから
You and I ガチの勝敗
革命を起こせ
同調は二束三文
堂々と立ち向かって
明日を笑え''';

void main() {
  test('Small gives exactly one sentence/line per chunk, however long', () {
    final long = '${'あ' * 150}。';
    final chunks = splitIntoTextTutorChunks(
      '$long\nこれは二番目です。',
      size: TextTutorChunkSize.small,
    );
    expect(chunks.map((c) => c.text).toList(), [long, 'これは二番目です。']);
  });

  test('Normal groups whole sentences up to 100 chars, never cutting one', () {
    final a = '${'A' * 39}.';
    final b = '${'B' * 39}.';
    final c = '${'C' * 39}.';
    final chunks = splitIntoTextTutorChunks(
      '$a $b $c',
      size: TextTutorChunkSize.normal,
    );
    expect(chunks.map((c) => c.text).toList(), ['$a $b', c]);
    expect(chunks.every((c) => c.text.length <= 100), isTrue);
  });

  test('Big/Huge fit more sentences per chunk than Normal', () {
    final sentences = [
      for (final letter in ['A', 'B', 'C', 'D', 'E']) '${letter * 70}.',
    ];
    final text = sentences.join(' ');

    List<String> texts(TextTutorChunkSize size) => splitIntoTextTutorChunks(
      text,
      size: size,
    ).map((ch) => ch.text).toList();

    expect(texts(TextTutorChunkSize.small), hasLength(5));
    expect(texts(TextTutorChunkSize.normal), hasLength(5));
    expect(texts(TextTutorChunkSize.big), hasLength(3));
    expect(texts(TextTutorChunkSize.huge), hasLength(1));
  });

  test('song lyrics: sizes grow proportionally (100 / 200 / 400 chars)', () {
    final lines = _song.split('\n');

    List<String> chunksOf(TextTutorChunkSize size) =>
        splitIntoTextTutorChunks(_song, size: size).map((c) => c.text).toList();

    double averageLines(List<String> chunks) =>
        chunks.map((c) => c.split('\n').length).reduce((a, b) => a + b) /
        chunks.length;

    final small = chunksOf(TextTutorChunkSize.small);
    expect(small, lines, reason: 'Small must be one lyric line per chunk');

    final normal = chunksOf(TextTutorChunkSize.normal);
    expect(normal.length, lessThan(lines.length));
    expect(averageLines(normal), greaterThan(4.0));
    expect(
      normal.any((c) => c.contains('\n')),
      isTrue,
      reason: 'Normal groups multiple lyric lines together',
    );
    expect(normal.every((c) => c.length <= 100), isTrue);

    final big = chunksOf(TextTutorChunkSize.big);
    expect(averageLines(big), greaterThan(averageLines(normal)));
    expect(big.every((c) => c.length <= 200), isTrue);

    final huge = chunksOf(TextTutorChunkSize.huge);
    expect(averageLines(huge), greaterThan(averageLines(big)));
    expect(huge.every((c) => c.length <= 400), isTrue);
    expect(normal.length, greaterThan(big.length));
    expect(big.length, greaterThan(huge.length));

    // No lyric line was lost or cut in half.
    for (final chunks in [small, normal, big, huge]) {
      final roundTrip = chunks.expand((c) => c.split('\n')).toList();
      expect(roundTrip, lines);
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
