import 'dart:async';
import 'dart:typed_data';

import '../debug/debug_log.dart';
import '../lang/pack_checks.dart';
import 'hallucination.dart';
import 'language_pair.dart';
import 'script_check.dart';
import 'stt_result.dart';

/// A speech-to-text engine. Implementations are swappable.
abstract class SttEngine {
  Future<void> load();
  Future<void> unload();
  bool get isLoaded;
  /// [language] requests a forced decoding language for the cascade; null
  /// lets the engine auto-detect. Desktop and Android both implement it, so
  /// the cascade no longer has to type-check a specific engine.
  Future<RawTranscript> decode(Float32List pcm16k, {String? language});

  /// The active pair can change at runtime (Settings / onboarding). Engines
  /// that route by pair language must update here — otherwise a fresh pair
  /// keeps the languages captured when the engine was first constructed.
  void updateLanguagePair({required String native, required String target});

  /// Optional diagnostic: per-language acoustic scores for the last decode,
  /// used by the debug log to explain why a language was chosen.
  Map<String, double> get lastLanguageScores => const {};
}

/// Public facade for STT with script-check cascade.
class SttService {
  SttService({
    required this.engine,
    required this.languagePair,
    this.checks,
    this.allowRepeats = false,
  });

  /// Push-to-talk users legitimately repeat practice phrases. Android enables
  /// this; desktop Whisper output has historically used repetition as a
  /// hallucination signal, so the default stays conservative there.
  final bool allowRepeats;

  /// The pack's behavioural rules, from `checks.json`.
  ///
  /// Null means "use the shipped lists", which is what every caller did before
  /// Phase 21 and what the STT harness still does. The blocklist is worth
  /// carrying per pack because a pack author is the person who would know what
  /// their Whisper build emits from silence, and the romaji list is genuinely
  /// Japanese and simply does not apply to another target.
  final PackChecks? checks;


  final SttEngine engine;
  LanguagePair languagePair;

  /// Load the engine (call on button press-down).
  Future<void> prewarm() async {
    final sw = Stopwatch()..start();
    await engine.load();
    sw.stop();
    DebugLog.log('STT-LIFECYCLE', 'load=${sw.elapsedMilliseconds}ms');
  }

  /// Transcribe 16 kHz mono PCM with script-check cascade.
  Future<SttResult> transcribe(Float32List pcm16k) async {
    final sw = Stopwatch()..start();

    // Decode.
    final raw = await engine.decode(pcm16k);
    sw.stop();
    final text = raw.text.trim();
    final lang = _normalizeLang(raw.lang);

    // Hallucination check.
    final audioLen = Duration(milliseconds: pcm16k.length ~/ 16);
    if (HallucinationFilter.isHallucination(text,
        audioLength: audioLen,
        allowRepeats: allowRepeats,
        blocklist: checks?.hallucinationBlocklist)) {
      DebugLog.log('STT-HALLU', 'rejected: «${_truncate(text)}»');
      return SttResult(text: '', lang: 'und', confidence: 0,
          pass: SttPass.auto, elapsed: sw.elapsed);
    }

    // Script check: does the transcript only contain allowed scripts?
    if (!ScriptCheck.isValid(text, languagePair)) {
      DebugLog.log('STT-SCRIPT', 'bad scripts: «${_truncate(text)}»');

      // Cascade: try forced target, then forced native. Both engines support
      // a forced language, so this is engine-agnostic.
      final forced = await engine.decode(pcm16k, language: languagePair.target);
      final forcedText = forced.text.trim();
      if (ScriptCheck.isValid(forcedText, languagePair) && forcedText.isNotEmpty) {
        DebugLog.log('STT-CASCADE', 'forced-${languagePair.target} OK');
        return SttResult(text: forcedText, lang: languagePair.target,
            confidence: 0.7, pass: SttPass.forced, elapsed: sw.elapsed);
      }

      final forcedN = await engine.decode(pcm16k, language: languagePair.native_);
      final forcedNText = forcedN.text.trim();
      if (ScriptCheck.isValid(forcedNText, languagePair) && forcedNText.isNotEmpty) {
        DebugLog.log('STT-CASCADE', 'forced-${languagePair.native_} OK');
        return SttResult(text: forcedNText, lang: languagePair.native_,
            confidence: 0.7, pass: SttPass.forced, elapsed: sw.elapsed);
      }

      // All attempts failed — empty result, user retries.
      DebugLog.log('STT-CASCADE', 'all failed, returning empty');
      return SttResult.empty;
    }

    // Romaji check (informational, doesn't change output).
    if (languagePair.target == 'ja' &&
        HallucinationFilter.looksLikeRomaji(text,
            patterns: checks?.romajiPatterns)) {
      DebugLog.log('STT-ROMAJI', 'detected: «${_truncate(text)}»');
    }

    DebugLog.log('STT-PASS0', 'lang=$lang ${sw.elapsedMilliseconds}ms '
        '«${_truncate(text)}»');
    return SttResult(text: text, lang: lang, confidence: 0.9,
        pass: SttPass.auto, elapsed: sw.elapsed);
  }

  /// Keeps the engine's pair-aware LID in sync with the UI selection.
  void updateLanguagePair(LanguagePair pair) {
    languagePair = pair;
    engine.updateLanguagePair(native: pair.native_, target: pair.target);
  }

  /// Free engine RAM.
  Future<void> release() async {
    final sw = Stopwatch()..start();
    await engine.unload();
    sw.stop();
    DebugLog.log('STT-LIFECYCLE', 'free=${sw.elapsedMilliseconds}ms');
  }

  static String _normalizeLang(String raw) =>
      raw.replaceAll(RegExp(r'[<>|]'), '').trim().toLowerCase();

  static String _truncate(String s, {int max = 120}) =>
      s.length <= max ? s : '${s.substring(0, max)}…';
}
