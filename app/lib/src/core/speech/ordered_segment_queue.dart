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
/// ## Two different things a gap can mean
///
/// Sorting is not enough on its own: a segment that has not arrived yet is
/// *missing*, and a sorted list would still hand back the one behind it. So there
/// is a cursor, and [takeNext] returns null while the segment whose turn it is has
/// not arrived.
///
/// That is correct, and it is also how this class can hang, because a gap has two
/// very different meanings:
///
///  * **still coming** — the encode is running. Waiting is right, and it ends.
///  * **never coming** — the encode failed, or its reply was superseded. Waiting
///    is wrong, and a bare wait here never ends. That was a real hang: the reply
///    played its first part and then sat on "playing" forever.
///
/// So the cursor distinguishes them. [markUnavailable] records a gap that is
/// closed and will not be filled, and [takeNext] steps over those immediately.
/// [skipPermanentGaps] is for the case where a gap exists but nobody recorded why
/// — the caller must only use it once it knows no encode is in flight and no more
/// text is outstanding, i.e. once waiting can no longer help.
library;

/// A FIFO that accepts items out of order and releases them strictly in
/// submission order.
///
/// [order] values must be non-negative and handed out in increasing sequence,
/// starting at 0. That is what a counter produces, and it is the only
/// assumption; an order that is never delivered must be closed with
/// [markUnavailable] or passed by [skipPermanentGaps], or [takeNext] waits for it
/// forever.
class OrderedSegmentQueue<T> {
  final Map<int, T> _byOrder = <int, T>{};
  final Set<int> _unavailable = <int>{};
  int _nextOrder = 0;

  /// The order [takeNext] is waiting for.
  int get nextOrder => _nextOrder;

  /// Orders that were closed without producing audio, for reporting.
  Set<int> get lostOrders => Set<int>.unmodifiable(_unavailable);

  /// Segments received but not yet released, ascending by order.
  List<T> get pending {
    final orders = _byOrder.keys.toList()..sort();
    return <T>[for (final o in orders) _byOrder[o]!];
  }

  /// True if anything is waiting to be played, in any order.
  bool get isNotEmpty => _byOrder.isNotEmpty;

  /// True if nothing is waiting at all.
  bool get isEmpty => _byOrder.isEmpty;

  /// True if [order] has audio, or has already been played.
  ///
  /// Lets the caller tell "this segment is accounted for" from "this segment was
  /// never filed", which is the difference between leaving a hole for the player
  /// to wait on and closing it.
  bool hasOrder(int order) =>
      _byOrder.containsKey(order) || _unavailable.contains(order);

  /// True if the next segment in sequence has arrived and can be played now.
  ///
  /// This is deliberately not the same as [isNotEmpty]. A reply with one segment
  /// still encoding and three already done has work waiting but is not ready: the
  /// gap must not be closed by playing segment 3 early.
  bool get isReady => _byOrder.containsKey(_nextOrder);

  /// How many segments are waiting in total, including gaps.
  int get length => _byOrder.length;

  /// Records [item] as the segment with submission [order].
  void add(int order, T item) {
    _byOrder[order] = item;
    // Audio arriving for an order previously written off is a contradiction, and
    // keeping the real item is the only sensible reading of it.
    _unavailable.remove(order);
  }

  /// Records that [order] will never produce audio.
  ///
  /// After this, [takeNext] steps over it instead of waiting, so one lost segment
  /// cannot strand every segment behind it.
  void markUnavailable(int order) {
    _byOrder.remove(order);
    _unavailable.add(order);
  }

  /// Returns the next segment in sequence and advances, or null if it has not
  /// arrived yet and is not known to be lost.
  T? takeNext() {
    while (_unavailable.contains(_nextOrder)) {
      _nextOrder++;
    }
    if (!_byOrder.containsKey(_nextOrder)) return null;
    final item = _byOrder.remove(_nextOrder);
    _nextOrder++;
    return item;
  }

  /// Steps over gaps that nothing can fill any more.
  ///
  /// Only legal once the caller knows waiting has stopped being possible — no
  /// encode in flight and no more text outstanding. It walks [nextOrder] forward
  /// over every order with nothing behind it, and stops as soon as there is
  /// nothing left at all, so it cannot run away.
  void skipPermanentGaps() {
    while (!_byOrder.containsKey(_nextOrder)) {
      var laterExists = false;
      for (final k in _byOrder.keys) {
        if (k > _nextOrder) {
          laterExists = true;
          break;
        }
      }
      if (!laterExists) break;
      _nextOrder++;
    }
  }

  /// Forgets everything, including the cursor. For a new reply.
  void clear() {
    _byOrder.clear();
    _unavailable.clear();
    _nextOrder = 0;
  }
}
