// Voice previews: the assets, and the byte handling that used to make them
// silent.
//
// The play buttons did nothing on Linux. Two independent causes, both silent:
//
//  1. `play(BytesSource(...))` — audioplayers converts a byte source to a temp
//     file itself, but names it by a hash with NO extension, and the Linux
//     backend's `setSourceUrl` ignores the `mimeType` argument. GStreamer
//     therefore never identifies the stream and plays nothing, with no error.
//     The fix writes the clip to a `.wav` file ourselves and plays it with
//     `DeviceFileSource`.
//
//  2. `rootBundle.load` returns a VIEW into a larger buffer, and the original
//     code took `buffer.asUint8List()` with no offset and no length — the whole
//     underlying buffer. In a release build that buffer is shared, so the WAV
//     header is no longer at byte 0 and the file is unplayable. This is
//     invisible in a dev build and fatal in release, which matches "previews
//     don't work".
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart' show Icons;
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/voice_catalog.dart';
import 'package:kotoba/src/features/chat/voice_preview.dart';

const _dir = 'assets/voice_previews';

void main() {
  group('byte extraction', () {
    test('takes only the view, not the whole buffer', () {
      // Reproduce the release-build shape: a ByteData that starts partway into
      // a larger, shared buffer.
      final backing = Uint8List(1000);
      for (var i = 0; i < backing.length; i++) {
        backing[i] = 0xAB; // noise either side
      }
      const offset = 400;
      const length = 44;
      final view = ByteData.sublistView(backing, offset, offset + length);

      final taken = VoicePreviewPlayer.bytesOf(view);

      expect(taken.length, length,
          reason: 'handed the whole buffer to the player, header included noise');
      expect(taken, isNot(equals(backing)));
      expect(taken.first, 0xAB, reason: 'sanity: same byte values');
    });

    test('preserves a real WAV header exactly', () {
      final f = File('${_dir}/nao.wav');
      if (!f.existsSync()) return;
      final bytes = f.readAsBytesSync();
      // Wrap the real clip in a shared buffer, as the asset bundle would.
      final backing = Uint8List(bytes.length + 512);
      backing.setRange(512, 512 + bytes.length, bytes);
      final view = ByteData.sublistView(backing, 512, 512 + bytes.length);

      final taken = VoicePreviewPlayer.bytesOf(view);

      expect(taken.length, bytes.length);
      // Byte-for-byte the original clip: a real RIFF/WAVE at offset 0.
      expect(taken.sublist(0, 44), bytes.sublist(0, 44));
      expect(String.fromCharCodes(taken.sublist(0, 4)), 'RIFF');
    });

    test('an empty view yields no bytes rather than the whole buffer', () {
      final backing = Uint8List(64);
      final empty = ByteData.sublistView(backing, 10, 10);
      expect(VoicePreviewPlayer.bytesOf(empty), isEmpty);
    });
  });

  group('every voice has a clip on disk', () {
    test('all ten are present', () {
      expect(previewsAvailableOnDisk('.'), isTrue,
          reason: 'a missing clip means its play button does nothing at all');
    });

    test('each clip is named after its voice', () {
      for (final v in kVoices) {
        expect(VoicePreviewPlayer.assetFor(v.id),
            'assets/voice_previews/${v.name.toLowerCase()}.wav');
        expect(File(VoicePreviewPlayer.assetFor(v.id)).existsSync(), isTrue,
            reason: '${v.name} has no clip');
      }
    });

    test('no two voices share a clip, and none are byte-identical', () {
      final digests = <int>{};
      for (final v in kVoices) {
        final bytes = File(VoicePreviewPlayer.assetFor(v.id)).readAsBytesSync();
        digests.add(bytes.length ^ bytes.fold<int>(0, (a, b) => a ^ b));
      }
      expect(digests.length, kVoices.length,
          reason: 'two voices produced byte-identical clips');
    });

    test('no stray clips sit in the folder', () {
      final expected = kVoices
          .map((v) => VoicePreviewPlayer.assetFor(v.id).split('/').last)
          .toSet();
      final actual = Directory(_dir)
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .toSet();
      expect(actual, expected);
    });

    test('each clip is real, non-empty audio of sane length', () {
      for (final v in kVoices) {
        final bytes = File(VoicePreviewPlayer.assetFor(v.id)).readAsBytesSync();
        expect(bytes.length, greaterThan(1000));
        expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
        final seconds = (bytes.length - 44) / (44100 * 2);
        expect(seconds, greaterThan(1.0), reason: '${v.name} is too short');
        expect(seconds, lessThan(6.0), reason: '${v.name} is too long');
      }
    });
  });

  group('presentation helpers', () {
    test('the icon is a stop button only for the voice that is sounding', () {
      expect(previewIconFor(3, 3), Icons.stop_circle_outlined);
      expect(previewIconFor(3, 4), Icons.play_circle_outline_rounded);
      expect(previewIconFor(3, null), Icons.play_circle_outline_rounded);
    });

    test('the tooltip names the voice and flips when playing', () {
      expect(previewTooltipFor(0, null), 'Hear Nao');
      expect(previewTooltipFor(0, 0), 'Stop preview');
    });
  });
}
