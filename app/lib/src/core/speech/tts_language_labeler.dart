// Per-segment LANGUAGE labels for TTS.
//
// The splitter decides WHERE a reply is cut; this decides WHAT each part is.
// Both halves are needed: cutting is only useful if the synthesis is then told
// which language it is rendering. Supertonic 3 accepts a code through
// `OfflineTtsGenerationConfig.extra['lang']`, but the app never supplied one —
// the model had to guess, which is where the foreign accent came from.
//
// fastText's lid.176 scores all 176 languages in one pass. We do NOT take its
// top answer: we compare ONLY the two codes of the active pair. That makes a
// short `grazie` come out Italian even when Spanish scores marginally higher
// across the full set, and it means no language outside the pair can ever win.
//
// The model is 916 KB and scoring a segment is microseconds, so this is safe
// to call synchronously once loaded. Loading is async and happens at boot.
library;

import 'dart:typed_data';

import 'package:lang_id/lang_id.dart';

import '../debug/debug_log.dart';
import '../stt/language_pair.dart';
import '../stt/script_check.dart';

/// A minimal seam around the classifier so tests can supply a fake.
abstract class LanguageScorer {
  /// All labels the model returned, most likely first. A label absent from
  /// this list has probability zero for the purposes of pair comparison.
  List<({String label, double probability})> scoreAll(String text);
}

/// The real fastText implementation.
class FastTextLanguageScorer implements LanguageScorer {
  FastTextLanguageScorer(this._classifier);

  factory FastTextLanguageScorer.fromBytes(Uint8List bytes) =>
      FastTextLanguageScorer(FastTextClassifier.fromBytes(bytes));

  final FastTextClassifier _classifier;

  @override
  List<({String label, double probability})> scoreAll(String text) =>
      _classifier
          .predict(text, k: -1)
          .map((p) => (label: p.label, probability: p.probability))
          .toList();
}

/// What the detector decided, kept for logs and tests.
class TtsLanguageLabel {
  const TtsLanguageLabel({
    required this.lang,
    required this.targetScore,
    required this.nativeScore,
    required this.source,
  });

  final String lang;
  final double targetScore;
  final double nativeScore;

  /// `detector`, `script`, or `default` — how the answer was reached.
  final String source;
}

/// Chooses the language of one already-split TTS chunk.
class TtsLanguageLabeler {
  TtsLanguageLabeler({LanguageScorer? scorer}) : _scorer = scorer;

  LanguageScorer? _scorer;

  bool get isReady => _scorer != null;

  /// Loads the bundled lid.176.ftz bytes. Call once during startup.
  Future<void> load(Uint8List bytes) async {
    _scorer = FastTextLanguageScorer.fromBytes(bytes);
  }

  /// Test seam; no model download needed in unit tests.
  void useScorerForTests(LanguageScorer scorer) => _scorer = scorer;

  TtsLanguageLabel labelDetailed(
    String text, {
    required String target,
    required String native,
  }) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return TtsLanguageLabel(
        lang: target,
        targetScore: 0,
        nativeScore: 0,
        source: 'default',
      );
    }

    final scorer = _scorer;
    if (scorer != null) {
      final scores = <String, double>{};
      for (final p in scorer.scoreAll(trimmed)) {
        scores[p.label] = p.probability;
      }
      final t = scores[target] ?? 0.0;
      final n = scores[native] ?? 0.0;
      if (t > 0 || n > 0) {
        // A near-tie on a very short chunk is not information. Script is a
        // stronger signal there, and for two Latin languages it defaults to
        // the target — the language whose accent matters most to the learner.
        if ((t - n).abs() >= 0.01) {
          final lang = t >= n ? target : native;
          DebugLog.log(
            'TTS-LANG',
            '«${_short(trimmed)}» $target=${t.toStringAsFixed(3)} '
            '$native=${n.toStringAsFixed(3)} -> $lang (detector)',
          );
          return TtsLanguageLabel(
            lang: lang,
            targetScore: t,
            nativeScore: n,
            source: 'detector',
          );
        }
      }
    }

    final fallback = _scriptFallback(trimmed, target: target, native: native);
    DebugLog.log('TTS-LANG',
        '«${_short(trimmed)}» -> $fallback (script fallback; no clear score)');
    return TtsLanguageLabel(
      lang: fallback,
      targetScore: 0,
      nativeScore: 0,
      source: 'script',
    );
  }

  /// The cheap, deterministic floor used when the model is unloaded or
  /// undecided. Script identifies single-script languages exactly; a tie
  /// between two Latin languages resolves to the target.
  String label(
    String text, {
    required String target,
    required String native,
  }) =>
      labelDetailed(text, target: target, native: native).lang;

  static String _scriptFallback(
    String text, {
    required String target,
    required String native,
  }) {
    final p = ScriptCheck.profileOf(text);
    if (p.hasHangul && (target == 'ko' || native == 'ko')) return 'ko';
    if (p.hasJapanese && (target == 'ja' || native == 'ja')) return 'ja';
    if (p.hasCyrillic) {
      if (_isCyrillic(target) && p.kana == 0 && p.hangul == 0) return target;
      if (_isCyrillic(native)) return native;
    }
    if (p.hasLatin) return target;
    return target;
  }

  static bool _isCyrillic(String code) =>
      LanguagePair.scriptFamily[code] == 'cyrillic';

  static String _short(String s) => s.length <= 40 ? s : '${s.substring(0, 40)}…';
}
