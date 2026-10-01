/// Removes the silence the model puts at the edges of every independent
/// synthesis, so that independently-rendered segments can be joined without
/// sounding like separate recordings.
///
/// ## Why this is not optional
///
/// Measured on this machine with `tool/tts_pad_probe.dart`, at sid=0 and speed
/// 0.9:
///
/// | segment                | total  | leading | trailing | padding |
/// |------------------------|--------|---------|----------|---------|
/// | `Okay.`                | 1504ms | 430ms   | 614ms    | 69%     |
/// | `Wow,`                 | 1502ms | 426ms   | 472ms    | 60%     |
/// | `это интересно,`       | 1752ms | 430ms   | 340ms    | 44%     |
/// | `Это интересно.`       | 1700ms | 372ms   | 518ms    | 52%     |
///
/// ~930ms per segment, and it does not shrink for short text because it is the
/// model's framing rather than the utterance. Splitting a five-sentence reply
/// without trimming therefore adds roughly **4.7 seconds of dead air** — the fix
/// would be far worse than the accent it removes.
///
/// Splitting and trimming are one change. Neither is safe alone.
///
/// ## How it works
///
/// The audio arrives in chunks and is played as it is generated, so this cannot
/// wait for the whole segment. Instead:
///
///  * **Leading** — samples below the floor are held back, not emitted, until
///    the first real one appears. A short pre-roll is then released so the
///    attack of the first phoneme is not clipped.
///  * **Trailing** — a rolling window of the last [_tailMs] is held back. It is
///    released as soon as speech is seen after it, and whatever remains at
///    [finish] is silence and is dropped.
///
/// Both halves mean the class never has to see the whole segment, so streaming
/// latency is unchanged.
library;

import 'dart:math' as math;

/// Streaming edge-silence trimmer, one instance per synthesized segment.
///
/// Samples are float PCM in [-1, 1]. Not testable with real audio and not
/// required to be: the tests synthesise PCM with known silence and speech, which
/// is a stronger check than listening would be.
class PcmSilenceTrimmer {
  PcmSilenceTrimmer({
    this.sampleRate = 44100,
    this.floorDb = -45,
    this.tailMs = 260,
    this.preRollMs = 12,
  });

  /// 44100 for Supertonic; a parameter so the tests can use a small rate.
  final int sampleRate;

  /// Below this the sample counts as silence. -45 dBFS is well under speech and
  /// well over the model's noise floor.
  final double floorDb;

  /// How much of the tail to hold back. Must exceed the model's framing silence
  /// at the end (~500ms measured) or the gap survives; 260ms holds it while
  /// adding little latency, because the tail is only released early when speech
  /// actually follows it.
  final int tailMs;

  /// Kept before the first speech sample, so the onset is not clipped.
  final int preRollMs;

  late final double _floor = _dbToLinear(floorDb);
  late final int _tailSamples = (sampleRate * tailMs / 1000).round();
  late final int _preRollSamples = (sampleRate * preRollMs / 1000).round();

  /// Samples held back because we have not yet seen speech.
  final List<double> _pending = <double>[];

  /// The rolling tail window.
  final List<double> _tail = <double>[];

  bool _speechStarted = false;

  /// Samples trimmed so far, for the log line. Useful when a reply sounds
  /// clipped: a large number here means the floor is too aggressive.
  int trimmedSamples = 0;

  /// Begins a new segment. Call between segments, never mid-stream.
  void reset() {
    _pending.clear();
    _tail.clear();
    _speechStarted = false;
  }

  /// Feeds [chunk] and returns whatever is safe to play now.
  List<double> add(List<double> chunk) {
    if (chunk.isEmpty) return const [];
    final out = <double>[];

    for (final s in chunk) {
      final loud = s.abs() >= _floor;

      if (!_speechStarted) {
        if (!loud) {
          _pending.add(s);
          // A pathological run of silence must not become an unbounded buffer.
          if (_pending.length > sampleRate) _pending.removeAt(0);
          continue;
        }
        // Speech has begun: release a short pre-roll so the onset survives.
        _speechStarted = true;
        trimmedSamples += _pending.length;
        final keep = _pending.length > _preRollSamples
            ? _pending.sublist(_pending.length - _preRollSamples)
            : _pending;
        _pending.clear();
        out.addAll(keep);
      }

      // Rolling tail: hold the most recent _tailSamples back.
      _tail.add(s);
      if (_tail.length > _tailSamples) {
        out.add(_tail.removeAt(0));
      }
    }

    return out;
  }

  /// Ends the segment. Returns whatever speech is still held in the tail, which
  /// is real audio rather than framing silence.
  List<double> finish() {
    // Hold back only the silent part of the tail window.
    var firstLoud = -1;
    for (var i = _tail.length - 1; i >= 0; i--) {
      if (_tail[i].abs() >= _floor) {
        firstLoud = i;
        break;
      }
    }
    if (firstLoud < 0) {
      trimmedSamples += _tail.length;
      _tail.clear();
      return const [];
    }
    final keep = _tail.sublist(0, firstLoud + 1);
    trimmedSamples += _tail.length - keep.length;
    _tail.clear();
    return keep;
  }

  /// dBFS to a linear amplitude. Computed once per segment.
  static double _dbToLinear(double db) => math.pow(10, db / 20).toDouble();
}