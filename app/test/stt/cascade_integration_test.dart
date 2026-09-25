import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/stt/hallucination.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/stt/script_check.dart';

/// Simulates what SttService does: run whisper, then script check, then cascade.
/// We test the LOGIC of each step using the real whisper binary + known WAV files.

const _whisperBinary =
    '/home/finestcrtn/.local/share/kotoba-llama/whisper.cpp/build/bin/whisper-cli';
const _whisperModel =
    '/home/finestcrtn/.local/share/kotoba-models/ggml-small-q5_1.bin';
const _wavDir =
    '/home/finestcrtn/Documents/speak proj/app/test/fixtures/stt_corpus/wav';

bool get _envOk =>
    File(_whisperBinary).existsSync() && File(_whisperModel).existsSync();

Future<String> _whisper(String wavId, {String lang = 'auto'}) async {
  final wav = '$_wavDir/$wavId.wav';
  if (!File(wav).existsSync()) return '';
  final r = await Process.run(_whisperBinary, [
    '-m', _whisperModel, '-f', wav, '-l', lang,
    '-nt', '-bs', '5', '-bo', '5',
  ], stdoutEncoding: utf8, stderrEncoding: utf8);
  return r.exitCode == 0 ? (r.stdout as String).trim() : '';
}

/// Simulate the SttService cascade for a given WAV clip and language pair.
Future<String> simulateCascade(String wavId, LanguagePair pair) async {
  // Step 1: Auto-detect.
  final auto = await _whisper(wavId, lang: 'auto');

  // Step 2: Hallucination check.
  if (HallucinationFilter.isHallucination(auto, audioLength: const Duration(seconds: 3))) {
    return '[HALLUCINATION_REJECTED]';
  }

  // Step 3: Script check.
  if (!ScriptCheck.isValid(auto, pair)) {
    // Step 4: Cascade — try forced target.
    final forcedTarget = await _whisper(wavId, lang: pair.target);
    if (ScriptCheck.isValid(forcedTarget, pair) && forcedTarget.isNotEmpty) {
      return '[CASCADE:${pair.target}] $forcedTarget';
    }
    // Try forced native.
    final forcedNative = await _whisper(wavId, lang: pair.native_);
    if (ScriptCheck.isValid(forcedNative, pair) && forcedNative.isNotEmpty) {
      return '[CASCADE:${pair.native_}] $forcedNative';
    }
    return '[REJECTED:no_valid_output]';
  }

  return '[AUTO] $auto';
}

