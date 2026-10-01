// The trimmer's tests, run without flutter_tester and without any model.
//
// Real audio needs the 141 MB TTS and a worker isolate; this needs nothing but
// arithmetic, and it is a STRONGER check than listening because the expected
// numbers are known exactly. `test/speech/pcm_silence_trimmer_test.dart` holds
// the same cases for CI.
//
//   dart run tool/trimmer_check.dart
import 'dart:io';

import '../lib/src/core/speech/pcm_silence_trimmer.dart';

var _pass = 0;
final _fail = <String>[];

/// Speech is 0.5 amplitude; silence is 0.
List<double> speech(int n) => List.filled(n, 0.5);
List<double> silence(int n) => List.filled(n, 0.0);

void check(String label, bool ok, String detail) {
  if (ok) {
    _pass++;
    stdout.writeln('  PASS  $label');
  } else {
    _fail.add('$label\n      $detail');
    stdout.writeln('  FAIL  $label');
  }
}

int loud(List<double> s, PcmSilenceTrimmer t) {
  var n = 0;
  for (final v in s) {
    if (v.abs() >= 1e-9) n++;
  }
  return n;
}

void main() {
  const sr = 1000; // 1 kHz so a millisecond is 1000 samples
  final ms = (int n) => n * sr ~/ 1000;

  stdout.writeln('the measured shape: 430ms lead, ~500ms tail, speech between\n');

  // ---- the case that matters: a real segment out of the pad probe -----------
  {
    final t = PcmSilenceTrimmer(sampleRate: sr, tailMs: 260, preRollMs: 12);
    final seg = [...silence(ms(430)), ...speech(ms(400)), ...silence(ms(500))];
    final out = <double>[];
    // fed in the chunk sizes the worker actually delivers
    for (var i = 0; i < seg.length; i += 40) {
      out.addAll(t.add(seg.sublist(i, (i + 40).clamp(0, seg.length))));
    }
    out.addAll(t.finish());

    final leadMs = out.take(ms(60)).where((v) => v.abs() > 1e-9).isEmpty
        ? null
        : out.indexWhere((v) => v.abs() > 1e-9) / sr * 1000;
    check('leading 430ms is trimmed', leadMs != null && leadMs <= 15,
        'first sound at ${leadMs?.round()}ms, want <=15ms');
    check('trailing 500ms is trimmed',
        out.reversed.take(ms(120)).where((v) => v.abs() > 1e-9).isEmpty,
        'sound within the last 120ms of the output');
    check('the 400ms of speech all survives',
        loud(out, t) >= ms(380), 'kept ${loud(out, t)} of ${ms(400)} samples');
  }

  // ---- what the app actually feeds it --------------------------------------
  stdout.writeln('\nsegment lengths a 5-sentence reply produces\n');
  for (final n in [1, 2, 3, 5, 8]) {
    final t = PcmSilenceTrimmer(sampleRate: sr);
    var kept = 0;
    final speechPerPart = ms(700);
    for (var p = 0; p < n; p++) {
      t.reset();
      final seg = [
        ...silence(ms(430)),
        ...speech(speechPerPart),
        ...silence(ms(500))
      ];
      final out = <double>[];
      for (var i = 0; i < seg.length; i += 40) {
        out.addAll(t.add(seg.sublist(i, (i + 40).clamp(0, seg.length))));
      }
      out.addAll(t.finish());
      kept += loud(out, t);
    }
    // kept is a SAMPLE COUNT and sr is samples per SECOND, so the conversion is
    // /sr*1000. Printing kept/sr as "ms" showed 700ms of speech as "1ms", which
    // reads as the trimmer having eaten everything.
    final rawMs = n * (430 + 700 + 500);
    final keptMs = kept / sr * 1000;
    stdout.writeln('  $n parts: raw ${rawMs.round()}ms of audio with '
        '${(n * 930)}ms of padding -> kept ${keptMs.round()}ms '
        '(padding removed: ${(100 - keptMs / rawMs * 100).round()}%)');
    check('$n parts: no padding survives', keptMs <= n * 700 * 1.05,
        'kept ${keptMs.round()}ms against ${n * 700}ms of speech');
  }

  // ---- edge cases -----------------------------------------------------------
  stdout.writeln('\nedge cases\n');
  {
    final t = PcmSilenceTrimmer(sampleRate: sr);
    check('all silence yields nothing', t.finish().isEmpty && t.add(silence(ms(50))).isEmpty,
        'silence must not become audio');
  }
  {
    final t = PcmSilenceTrimmer(sampleRate: sr);
    final out = [...t.add(silence(ms(200))), ...t.add(speech(ms(50))), ...t.finish()];
    check('a long silent lead does not buffer without bound',
        t.trimmedSamples <= ms(210), 'trimmed ${t.trimmedSamples}');
    check('and the speech still arrives', loud(out, t) > 0, 'speech was lost');
  }
  {
    final t = PcmSilenceTrimmer(sampleRate: sr, preRollMs: 12);
    final out = <double>[...t.add(silence(ms(50))), ...t.add(speech(ms(50))), ...t.finish()];
    final onset = out.indexWhere((v) => v.abs() > 1e-9);
    check('a pre-roll keeps the onset', onset >= 0 && onset < ms(20),
        'first sound at sample $onset');
  }
  {
    final t = PcmSilenceTrimmer(sampleRate: sr);
    final a = <double>[...t.add(speech(ms(100))), ...t.finish()];
    t.reset();
    final b = <double>[...t.add(speech(ms(100))), ...t.finish()];
    check('reset makes segments independent', a.length == b.length,
        '${a.length} then ${b.length} — state leaked across segments');
  }
  {
    final t = PcmSilenceTrimmer(sampleRate: sr);
    t.add(speech(ms(10)));
    final before = t.trimmedSamples;
    t.add(const []);
    check('an empty chunk changes nothing', t.trimmedSamples == before, 'moved');
  }
  {
    final t = PcmSilenceTrimmer(sampleRate: sr);
    var total = 0;
    for (var i = 0; i < 100; i++) {
      total += t.add(silence(ms(20))).length;
    }
    total += t.finish().length;
    check('a whole reply of silence stays bounded', total < ms(2100),
        'emitted ${total} samples for pure silence');
  }

  stdout.writeln('\n${'=' * 70}');
  stdout.writeln('$_pass passed, ${_fail.length} failed');
  for (final f in _fail) {
    stdout.writeln('\nFAILED: $f');
  }
  exit(_fail.isEmpty ? 0 : 1);
}