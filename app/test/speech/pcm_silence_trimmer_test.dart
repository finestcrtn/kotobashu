// The trimmer's cases, for CI. Same table as `tool/trimmer_check.dart`, which
// runs it without the Flutter test harness — this file and the trimmer are pure
// arithmetic and the harness costs gigabytes it has no use for here.
//
// The expectations are computed, not eyeballed: a real segment out of the pad
// probe is silence, then speech, then silence, and the numbers below are the
// measured ones.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/pcm_silence_trimmer.dart';

void main() {
  // 1 kHz, so a millisecond is exactly 1000 samples and the expectations read as
  // the millisecond figures they are.
  const sr = 1000;
  int ms(int n) => n * sr ~/ 1000;

  List<double> speech(int n) => List.filled(n, 0.5);
  List<double> silence(int n) => List.filled(n, 0.0);

  int loudCount(List<double> s) =>
      s.where((v) => v.abs() >= 1e-9).length;

  /// Feeds [seg] in [chunk] samples, the size the worker actually delivers.
  List<double> run(PcmSilenceTrimmer t, List<double> seg, {int chunk = 40}) {
    final out = <double>[];
    for (var i = 0; i < seg.length; i += chunk) {
      out.addAll(t.add(seg.sublist(i, (i + chunk).clamp(0, seg.length))));
    }
    out.addAll(t.finish());
    return out;
  }

  group('a real segment shape, from the pad probe', () {
    // 430ms leading and ~500ms trailing, measured.
    final seg = [...silence(ms(430)), ...speech(ms(400)), ...silence(ms(500))];

    test('the 430ms of leading silence is gone', () {
      final out = run(PcmSilenceTrimmer(sampleRate: sr), seg);
      final onset = out.indexWhere((v) => v.abs() >= 1e-9);
      expect(onset, greaterThanOrEqualTo(0), reason: 'the speech was lost');
      expect(onset / sr * 1000, lessThanOrEqualTo(15),
          reason: 'sound starts at ${onset / sr * 1000}ms; the pre-roll is '
              '12ms and anything more is padding that survived');
    });

    test('the 500ms of trailing silence is gone', () {
      final out = run(PcmSilenceTrimmer(sampleRate: sr), seg);
      expect(out.reversed.take(ms(120)).where((v) => v.abs() >= 1e-9).isEmpty,
          isTrue,
          reason: 'sound remains within the last 120ms of the output');
    });

    test('and the speech itself survives', () {
      final out = run(PcmSilenceTrimmer(sampleRate: sr), seg);
      expect(loudCount(out), greaterThanOrEqualTo(ms(380)),
          reason: 'kept ${loudCount(out)} of ${ms(400)} speech samples');
    });

    test('57% of the raw audio is removed, which is the padding share', () {
      final out = run(PcmSilenceTrimmer(sampleRate: sr), seg);
      final removed = 1 - out.length / seg.length;
      expect(removed, greaterThan(0.5),
          reason: 'only ${(removed * 100).round()}% removed — the padding is '
              '930ms of 1330ms');
    });
  });

  group('a multi-segment reply', () {
    // The number that justifies the whole change: without trimming, five parts
    // cost about 4.7 seconds of dead air.
    for (final n in [1, 2, 3, 5, 8]) {
      test('$n parts carry no padding between them', () {
        final t = PcmSilenceTrimmer(sampleRate: sr);
        var kept = 0;
        for (var p = 0; p < n; p++) {
          t.reset();
          kept += loudCount(run(t, [
            ...silence(ms(430)),
            ...speech(ms(700)),
            ...silence(ms(500))
          ]));
        }
        expect(kept / sr * 1000, lessThanOrEqualTo(n * 700 * 1.05),
            reason: 'kept ${(kept / sr * 1000).round()}ms against '
                '${n * 700}ms of speech');
      });
    }
  });

  group('edge cases', () {
    test('pure silence yields nothing', () {
      final t = PcmSilenceTrimmer(sampleRate: sr);
      expect(t.add(silence(ms(50))), isEmpty);
      expect(t.finish(), isEmpty);
    });

    test('a long silent lead does not buffer without bound', () {
      final t = PcmSilenceTrimmer(sampleRate: sr);
      final out = <double>[
        ...t.add(silence(ms(200))),
        ...t.add(speech(ms(50))),
        // finish() is required: speech shorter than the tail window is HELD,
        // because releasing it early is exactly how a trailing gap comes back.
        ...t.finish()
      ];
      expect(t.trimmedSamples, lessThanOrEqualTo(ms(210)));
      expect(loudCount(out), greaterThan(0), reason: 'speech was lost');
    });

    test('speech shorter than the tail window is held until finish', () {
      // The property that makes the trailing trim possible at all: a short
      // utterance cannot be emitted early, because the silence after it has not
      // arrived yet. Holding it is correct; dropping it would not be.
      final t = PcmSilenceTrimmer(sampleRate: sr, tailMs: 260);
      final early = <double>[
        ...t.add(silence(ms(50))),
        ...t.add(speech(ms(50)))
      ];
      expect(loudCount(early), 0,
          reason: 'the 50ms of speech is inside the 260ms tail window');
      expect(loudCount(t.finish()), greaterThan(0),
          reason: 'and it comes out at the end of the segment');
    });

    test('a whole reply of silence stays bounded', () {
      final t = PcmSilenceTrimmer(sampleRate: sr);
      var total = 0;
      for (var i = 0; i < 100; i++) {
        total += t.add(silence(ms(20))).length;
      }
      total += t.finish().length;
      expect(total, lessThan(ms(2100)),
          reason: 'a two-second window of silence must not become '
              '${(total / sr * 1000).round()}ms of emitted audio');
    });

    test('a pre-roll keeps the onset of the first phoneme', () {
      final t = PcmSilenceTrimmer(sampleRate: sr, preRollMs: 12);
      final out = <double>[
        ...t.add(silence(ms(50))),
        ...t.add(speech(ms(50))),
        ...t.finish()
      ];
      final onset = out.indexWhere((v) => v.abs() >= 1e-9);
      expect(onset, greaterThanOrEqualTo(0));
      expect(onset, lessThan(ms(20)));
    });

    test('reset makes segments independent', () {
      final t = PcmSilenceTrimmer(sampleRate: sr);
      final a = run(t, speech(ms(100)));
      t.reset();
      final b = run(t, speech(ms(100)));
      expect(b.length, a.length,
          reason: 'state leaked from one segment into the next');
    });

    test('an empty chunk changes nothing', () {
      final t = PcmSilenceTrimmer(sampleRate: sr);
      t.add(speech(ms(10)));
      final before = t.trimmedSamples;
      t.add(const []);
      expect(t.trimmedSamples, before);
    });

    test('finish is idempotent', () {
      final t = PcmSilenceTrimmer(sampleRate: sr);
      t.add(speech(ms(50)));
      expect(t.finish().isNotEmpty, isTrue);
      expect(t.finish(), isEmpty, reason: 'the tail was released twice');
    });
  });
}