void main() {
  group('Script check logic', () {
    const jaEn = LanguagePair(target: 'ja', native_: 'en');

    test('Polish text rejected for JA+EN pair', () {
      expect(ScriptCheck.isValid('Ja дumaю, że to jest trudne.', jaEn), false);
    });

    test('Japanese text accepted', () {
      expect(ScriptCheck.isValid('おはようございます', jaEn), true);
    });

    test('English text accepted', () {
      expect(ScriptCheck.isValid('Hello, how are you?', jaEn), true);
    });

    test('Mixed JA+EN accepted', () {
      expect(ScriptCheck.isValid('えっと、how do you say 発音?', jaEn), true);
    });

    test('Cyrillic rejected for JA+EN', () {
      expect(ScriptCheck.isValid('Я не понимаю', jaEn), false);
    });

    test('Mixed JA+RU rejected for JA+EN', () {
      expect(ScriptCheck.isValid('すみません Я не понимаю', jaEn), false);
    });

    test('Korean rejected for JA+EN', () {
      expect(ScriptCheck.isValid('안녕하세요', jaEn), false);
    });

    test('Empty text accepted', () {
      expect(ScriptCheck.isValid('', jaEn), true);
    });

    test('Romaji (all Latin) accepted — can be JP', () {
      expect(ScriptCheck.isValid('ohio gozaimasu desu', jaEn), true);
    });

    test('RU+EN pair: Russian accepted', () {
      const ruEn = LanguagePair(target: 'ru', native_: 'en');
      expect(ScriptCheck.isValid('Я не понимаю', ruEn), true);
    });

    test('RU+EN pair: Japanese rejected', () {
      const ruEn = LanguagePair(target: 'ru', native_: 'en');
      expect(ScriptCheck.isValid('おはようございます', ruEn), false);
    });
  });

  group('Hallucination filter logic', () {
    test('Blocklist: Japanese hallucination', () {
      expect(HallucinationFilter.isHallucination(
        'ご視聴ありがとうございました',
        audioLength: const Duration(seconds: 2),
      ), true);
    });

    test('Blocklist: English hallucination', () {
      expect(HallucinationFilter.isHallucination(
        'Thank you for watching!',
        audioLength: const Duration(seconds: 2),
      ), true);
    });

    test('Repetition detected', () {
      expect(HallucinationFilter.isHallucination(
        'テストテストテストテストテストテスト',
        audioLength: const Duration(seconds: 5),
      ), true);
    });

    test('Normal text passes', () {
      expect(HallucinationFilter.isHallucination(
        'おはようございます、今日は何をするの？',
        audioLength: const Duration(seconds: 3),
      ), false);
    });
  });

  group('Romaji detection', () {
    test('Pure romaji detected', () {
      expect(HallucinationFilter.looksLikeRomaji('ohio gozaimasu'), true);
    });

    test('Normal English not flagged', () {
      expect(HallucinationFilter.looksLikeRomaji('Hello how are you today'), false);
    });

    test('Japanese kana not flagged', () {
      expect(HallucinationFilter.looksLikeRomaji('おはようございます'), false);
    });
  });

  group('Full cascade with real whisper — JA+EN pair', () {
    const jaEn = LanguagePair(target: 'ja', native_: 'en');

    test('0001 (JA) → AUTO', () async {
      if (!_envOk) { markTestSkipped('whisper not found'); return; }
      final result = await simulateCascade('0001', jaEn);
      expect(result, startsWith('[AUTO]'));
      expect(result, contains('コーヒー'));
    });

    test('0002 (EN) → AUTO', () async {
      if (!_envOk) { markTestSkipped('whisper not found'); return; }
      final result = await simulateCascade('0002', jaEn);
      expect(result, startsWith('[AUTO]'));
      expect(result, contains('practice'));
    });

    test('0006 (JA+RU) → auto or cascade keeps JA', () async {
      if (!_envOk) { markTestSkipped('whisper not found'); return; }
      final result = await simulateCascade('0006', jaEn);
      // VAD 200ms splits this, so auto might be OK, or cascade fires.
      expect(result, anyOf(contains('すみません'), contains('CASCADE')));
    });

    test('0007 (RU+JA) → CASCADE to JA', () async {
      if (!_envOk) { markTestSkipped('whisper not found'); return; }
      final result = await simulateCascade('0007', jaEn);
      // Auto gives Polish → script check rejects → forced JA → cascade.
      expect(result, anyOf(contains('CASCADE:ja'), contains('難しい')));
    });

    test('0010 (JA error preserved) → AUTO', () async {
      if (!_envOk) { markTestSkipped('whisper not found'); return; }
      final result = await simulateCascade('0010', jaEn);
      expect(result, startsWith('[AUTO]'));
      // Must preserve the learner error するます, not correct to します.
      expect(result, contains('するます'));
    });
  });

  group('Full cascade — RU+EN pair', () {
    const ruEn = LanguagePair(target: 'ru', native_: 'en');

    test('0003 (RU) → AUTO', () async {
      if (!_envOk) { markTestSkipped('whisper not found'); return; }
      final result = await simulateCascade('0003', ruEn);
      expect(result, startsWith('[AUTO]'));
      expect(result, contains('учить'));
    });

    test('0007 (RU+JA) → CASCADE to RU', () async {
      if (!_envOk) { markTestSkipped('whisper not found'); return; }
      final result = await simulateCascade('0007', ruEn);
      // Auto gives Polish → script check rejects (no RU) → forced RU → cascade.
      expect(result, anyOf(contains('CASCADE:ru'), contains('думаю')));
    });
  });
}
