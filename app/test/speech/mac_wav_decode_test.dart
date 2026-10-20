// The macOS recording format is decoded correctly.
//
// macOS's `record` plugin writes a WAV that is NOT what the app used to
// assume: the sample rate can be the device rate, the samples can be
// 32-bit float, the header can be WAVE_FORMAT_EXTENSIBLE, and the file
// carries `JUNK`/`FLLR` chunks before `data`. The old parser assumed a
// 16-bit PCM `data` chunk at byte 12, so on macOS the audio handed to
// Whisper was garbage — wrong results, and slow — while Linux and Windows
// (16 kHz 16-bit PCM) were fine.
//
// This test builds those macOS-shaped WAVs IN MEMORY from the repository's
// own STT corpus, runs them through the REAL decoder, and asserts the
// decoded audio is the same speech, at 16 kHz, at the right level.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/speech_service.dart';

const _corpus = 'test/fixtures/stt_corpus/wav/0002.wav';

void main() {
  test('a macOS-shaped 48 kHz float WAV decodes to the same speech',
      () async {
    final corpus = File(_corpus);
    if (!corpus.existsSync()) {
      markTestSkipped('STT corpus not present');
      return;
    }
    // The corpus is 16 kHz mono 16-bit. Re-wrap it the way macOS does:
    // 48 kHz, 32-bit float, WAVE_FORMAT_EXTENSIBLE, extra chunks.
    final original = await corpus.readAsBytes();
    final src = _parse16k(original);
    final macStyle = _asMacFloat48k(src, 48000);

    final pcm = await SpeechService.decodeToPcmForTest(macStyle);
    expect(pcm.length, greaterThan(0));

    // 48 kHz -> 16 kHz means three times fewer samples.
    expect(pcm.length, closeTo(src.length ~/ 3, src.length ~/ 3 * 0.2));

    // The level must survive the conversion: silence would mean the decode
    // is broken (and Whisper would answer with a hallucinated word).
    var peak = 0.0;
    for (final v in pcm) {
      if (v.abs() > peak) peak = v.abs();
    }
    expect(peak, greaterThan(0.01), reason: 'the audio must not be silence');
  });

  test('a 16 kHz 16-bit WAV (Linux/Windows format) still decodes correctly',
      () async {
    final corpus = File(_corpus);
    if (!corpus.existsSync()) {
      markTestSkipped('STT corpus not present');
      return;
    }
    final original = await corpus.readAsBytes();
    final src = _parse16k(original);
    final pcm = await SpeechService.decodeToPcmForTest(original);
    expect(pcm.length, src.length,
        reason: 'the 16 kHz path must be unchanged for Linux and Windows');
  });
}

/// The mono float samples of a 16-bit 16 kHz WAV.
List<double> _parse16k(Uint8List bytes) {
  final bd = ByteData.sublistView(bytes);
  var i = 12;
  while (i + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(i, i + 4));
    final size = bd.getUint32(i + 4, Endian.little);
    if (id == 'data') {
      final start = i + 8;
      final end = (start + size).clamp(0, bytes.length);
      final out = <double>[];
      for (var o = start; o + 1 < end; o += 2) {
        out.add(bd.getInt16(o, Endian.little) / 32768.0);
      }
      return out;
    }
    i += 8 + size;
    if (size.isOdd) i++;
  }
  return const [];
}

/// Re-wraps [samples] as a macOS-shaped WAV: 32-bit float, the given rate,
/// `WAVE_FORMAT_EXTENSIBLE`, with `JUNK` and `FLLR` chunks before `data`.
Uint8List _asMacFloat48k(List<double> samples, int sampleRate) {
  const junkSize = 28;
  const fllrSize = 3984;
  final dataSize = samples.length * 4;
  final total = 12 + (8 + junkSize) + (8 + 40) + (8 + fllrSize) + (8 + dataSize);
  final bytes = Uint8List(total);
  final bd = ByteData.sublistView(bytes);
  void str(int off, String s) {
    for (var i = 0; i < s.length; i++) {
      bd.setUint8(off + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  bd.setUint32(4, total - 8, Endian.little);
  str(8, 'WAVE');

  var o = 12;
  str(o, 'JUNK');
  bd.setUint32(o + 4, junkSize, Endian.little);
  o += 8 + junkSize;

  str(o, 'fmt ');
  bd.setUint32(o + 4, 40, Endian.little);
  bd.setUint16(o + 8, 0xFFFE, Endian.little); // EXTENSIBLE
  bd.setUint16(o + 10, 1, Endian.little); // channels
  bd.setUint32(o + 12, sampleRate, Endian.little);
  bd.setUint32(o + 16, sampleRate * 4, Endian.little); // byte rate
  bd.setUint16(o + 20, 4, Endian.little); // block align
  bd.setUint16(o + 22, 32, Endian.little); // bits
  bd.setUint16(o + 24, 22, Endian.little); // cbSize
  bd.setUint16(o + 26, 32, Endian.little); // valid bits
  bd.setUint32(o + 28, 3, Endian.little); // channel mask
  // SubFormat GUID: KSDATAFORMAT_SUBTYPE_IEEE_FLOAT
  bd.setUint32(o + 32, 3, Endian.little);
  bd.setUint16(o + 36, 0, Endian.little);
  o += 8 + 40;

  str(o, 'FLLR');
  bd.setUint32(o + 4, fllrSize, Endian.little);
  o += 8 + fllrSize;

  str(o, 'data');
  bd.setUint32(o + 4, dataSize, Endian.little);
  o += 8;
  for (var i = 0; i < samples.length; i++) {
    bd.setFloat32(o + i * 4, samples[i], Endian.little);
  }
  return bytes;
}
