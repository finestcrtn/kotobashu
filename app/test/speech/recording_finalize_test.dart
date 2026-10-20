// Proves the app waits for macOS to FINALIZE the recording before reading it.
//
// On macOS `AVCaptureAudioFileOutput` writes the WAV while recording and
// patches the chunk sizes when it finishes, on another thread, AFTER
// `stop()` has returned the path. Measured on a real capture: right after
// `stop()` the header declared a 0-byte `data` chunk while the file was
// still growing. Reading it then yields silence, and Whisper answers a
// single hallucinated word ("you") for anything the user says.
//
// Linux and Windows write the file synchronously, so this is a macOS-only
// bug — and this test reproduces it by handing the decoder a WAV whose
// header lies about the data size.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/speech_service.dart';

/// A WAV whose `data` chunk header still says 0 bytes while the payload is
/// present — exactly what macOS hands back mid-finalization.
Uint8List _unfinalizedWav(List<int> payload) {
  final bytes = Uint8List(44 + payload.length);
  final bd = ByteData.sublistView(bytes);
  void str(int off, String s) {
    for (var i = 0; i < s.length; i++) {
      bd.setUint8(off + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  bd.setUint32(4, 36 + payload.length, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little);
  bd.setUint16(22, 1, Endian.little);
  bd.setUint32(24, 16000, Endian.little);
  bd.setUint32(28, 32000, Endian.little);
  bd.setUint16(32, 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  str(36, 'data');
  bd.setUint32(40, 0, Endian.little); // NOT finalized yet
  bytes.setRange(44, 44 + payload.length, payload);
  return bytes;
}

void main() {
  test('a WAV whose header declares 0 data bytes still decodes its audio',
      () async {
    // 1 second of a 440 Hz tone, 16-bit 16 kHz.
    final samples = List<int>.generate(16000, (i) {
      final v = (0.4 * 32767 * _sin(2 * 3.14159265358979 * 440 * i / 16000))
          .round();
      return v;
    });
    final payload = Uint8List(samples.length * 2);
    final bd = ByteData.sublistView(payload);
    for (var i = 0; i < samples.length; i++) {
      bd.setInt16(i * 2, samples[i], Endian.little);
    }

    final pcm = await SpeechService.decodeToPcmForTest(_unfinalizedWav(payload));
    expect(pcm.length, 16000,
        reason: 'the payload must be decoded even though the header lies');
    var peak = 0.0;
    for (final v in pcm) {
      if (v.abs() > peak) peak = v.abs();
    }
    expect(peak, greaterThan(0.3),
        reason: 'the decoded audio must not be silence');
  });
}

/// Sine, without pulling in dart:math for a test helper.
double _sin(double x) {
  var term = x;
  var sum = 0.0;
  for (var n = 1; n <= 9; n += 2) {
    sum += term / n;
    term = -term * x * x / ((n + 1) * (n + 2));
  }
  return sum;
}
