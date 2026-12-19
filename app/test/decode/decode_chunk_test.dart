// Decode's one hard rule: never cut mid-sentence. Short sentences are joined,
// a long sentence is kept whole even when it exceeds the target size.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/decode/decode_chunk.dart';

void main() {
  test('short sentences are grouped until the minimum size is reached', () {
    const text = 'One. Two. Three. Four.';
    final chunks = splitIntoDecodeChunks(text, minChars: 10);
    expect(chunks.map((c) => c.text).toList(), ['One. Two. ', 'Three. Four.']);
    expect(chunks.first.index, 0);
    expect(chunks.last.index, 1);
  });

  test('a sentence longer than the minimum is never cut', () {
    final long = '${'a' * 50}.';
    final chunks = splitIntoDecodeChunks('$long Next.', minChars: 10);
    expect(chunks.first.text, '$long ');
    expect(chunks.last.text, 'Next.');
  });

  test('joining the chunks rebuilds the original text (minus outer trim)', () {
    const text = '  これは一文目です。これは二文目です！ Is this three?  Yes.  ';
    final chunks = splitIntoDecodeChunks(text, minChars: 1);
    expect(chunks.map((c) => c.text).join(), text.trim());
    expect(chunks.any((c) => c.text.contains('一文目です。')), isTrue);
  });

  test('decimal points do not split a sentence', () {
    final chunks = splitIntoDecodeChunks(
      'It costs 3.5 dollars. Done.',
      minChars: 1,
    );
    expect(chunks.first.text.trim(), 'It costs 3.5 dollars.');
  });

  test('overflowing chunk is kept whole rather than trimmed', () {
    final text = '${'x' * 500} ${'y' * 500}. End.';
    final chunks = splitIntoDecodeChunks(text, minChars: 100);
    expect(chunks.first.text.trim(), '${'x' * 500} ${'y' * 500}.');
    expect(chunks.last.text, 'End.');
  });

  test('empty input produces no chunks', () {
    expect(splitIntoDecodeChunks('   '), isEmpty);
  });
}
