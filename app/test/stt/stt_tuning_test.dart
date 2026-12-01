// The dynamic audio context is the STT speed fix. It must scale with the
// actual clip length (whisper.cpp otherwise pads every clip to 30 s), and it
// must never produce an invalid (zero or negative) context.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/stt/stt_tuning.dart';

void main() {
  test('short clips get the minimum safe context', () {
    expect(sttAudioContext(16000), 650); // 1 s -> 650 floor
    expect(sttAudioContext(8000), 650); // 0.5 s -> 650 floor
  });

  test('context scales with clip length, capped at the model maximum', () {
    final c = sttAudioContext(10 * 16000); // 10 s
    expect(c, greaterThan(1000));
    expect(c % 32, 0);
    expect(sttAudioContext(16 * 16000), 1500); // 30 s model cap
  });

  test('never returns a negative or zero context', () {
    expect(sttAudioContext(0), 650);
    expect(sttAudioContext(-1), 650);
  });
}
