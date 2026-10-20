// The app must WAIT for macOS to finalize the recording before reading it.
//
// `stop()` returns the path while `AVCaptureAudioFileOutput` is still
// writing: the header declares a 0-byte `data` chunk and the file keeps
// growing. Reading it then yields silence, and Whisper answers a single
// hallucinated word ("you") for whatever the user says.
//
// This test drives the real wait helper against a writer that behaves the
// way macOS does — growing for a while, then patching the header — and
// asserts the app does not return until the file is genuinely finalized.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/speech_service.dart';

void main() {
  test('the app waits for a late-finalizing recording', () async {
    final dir = Directory.systemTemp.createTempSync('finalize_wait');
    final file = File('${dir.path}/rec.wav');

    // Start with an unfinalized header and a zero-length data chunk.
    file.writeAsBytesSync(_wav(payload: 0, declared: 0));

    // A writer that grows the file for a while (macOS behaviour) and only
    // then patches the header with the real size.
    final writer = () async {
      for (var tick = 0; tick < 5; tick++) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        // Still recording: header still says 0, payload grows.
        file.writeAsBytesSync(_wav(payload: 4096 * (tick + 1), declared: 0));
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      // Recording stopped: the writer patches the header.
      file.writeAsBytesSync(_wav(payload: 4096 * 5, declared: 4096 * 5));
    }();

    await SpeechService.awaitRecordingFinalizedForTest(file.path);
    await writer;


    expect(SpeechService.wavFinalizedForTest(file.path), isTrue,
        reason: 'the app must not return before the header is finalized');

    // And the audio must be decodable, not silence.
    final pcm =
        await SpeechService.decodeToPcmForTest(file.readAsBytesSync());
    expect(pcm.length, greaterThan(0));
    dir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 1)));
}

/// A 16 kHz 16-bit mono WAV. [declared] is the size written into the `data`
/// chunk header; [payload] is the number of bytes actually present.
Uint8List _wav({required int payload, required int declared}) {
  final bytes = Uint8List(44 + payload);
  final bd = ByteData.sublistView(bytes);
  void str(int off, String s) {
    for (var i = 0; i < s.length; i++) {
      bd.setUint8(off + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  bd.setUint32(4, 36 + payload, Endian.little);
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
  bd.setUint32(40, declared, Endian.little);
  for (var i = 44; i < bytes.length; i += 2) {
    bd.setInt16(i, (i * 37) % 20000 - 10000, Endian.little);
  }
  return bytes;
}
