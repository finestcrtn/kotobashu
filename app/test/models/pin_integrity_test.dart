// The catalogue is where model pins live. A typo in a hand-copied commit hash or
// SHA-256 is invisible to every offline test and fails only on a user's machine,
// after they have already waited for a download — so the shape of each pin is
// checked here, cheaply and always.
//
// Two things this deliberately does NOT do, and why:
//
//  - It does not hit the network. A test suite that needs the internet is a test
//    suite that fails for reasons unrelated to the code. `tool/pin_check.dart`
//    does the live half, by hand.
//
//  - It does not hash the multi-gigabyte models on disk. That check is worth
//    having and it belongs to a release, not to `flutter test`: reading 9 GB on
//    every run is minutes of I/O for a property that only changes when someone
//    edits a hash. `tool/pin_check.dart --against-local` does exactly that, and
//    it is the check that proves the catalogue describes the files the app
//    actually runs.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/tts_model_catalog.dart';

void main() {
  group('every pin is well formed', () {
    final pins = <String, dynamic>{
      for (final m in LocalModelCatalog.all)
        if (m.artifact != null) m.id: m.artifact!,
      for (final a in TtsModelCatalog.all) 'tts/${a.path}': a,
    };

    test('there are pins to check', () {
      expect(pins.length, greaterThanOrEqualTo(10));
    });

    pins.forEach((name, a) {
      test('$name', () {
        final repo = a.repo as String;
        final commit = a.commit as String;
        final path = a.path as String;
        final sha = a.sha256 as String;
        final bytes = a.sizeBytes as int;

        // A branch name here is the whole failure mode: `resolve/main` can be
        // moved to different bytes under an unchanged URL.
        expect(commit, matches(RegExp(r'^[0-9a-f]{40}$')),
            reason: 'must be a full commit hash, not a branch');
        expect(repo, matches(RegExp(r'^[^/\s]+/[^/\s]+$')),
            reason: 'repo must be owner/name');
        expect(path, isNotEmpty);
        expect(path, isNot(contains('//')),
            reason: 'a double slash 404s on GET while answering 200 to HEAD');
        expect(path, isNot(startsWith('/')),
            reason: 'an absolute path becomes a double slash after the commit');
        expect(sha, matches(RegExp(r'^[0-9a-f]{64}$')),
            reason: 'lower-case hex sha256');
        expect(bytes, greaterThan(0));
        expect(a.url,
            'https://huggingface.co/$repo/resolve/$commit/$path');
      });
    });
  });

  test('all three chat models can be downloaded', () {
    // The point of the exercise: no row may be a dead end.
    expect(LocalModelCatalog.all, hasLength(3));
    expect(LocalModelCatalog.downloadable, hasLength(3));
    for (final m in LocalModelCatalog.all) {
      expect(m.artifact, isNotNull, reason: '${m.id} has no source');
    }
    // The canonical Gemma repos are gated (401). bartowski's re-upload is not,
    // and is where the E2B pin deliberately points — recorded so nobody
    // "corrects" it back to a repo that 401s on every install.
    final e2b = LocalModelCatalog.byId('gemma-4-e2b')!.artifact!;
    expect(e2b.repo, 'bartowski/google_gemma-4-E2B-it-GGUF');
    expect(e2b.gated, isFalse);
    expect(e2b.sizeBytes, 3462680032);
    expect(e2b.sha256, startsWith('923c4c86'));
  });

  test('every TTS artifact is MIT and ungated', () {
    for (final a in TtsModelCatalog.all) {
      expect(a.licence, 'mit', reason: a.path);
      expect(a.gated, isFalse, reason: a.path);
    }
    // 145,295,768 bytes: the size the model card and the commit message quote.
    expect(TtsModelCatalog.totalBytes, 145295768);
  });

  test('the two smallest TTS files are byte-identical to upstream', () {
    // Claimed in the published model card, so it is pinned here. If someone
    // re-quantises one of these, the card becomes false.
    expect(TtsModelCatalog.durationPredictor.sizeBytes, 3700147);
    expect(TtsModelCatalog.durationPredictor.sha256,
        'c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db');
    expect(TtsModelCatalog.textEncoder.sizeBytes, 36416150);
    expect(TtsModelCatalog.textEncoder.sha256,
        'c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff');
  });

  test('no TTS weights are declared as bundled assets', () {
    // The regression this whole exercise exists to prevent: 139 MB back in the
    // installer because someone re-added an assets declaration.
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final line in pubspec.split('\n')) {
      final t = line.trim();
      // Ignore comments — the explanation of why they are gone lives there.
      if (t.startsWith('#')) continue;
      expect(t, isNot(contains('assets/models')),
          reason: 'model weights must be downloaded, not bundled');
    }
  });
}
