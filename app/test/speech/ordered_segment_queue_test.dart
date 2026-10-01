// The reply came out with its sentences in the wrong order.
//
// A bubble reading `russian part. english part.` was spoken as
// `english part. russian part.` Nothing about the text was wrong: the segmenter
// produced the two parts in the right order, and the worker synthesised them in
// the right order. The audio was reordered on its way to the speakers.
//
// Cause: every segment is encoded to OGG by its own ffmpeg process, and they are
// launched concurrently. ffmpeg's runtime depends on its input, so a later
// segment can finish first — and the queue was a list that segments were appended
// to as each encode completed. The fastest encode was played first.
//
// One synthesis made the race rare. Splitting a reply into independently-rendered
// segments — which is exactly what speaking each language in its own voice
// requires — made it happen most of the time.
//
// These tests pin the two halves of the fix separately, because either alone is
// still wrong:
//
//   * sorting what arrived, so the stored order is right, and
//   * refusing to release anything while the segment whose turn it is is missing,
//     which is what stops an early arrival from playing early.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/ordered_segment_queue.dart';

void main() {
  group('in-order arrival, the normal case', () {
    late OrderedSegmentQueue<String> q;
    setUp(() => q = OrderedSegmentQueue<String>());

    test('releases segments in the order they were submitted', () {
      q
        ..add(0, 'Oh, wild.')
        ..add(1, 'Ты везде хочешь быть.')
        ..add(2, 'So much walking then.');

      expect(q.takeNext(), 'Oh, wild.');
      expect(q.takeNext(), 'Ты везде хочешь быть.');
      expect(q.takeNext(), 'So much walking then.');
      expect(q.takeNext(), isNull);
    });

    test('is empty when drained', () {
      q.add(0, 'a');
      expect(q.isNotEmpty, isTrue);
      q.takeNext();
      expect(q.isEmpty, isTrue);
    });
  });

  group('out-of-order arrival, the bug', () {
    late OrderedSegmentQueue<String> q;
    setUp(() => q = OrderedSegmentQueue<String>());

    test('a later segment does not overtake an earlier one', () {
      // Exactly the reported shape: the Russian part was submitted first, and the
      // English part was submitted second but encoded first.
      q.add(1, 'english part.');

      expect(q.takeNext(), isNull,
          reason: 'segment 0 has not finished encoding yet, so playing segment '
              '1 here is the bug');
      expect(q.isReady, isFalse);

      q.add(0, 'russian part.');
      expect(q.takeNext(), 'russian part.');
      expect(q.takeNext(), 'english part.');
    });

    test('stays silent through every permutation but one', () {
      // Three segments, all six arrival orders, one required output. The point
      // is not that one order works — it is that the other five cannot corrupt
      // it, which is what a sorted list on its own would not guarantee.
      const expected = ['russian', 'english', 'french'];
      const arrivals = [
        [0, 1, 2],
        [0, 2, 1],
        [1, 0, 2],
        [1, 2, 0],
        [2, 0, 1],
        [2, 1, 0],
      ];
      for (final order in arrivals) {
        final queue = OrderedSegmentQueue<String>();
        final played = <String>[];
        for (final i in order) {
          queue.add(i, expected[i]);
          // Drain whatever is legitimately ready after every arrival.
          while (true) {
            final item = queue.takeNext();
            if (item == null) break;
            played.add(item);
          }
        }
        expect(played, expected, reason: 'arrival order $order');
      }
    });

    test('pending is listed in submission order, not arrival order', () {
      q
        ..add(2, 'third')
        ..add(0, 'first')
        ..add(1, 'second');
      expect(q.pending, ['first', 'second', 'third']);
    });

    test('isReady is not the same as isNotEmpty', () {
      q.add(1, 'second');
      expect(q.isNotEmpty, isTrue, reason: 'there is work waiting');
      expect(q.isReady, isFalse, reason: 'but the gap must not be closed early');
    });
  });

  group('bookkeeping', () {
    late OrderedSegmentQueue<String> q;
    setUp(() => q = OrderedSegmentQueue<String>());

    test('nextOrder only advances when a segment is actually released', () {
      q.add(1, 'second');
      expect(q.nextOrder, 0);
      q.takeNext();
      expect(q.nextOrder, 0, reason: 'nothing was released, so nothing advanced');
      q.add(0, 'first');
      q.takeNext();
      expect(q.nextOrder, 1);
      q.takeNext();
      expect(q.nextOrder, 2);
    });

    test('length counts gaps as waiting work', () {
      q
        ..add(0, 'a')
        ..add(5, 'f');
      expect(q.length, 2);
    });

    test('clear resets the cursor for the next reply', () {
      q
        ..add(0, 'a')
        ..add(1, 'b');
      q.takeNext();
      q.clear();

      expect(q, isEmpty);
      expect(q.nextOrder, 0);
      // A new reply must start able to play its first segment immediately.
      q.add(0, 'next reply');
      expect(q.takeNext(), 'next reply');
    });

    test('a re-submitted order replaces rather than duplicates', () {
      q
        ..add(0, 'first')
        ..add(0, 'first again');
      expect(q.length, 1);
      expect(q.takeNext(), 'first again');
      expect(q.takeNext(), isNull);
    });
  });
}
