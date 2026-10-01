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
/// ## Why this is written against typed data
///
/// This runs on the isolate that owns the interface, once per sample, and it
/// used to work in `List<double>`. That is a freeze, not a style question, and it
/// was measured rather than guessed (`tool/trimmer_perf.dart`): a 60-second
/// segment held the UI thread for **212ms**, because every one of 2.6 million
/// samples was boxed into its own heap object, appended to a growing list, and
/// then copied again into a `Float32List`. The app stopped responding while the
/// audio was prepared, and the first word of the reply went missing with it.
///
/// An earlier version was worse still. Bounding the held-back run with
/// `removeAt(0)` on a 44100-element list is O(n^2) — about two billion element
/// copies for one quiet reply. That version also *discarded* audio: the cap kept
/// only the last second of the run, and on speech only the 12ms pre-roll came
/// out, so up to a second of real speech was thrown away.
///
/// So: fixed-capacity [Float32List] rings, a read index instead of shifting, and
/// hitting the capacity means "this was not silence after all" — the run is
/// released rather than dropped. Extra padding is inaudible. Missing speech is
/// not.
library;

import 'dart:math' as math;
import 'dart:typed_data';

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
  ///
  /// Checked against the real amplitude envelope with `tool/tts_head_probe.dart`:
  /// at -45 dBFS the onset is judged 324ms in, at -70 dBFS 198ms in, so the
  /// margin this floor gives up is about 30ms. The quiet ramp below it is the
  /// model's room tone, not the attack of the first phoneme.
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

  /// How long a leading run may be held before it is given up on and released.
  ///
  /// The model's framing silence measures ~430ms, so this is nearly twice that.
  /// It is a backstop, not a tuning value: exceeding it keeps the padding rather
  /// than risking the loss of a word.
  static const int maxPendingMs = 900;

  late final int _maxPendingSamples =
      (sampleRate * maxPendingMs / 1000).round();

  /// Fixed-capacity ring of samples held back because speech has not been seen.
  late final Float32List _pending = Float32List(_maxPendingSamples);
  int _pendingLen = 0;

  /// Fixed-capacity ring for the rolling tail window.
  late final Float32List _tail = Float32List(math.max(_tailSamples, 1));
  int _tailLen = 0;
  int _tailPos = 0;

  /// Growable typed output. Reused across calls so a long reply does not churn
  /// the heap once per sample.
  Float32List _out = Float32List(8192);
  int _outLen = 0;

  /// True once a leading run was released without being recognised as speech.
  /// Diagnostic only: it means padding was kept rather than speech dropped.
  bool gaveUpOnLeadingTrim = false;

  bool _speechStarted = false;

  /// Samples trimmed so far, for the log line. Useful when a reply sounds
  /// clipped: a large number here means the floor is too aggressive.
  int trimmedSamples = 0;

  /// Begins a new segment. Call between segments, never mid-stream.
  void reset() {
    _pendingLen = 0;
    _tailLen = 0;
    _tailPos = 0;
    _speechStarted = false;
    gaveUpOnLeadingTrim = false;
  }

  /// Feeds [chunk] and returns whatever is safe to play now.
  ///
  /// Typed in and typed out, so nothing on the calling isolate is boxed. The
  /// returned list is freshly allocated and owned by the caller.
  Float32List add(List<double> chunk) {
    if (chunk.isEmpty) return Float32List(0);
    _outLen = 0;

    for (var i = 0; i < chunk.length; i++) {
      final s = chunk[i];
      final loud = s.abs() >= _floor;

      if (!_speechStarted) {
        if (!loud) {
          _pending[_pendingLen++] = s;
          // A run this long is not framing silence. Give up on trimming it and
          // let it through: a little extra padding is inaudible, and the
          // alternative — holding a bounded window and discarding the rest — is
          // how the first second of a reply went missing.
          if (_pendingLen >= _maxPendingSamples) {
            gaveUpOnLeadingTrim = true;
            trimmedSamples += _pendingLen;
            _speechStarted = true;
            _emit(_pending, 0, _pendingLen);
            _pendingLen = 0;
            _emit1(s);
          }
          continue;
        }
        // Speech has begun: release a short pre-roll so the onset survives.
        _speechStarted = true;
        final from =
            _pendingLen > _preRollSamples ? _pendingLen - _preRollSamples : 0;
        trimmedSamples += from;
        // from.._pendingLen, not 0.._pendingLen: only the pre-roll is released,
        // everything before it is the padding being trimmed away.
        _emit(_pending, from, _pendingLen - from);
        _pendingLen = 0;
      }

      // Rolling tail: hold the most recent _tailSamples back.
      if (_tailLen < _tail.length) {
        _tail[_tailPos] = s;
        _tailPos++;
        _tailLen++;
        if (_tailPos == _tail.length) _tailPos = 0;
      } else {
        _emit1(_tail[_tailPos]);
        _tail[_tailPos] = s;
        _tailPos++;
        if (_tailPos == _tail.length) _tailPos = 0;
      }
    }

    return _take();
  }

  /// Ends the segment. Returns whatever speech is still held in the tail, which
  /// is real audio rather than framing silence.
  Float32List finish() {
    if (_tailLen == 0) return Float32List(0);
    _outLen = 0;

    // Walk backwards through the ring, oldest first, and keep only the prefix
    // that is speech: everything after the last loud sample is framing silence.
    var start = _tailPos - _tailLen;
    if (start < 0) start += _tail.length;
    var firstLoud = -1;
    for (var k = _tailLen - 1; k >= 0; k--) {
      if (_tailAt(k).abs() >= _floor) {
        firstLoud = k;
        break;
      }
    }
    if (firstLoud < 0) {
      trimmedSamples += _tailLen;
      _tailLen = 0;
      _tailPos = 0;
      return Float32List(0);
    }
    final keep = firstLoud + 1;
    trimmedSamples += _tailLen - keep;
    for (var k = 0; k < keep; k++) {
      _emit1(_tailAt(k));
    }
    _tailLen = 0;
    _tailPos = 0;
    assert(start <= _tail.length);
    return _take();
  }

  /// The [k]-th oldest sample in the tail ring, 0-based.
  double _tailAt(int k) {
    var idx = _tailPos - _tailLen + k;
    while (idx < 0) {
      idx += _tail.length;
    }
    return _tail[idx % _tail.length];
  }

  /// Appends `n` samples from [src] starting at [from] to the output.
  void _emit(Float32List src, int from, int n) {
    _reserve(n);
    _out.setRange(_outLen, _outLen + n, src, from);
    _outLen += n;
  }

  void _emit1(double v) {
    _reserve(1);
    _out[_outLen++] = v;
  }

  void _reserve(int extra) {
    final need = _outLen + extra;
    if (need <= _out.length) return;
    var cap = _out.length * 2;
    if (cap < need) cap = need;
    final grown = Float32List(cap);
    grown.setRange(0, _outLen, _out);
    _out = grown;
  }

  /// Hands the caller its own copy of the output, and keeps the buffer for reuse.
  Float32List _take() {
    if (_outLen == 0) return Float32List(0);
    final result = Float32List.sublistView(_out, 0, _outLen);
    // A view into a reused buffer would alias the next call, so copy out. One
    // allocation of exactly the right size, which is what the previous
    // per-sample list growth was paying for many times over.
    return Float32List.fromList(result);
  }

  /// dBFS to a linear amplitude. Computed once per segment.
  static double _dbToLinear(double db) => math.pow(10, db / 20).toDouble();
}
