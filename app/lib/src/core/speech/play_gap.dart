/// Tracks the audible pause between consecutive played TTS segments.
///
/// The streaming engine plays "gapless" by starting the next segment on the
/// second player slightly BEFORE the previous one ends (negative/zero gaps). A
/// real gap appears only when the next segment is not ready in time (synthesis
/// or input lag). This small, dependency-free monitor records every gap so the
/// app can log it and tests can assert it stays small ("no big silence between
/// TTS lines").
class PlayGapMonitor {
  PlayGapMonitor(this.nowMs);

  /// Monotonic millisecond clock (injected so tests can drive time).
  final int Function() nowMs;

  int? _prevEndMs;
  int _maxGapMs = 0;
  final List<int> _gaps = [];

  int get maxGapMs => _maxGapMs;

  /// Every recorded gap between consecutive segments, in ms.
  List<int> get gaps => List.unmodifiable(_gaps);

  /// Call when a segment starts playing. Returns the gap since the previous
  /// segment ended (0 when there was none).
  int segmentStarted() {
    final start = nowMs();
    final prev = _prevEndMs;
    if (prev == null) return 0;
    final gap = start - prev;
    _gaps.add(gap);
    if (gap > _maxGapMs) _maxGapMs = gap;
    return gap;
  }

  /// Call when a segment has finished playing (sets the previous-end mark).
  void segmentEnded() => _prevEndMs = nowMs();

  void reset() {
    _prevEndMs = null;
    _maxGapMs = 0;
    _gaps.clear();
  }
}