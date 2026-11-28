import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/text/diff_words.dart';

String ops(List<DiffSeg> segs) =>
    segs.map((s) => '${s.op.name}(${s.text})').join(' ');

/// same+del must reconstruct [a]; same+ins must reconstruct [b].
void expectRoundTrip(String a, String b) {
  final segs = diffWords(a, b);
  final ra = segs.where((s) => s.op != DiffOp.ins).map((s) => s.text).join();
  final rb = segs.where((s) => s.op != DiffOp.del).map((s) => s.text).join();
  expect(ra, a, reason: 'same+del rebuilds original');
  expect(rb, b, reason: 'same+ins rebuilds corrected');
}

void main() {
  group('diffWords', () {
    test('JP particle substitution: del-then-ins', () {
      final segs = diffWords('寿司を好きです。', '寿司が好きです。');
      expect(ops(segs), 'same(寿司) del(を) ins(が) same(好きです。)');
      expectRoundTrip('寿司を好きです。', '寿司が好きです。');
    });

    test('JP tense fix is a minimal single-char swap', () {
      final segs = diffWords('見ますた', '見ました');
      expect(ops(segs), 'same(見ま) del(す) ins(し) same(た)');
      expectRoundTrip('見ますた', '見ました');
    });

    test('identical strings → one same run', () {
      final segs = diffWords('学生です。', '学生です。');
      expect(segs, hasLength(1));
      expect(segs.single.op, DiffOp.same);
      expectRoundTrip('学生です。', '学生です。');
      expect(hasCorrectionDiff(segs), isFalse);
    });

    test('hasCorrectionDiff needs BOTH a removal and an insertion', () {
      expect(
        hasCorrectionDiff(diffWords('本を売きません', '本に売きません')),
        isTrue,
      );
      expect(
        hasCorrectionDiff(diffWords('本を売きません', '本を売きません')),
        isFalse,
      );
      expect(hasCorrectionDiff(diffWords('abc', 'ab')), isFalse);
      expect(hasCorrectionDiff(diffWords('ab', 'abc')), isFalse);
    });

    test('insertion and deletion', () {
      expect(ops(diffWords('abc', 'aXbc')), 'same(a) ins(X) same(bc)');
      expect(ops(diffWords('aXbc', 'abc')), 'same(a) del(X) same(bc)');
      expectRoundTrip('abc', 'aXbc');
      expectRoundTrip('aXbc', 'abc');
    });

    test('empty sides', () {
      expect(diffWords('', ''), isEmpty);
      expect(ops(diffWords('', 'hi')), 'ins(hi)');
      expect(ops(diffWords('hi', '')), 'del(hi)');
    });

    test('mixed EN+JP verb fix merges into word runs', () {
      final segs = diffWords('I 食べます sushi', 'I ate sushi');
      expectRoundTrip('I 食べます sushi', 'I ate sushi');
      final del = segs.where((s) => s.op == DiffOp.del).map((s) => s.text).join();
      final ins = segs.where((s) => s.op == DiffOp.ins).map((s) => s.text).join();
      expect(del, '食べます');
      expect(ins, 'ate');
    });

    test('romaji swap keeps surrounding spaces', () {
      final segs = diffWords('昨日 cinema に', '昨日映画館に');
      expect(
          segs.where((s) => s.op == DiffOp.del).map((s) => s.text).join(),
          contains('cinema'));
      expect(
          segs.where((s) => s.op == DiffOp.ins).map((s) => s.text).join(),
          '映画館');
      expectRoundTrip('昨日 cinema に', '昨日映画館に');
    });
  });
}
