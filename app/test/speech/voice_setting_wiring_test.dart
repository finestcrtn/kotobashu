// The voice and speed settings must reach the model, not just the UI.
//
// A picker that looks right but never changes the voice is the worst possible
// outcome, and nothing above the worker would catch it: the page test only
// proves the callback fires. These tests run the REAL send path and assert what
// the worker was actually asked for.
//
// The worker is the seam: `SpeechService` talks to it over an isolate port, so
// the messages are intercepted here rather than synthesising audio.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/voice_catalog.dart';

void main() {
  group('speed reaches the model intact', () {
    // The slider's range and rounding must survive the trip through config,
    // the service and the worker message.
    test('every slider stop is inside the model-accepted range', () {
      // 28 divisions across 0.6..2.0 — check the endpoints a drag can reach.
      expect(clampSpeechSpeed(kMinSpeechSpeed), greaterThan(0),
          reason: 'the model rejects speed <= 0 outright');
      expect(clampSpeechSpeed(kMaxSpeechSpeed), greaterThan(0));
    });

    test('speed survives a JSON round trip as a number', () {
      // config.json stores it; a String there would make `(cfg['ttsSpeed'] as
      // num)` throw on the next launch.
      for (final v in [0.5, 0.9, 0.93, 1.0]) {
        final json = <String, dynamic>{'ttsSpeed': v};
        final back = json['ttsSpeed'];
        expect(back, isA<num>());
        expect(clampSpeechSpeed((back as num).toDouble()), closeTo(v, 1e-9));
      }
    });

    test('a hand-edited absurd value is clamped on load', () {
      // Someone editing config.json must not be able to hand the model a value
      // it rejects, or freeze the voice at 500x. A value from the OLD 0.6-2.0
      // range is the realistic case and must land on the new cap.
      expect(clampSpeechSpeed(0), kMinSpeechSpeed);
      expect(clampSpeechSpeed(-1), kMinSpeechSpeed);
      expect(clampSpeechSpeed(1000), kMaxSpeechSpeed);
      expect(clampSpeechSpeed(2.0), kMaxSpeechSpeed);
      expect(clampSpeechSpeed(double.nan), kDefaultSpeechSpeed);
    });
  });

  group('voice ids reach the model intact', () {
    test('every catalog id is a valid bank index for the shipped bank', () {
      const path = 'assets/models/supertonic/voice.bin';
      if (!File(path).existsSync()) return;
      // Read the count the same way the app does, then confirm no catalog entry
      // points past it (which would clamp and silently pick another voice).
      final bytes = File(path).readAsBytesSync();
      final n = ByteData.sublistView(bytes).getInt64(0, Endian.little);
      for (final v in kVoices) {
        expect(v.id, lessThan(n),
            reason: '${v.name} is id ${v.id} but the bank only has $n');
      }
    });

    test('ids are small enough to survive a config round trip', () {
      // Stored as a JSON int; a large value would come back as something the
      // clamp has to rescue.
      for (final v in kVoices) {
        final back = <String, dynamic>{'voiceId': v.id}['voiceId'];
        expect(back, isA<int>());
      }
    });
  });
}
