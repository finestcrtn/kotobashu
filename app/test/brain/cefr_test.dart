import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/context/cefr.dart';

void main() {
  test('blocks are present for all four levels and clamp out of range', () {
    expect(cefrBlocks, hasLength(4));
    for (var i = 0; i <= 3; i++) {
      expect(cefrBlockFor(i), cefrBlocks[i]);
    }
    expect(cefrBlockFor(-5), cefrBlocks[0]);
    expect(cefrBlockFor(99), cefrBlocks[3]);
  });

  test('level 1 matches the requested template', () {
    expect(cefrBlocks[1], contains('10 words per sentence'));
    expect(cefrBlocks[1], contains('Simple present/past only'));
    expect(cefrBlocks[1], contains('LANGUAGE MIX'));
    expect(cefrBlocks[1], contains('75% native'));
  });
}