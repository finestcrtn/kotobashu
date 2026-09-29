// The bundled voice previews.
//
// Ten pre-rendered clips let a voice be heard before it is chosen. They are
// assets, so the failure mode is a tap that silently does nothing — which is
// exactly the class of bug the previous settings bug taught us to look for.
// These tests assert the files are present, are real audio, and that the mapping
// from a catalog voice to its clip is not off by one.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/voice_catalog.dart';
import 'package:kotoba/src/features/chat/voice_preview.dart';

const _dir = 'assets/voice_previews';

void main() {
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

    test('no two voices share a clip', () {
      final paths = kVoices.map((v) => VoicePreviewPlayer.assetFor(v.id)).toSet();
      expect(paths.length, kVoices.length);
    });

    test('no stray clips sit in the folder', () {
      // A leftover from a removed voice would be dead weight in the bundle.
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

    test('each clip is a real, non-empty WAV of sane length', () {
      for (final v in kVoices) {
        final f = File(VoicePreviewPlayer.assetFor(v.id));
        final bytes = f.readAsBytesSync();
        expect(bytes.length, greaterThan(1000),
            reason: '${v.name} clip is suspiciously small');
        // RIFF/WAVE magic.
        expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
        // A clip long enough to hear a voice, short enough not to bloat the
        // bundle: roughly 1-5 seconds of 44.1 kHz 16-bit mono.
        final dataBytes = bytes.length - 44;
        final seconds = dataBytes / (44100 * 2);
        expect(seconds, greaterThan(1.0), reason: '${v.name} is too short');
        expect(seconds, lessThan(6.0), reason: '${v.name} is too long');
      }
    });

    test('the clips are not all the same audio', () {
      // Guards against ten copies of one file, which would look fine in a size
      // check and make the previews useless.
      final digests = <int>{};
      for (final v in kVoices) {
        final bytes = File(VoicePreviewPlayer.assetFor(v.id)).readAsBytesSync();
        digests.add(bytes.length ^ bytes.fold<int>(0, (a, b) => a ^ b));
      }
      expect(digests.length, kVoices.length,
          reason: 'two voices produced byte-identical clips');
    });
  });

  group('speed defaults', () {
    test('the previews were rendered at the default speed', () {
      // The clips are baked at kDefaultSpeechSpeed, so if the default moves the
      // previews have to be re-rendered or they will not match what the user
      // hears in the app. Pinned here so a default change is noticed.
      expect(kDefaultSpeechSpeed, 0.9);
      expect(kMaxSpeechSpeed, 1.0,
          reason: '1.0 is the top of the range; previews are baked just under it');
      expect(kMinSpeechSpeed, 0.5);
    });
  });
}
