/// Holds encoded audio segments until they can be played, and hands them out in
/// the order they were **submitted** rather than the order they finished
/// encoding.
///
/// ## Why this exists
///
/// Each segment is encoded to OGG by its own ffmpeg process, and they are
/// launched concurrently as the audio arrives. ffmpeg's runtime varies with its
/// input, so a later segment can and does finish before an earlier one. The queue
/// used to be a plain list that segments were appended to as each encode
/// completed, which meant the fastest encode was played first.
///
/// That is how a reply came out with its sentences in the wrong order: a bubble
/// reading `russian part. english part.` was spoken as `english part. russian
/// part.` A single synthesis used to make the race rare; splitting a reply into
/// six independently-rendered segments — which is what per-language rendering
/// requires — made it the common case.
///
/// Sorting alone is not enough, and this is the part worth being careful about.
/// If segment 1 arrives before segment 0 and is simply inserted at the head,
/// then the next read returns segment 1 and the reply is still wrong. The gap
/// between "arrived" and "may be played" has to be held open, so there is a
/// cursor: [takeNext] returns null while the segment whose turn it is has not
/// arrived yet, and the caller waits.
library;

/// A FIFO that accepts items out of order and releases them strictly in
/// submission order.
///
/// [order] values must be non-negative and handed out in increasing sequence,
/// starting at 0. That is what a counter produces, and it is the only
/// assumption; gaps in the sequence would stall [takeNext] forever.
class OrderedSegmentQueue<T> {
  final Map<int, T> _byOrder = <int, T>{};
  int _nextOrder = 0;

  /// The order [takeNext] is waiting for.
  int get nextOrder => _nextOrder;

  /// Segments received but not yet released, ascending by order.
  List<T> get pending {
    final orders = _byOrder.keys.toList()..sort();
    return <T>[for (final o in orders) _byOrder[o]!];
  }

  /// True if anything is waiting to be played, in any order.
  bool get isNotEmpty => _byOrder.isNotEmpty;

  /// True if nothing is waiting at all.
  bool get isEmpty => _byOrder.isEmpty;

  /// True if the next segment in sequence has arrived and can be played now.
  ///
  /// This is deliberately not the same as [isNotEmpty]. A reply with one segment
  /// still encoding and three already done has work waiting but is not ready: the
  /// gap must not be closed by playing segment 3 early.
  bool get isReady => _byOrder.containsKey(_nextOrder);

  /// How many segments are waiting in total, including gaps.
  int get length => _byOrder.length;

  /// Records [item] as the segment with submission [order].
  void add(int order, T item) => _byOrder[order] = item;

  /// Returns the next segment in sequence and advances, or null if it has not
  /// arrived yet.
  T? takeNext() {
    if (!_byOrder.containsKey(_nextOrder)) return null;
    final item = _byOrder.remove(_nextOrder);
    _nextOrder++;
    return item;
  }

  /// Forgets everything, including the cursor. For a new reply.
  void clear() {
    _byOrder.clear();
    _nextOrder = 0;
  }
}
