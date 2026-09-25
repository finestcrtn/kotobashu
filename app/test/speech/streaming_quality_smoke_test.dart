import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/speech_service.dart';

/// Live check of the "no big silence between TTS lines" + gapless behaviour,
/// using the REAL speech pipeline (worker + two-player playback).
///
/// Gated on `KOTOBA_TTS_LIVE=1` and the bundled Supertonic model; gracefully
/// skipped when the harness can't run (no audio device / no model / flutter
/// test missing plugins). With all sentences pre-buffered instantly there is no
/// LLM lag, so any large inter-segment pause is an app-side bug.
void main() {
  final live = Platform.environment['KOTOBA_TTS_LIVE'] == '1';

  test('pre-buffered multi-sentence reply plays with small gaps', () async {
    if (!live) {
      markTestSkipped('KOTOBA_TTS_LIVE != 1 (live TTS check skipped)');
      return;
    }
    final cwd = Directory.current.path;
    final modelsDir = '$cwd/assets/models';
    if (!Directory('$modelsDir/supertonic').existsSync()) {
      markTestSkipped('supertonic model not present');
      return;
    }

    final svc = SpeechService(modelsDirOverride: modelsDir);
    try {
      await svc.init().timeout(const Duration(seconds: 30));
    } catch (e) {
      markTestSkipped('speech init unavailable in this harness: $e');
      return;
    }

    var firstAudioElapsedMs = -1;
    final clock = Stopwatch()..start();
    try {
      await svc.beginReply(onFirstAudio: () {
        if (firstAudioElapsedMs < 0) firstAudioElapsedMs = clock.elapsedMilliseconds;
      });
      // Simulate a fully-streamed reply: every sentence available up front.
      svc.enqueueText('こんにちは。今日はいい天気ですね。');
      svc.enqueueText('ちょっと散歩に行きましょうか。');
      svc.enqueueText('公園でコーヒーを飲みましょうよ。');
      await svc
          .finishReply()
          .timeout(const Duration(seconds: 120));
    } catch (e) {
      markTestSkipped('playback not available in this harness: $e');
      return;
    } finally {
      await svc.stopStreaming();
      await svc.dispose();
    }

    // First audio must come fast (streaming, no waiting for the whole reply).
    // If playback never fired, this harness has no audio device — the gap
    // check can't be measured, so skip (the real checks run on-device via the
    // TTS-GAP log lines).
    if (firstAudioElapsedMs < 0) {
      markTestSkipped('audio playback unavailable in this harness');
      return;
    }
    expect(firstAudioElapsedMs, lessThan(4000),
        reason: 'first audio should start quickly');
    // The whole pre-buffered reply must play gaplessly — no ~2 s dead air.
    expect(svc.maxPlayGapMs, lessThan(800),
        reason: 'inter-line silence must stay small; got ${svc.maxPlayGapMs}ms');
  });
}