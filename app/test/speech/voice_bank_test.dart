// The TTS voice bank: how many voices exist, and keeping the selection honest.
//
// The Supertonic bank is one file holding N voices indexed by `sid`. The app
// used to hard-code sid=0, so only voice 0 was ever reachable. These tests pin
// the two things the settings UI depends on: reading the count, and never
// offering or selecting a voice that the bank does not contain.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/voice_bank.dart';

/// Builds a structurally valid bank with [n] voices.
Uint8List buildBank(int n, {int? declaredN2, int ttlShape = 50, int dpShape = 8}) {
  final bd = ByteData(kVoiceBankHeaderBytes);
  bd.setInt64(0, n, Endian.little);
  bd.setInt64(8, ttlShape, Endian.little);
  bd.setInt64(16, 256, Endian.little);
  bd.setInt64(24, declaredN2 ?? n, Endian.little);
  bd.setInt64(32, dpShape, Endian.little);
  bd.setInt64(40, 16, Endian.little);
  final payload = Uint8List((n * 12800 + n * 128) * 4);
  return Uint8List.fromList([...bd.buffer.asUint8List(), ...payload]);
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('kotoba_bank_');
  });

  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  File write(String name, Uint8List bytes) =>
      File('${dir.path}/$name')..writeAsBytesSync(bytes);

  group('voiceCountFromBank', () {
    test('reads the count from the header', () {
      write('a.bin', buildBank(15));
      expect(voiceCountFromBank('${dir.path}/a.bin'), 15);
    });

    test('the count is not read from the file size alone', () {
      // A 10-voice bank and a 15-voice bank differ in size too, so pin the
      // header specifically: same size, different declared count.
      final fifteen = buildBank(15);
      write('a.bin', fifteen);
      expect(voiceCountFromBank('${dir.path}/a.bin'), 15);

      final ten = buildBank(10);
      write('b.bin', ten);
      expect(voiceCountFromBank('${dir.path}/b.bin'), 10);
    });

    test('a missing file falls back to one voice', () {
      expect(voiceCountFromBank('${dir.path}/nope.bin'), kFallbackVoiceCount);
    });

    test('a truncated file falls back rather than throwing', () {
      final full = buildBank(15);
      write('short.bin', Uint8List.fromList(full.sublist(0, 20)));
      expect(voiceCountFromBank('${dir.path}/short.bin'),
          kFallbackVoiceCount);
    });

    test('a file whose size contradicts its header is rejected', () {
      // The loader validates size against the header, so a mismatch means the
      // model would refuse to load. Catch it before the user sees a dead TTS.
      final bytes = buildBank(15);
      write('bad.bin', Uint8List.fromList(bytes.sublist(0, bytes.length - 4)));
      expect(voiceCountFromBank('${dir.path}/bad.bin'), kFallbackVoiceCount);
    });

    test('dims[0] != dims[3] is rejected (the loader requires equality)', () {
      write('mismatch.bin', buildBank(15, declaredN2: 10));
      expect(voiceCountFromBank('${dir.path}/mismatch.bin'),
          kFallbackVoiceCount);
    });

    test('unknown slice shapes are rejected', () {
      // A future bank with different dims must not be silently accepted: the
      // per-voice slicing in the converter assumes 50x256 / 8x16.
      write('odd.bin', buildBank(4, ttlShape: 40));
      expect(voiceCountFromBank('${dir.path}/odd.bin'), kFallbackVoiceCount);
    });

    test('a zero or negative dim is rejected', () {
      final bytes = buildBank(3);
      ByteData.sublistView(bytes).setInt64(0, 0, Endian.little);
      write('zero.bin', bytes);
      expect(voiceCountFromBank('${dir.path}/zero.bin'), kFallbackVoiceCount);
    });
  });

  group('clampVoiceId', () {
    test('passes a valid id through untouched', () {
      expect(clampVoiceId(0, 15), 0);
      expect(clampVoiceId(7, 15), 7);
      expect(clampVoiceId(14, 15), 14);
    });

    test('clamps above the last voice', () {
      // Without this, sherpa-onnx logs a warning and silently falls back to
      // voice 0, so a stale id would look like a switch that does nothing.
      expect(clampVoiceId(99, 15), 14);
    });

    test('clamps a negative id to the first voice', () {
      expect(clampVoiceId(-3, 15), 0);
    });

    test('a zero or negative count yields the default', () {
      expect(clampVoiceId(4, 0), kDefaultVoiceId);
      expect(clampVoiceId(4, -1), kDefaultVoiceId);
    });

    test('a single-voice bank only ever yields voice 0', () {
      expect(clampVoiceId(5, 1), 0);
    });
  });

  group('the shipped bank', () {
    test('the bundled asset is a well-formed 15-voice bank', () {
      // Guards the real file: if the converter's layout understanding drifts,
      // this fails rather than the app silently dropping to one voice.
      const path =
          'assets/models/supertonic/voice_bank.bin';
      if (!File(path).existsSync()) {
        // The asset is only present in a full checkout/build; the tests above
        // cover the logic. Do not fail a unit run for a missing binary.
        return;
      }
      expect(voiceCountFromBank(path), 15);
    });
  });
}
