// LLM tool: context-aware word lookup (LLM lookup backend).
//
// Hidden, like translate and explain: the model gets the tapped word and the
// message it came from, never the session history, never TTS, and never the
// brain's system prompt. The result is visual-only — it fills the lookup card
// and never enters the conversation or the mistake bank.
library;

import '../debug/debug_log.dart';
import '../lang/pack_checks.dart';
import '../stt/language_pair.dart';
import 'llm_client.dart';
import '../prompts/prompt_system.dart';
import 'prompts/word_lookup_prompt.dart' show fillWordLookupPrompt;

/// One parsed answer from the lookup tool.
class WordLookupAnswer {
  const WordLookupAnswer({
    required this.meaning,
    this.pos,
    this.alternatives = const [],
    this.reading,
  });

  /// The native-language translation that fits this sentence.
  final String meaning;

  /// Optional English part-of-speech label (the card renders it as a chip).
  final String? pos;

  /// Other genuinely distinct senses, at most three.
  final List<String> alternatives;

  /// Hiragana reading for Japanese targets, supplied by the injected prompt.
  /// The resolver shows it as furigana only when the headword has kanji.
  final String? reading;

  List<String> get senses => [meaning, ...alternatives];
}

/// Whether a tap is worth a hidden call.
///
/// Different scripts are a reliable language test: a Latin word inside a
/// Japanese or Korean reply is native text, so no call is needed. For two
/// Latin languages a single word cannot be classified safely; the prompt's
/// `(none)` rule handles native taps there instead.
bool shouldLookupWord(String word, String targetLang, String nativeLang) {
  final tapped = word.trim();
  if (tapped.isEmpty) return false;
  if (LanguagePair.scriptFamily[targetLang] ==
      LanguagePair.scriptFamily[nativeLang]) {
    return true;
  }
  return PackChecks.forTarget(targetLang, nativeLang).hasAnyTarget(tapped);
}

/// Runs the hidden lookup call. Returns null when the tap is not a target-
/// language word, the model opted out with `(none)`, or the call failed.
Future<WordLookupAnswer?> lookupWordInContext({
  required LlmClient client,
  required String systemPrompt,
  required String word,
  required String sentence,
  required String nativeLang,
  required String targetLang,
  double temperature = 0.1,
  CancelToken? cancelToken,
}) async {
  final tapped = word.trim();
  if (!shouldLookupWord(tapped, targetLang, nativeLang)) return null;

  final base = systemPrompt.trim().isEmpty
      ? PromptRegistry.wordLookupBase
      : systemPrompt;
  // The Japanese READING injection is attached to the wordLookup prompt in
  // PromptRegistry and filtered by target language during composition.
  final sys = fillWordLookupPrompt(
    base,
    nativeLanguage: LanguagePair.nameOf(nativeLang),
    targetLanguage: LanguagePair.nameOf(targetLang),
    sentence: sentence.trim().isEmpty ? tapped : sentence.trim(),
    word: tapped,
  );
  DebugLog.log('WORD-LOOKUP-SYS', 'chars=${sys.length}');
  try {
    final raw = await client.chatCompletion(
      messages: [
        {'role': 'system', 'content': sys},
        {'role': 'user', 'content': tapped},
      ],
      stream: false,
      temperature: temperature,
      maxTokens: 160,
      cancelToken: cancelToken,
    );
    final parsed = parseWordLookup(raw, sourceWord: tapped);
    DebugLog.log(
      'WORD-LOOKUP-OUT',
      parsed == null ? 'null (no card)' : '«${parsed.senses.join(' | ')}»',
    );
    return parsed;
  } on LlmCancelledException {
    DebugLog.log('WORD-LOOKUP', 'cancelled');
    return null;
  } catch (e) {
    DebugLog.log('WORD-LOOKUP', 'call failed: $e');
    return null;
  }
}

/// Parses the labelled plain-text shape into structured card data.
///
/// Tolerates code fences, quote-wrapped replies, bullet prefixes and a model
/// that forgot the labels and emitted one bare line. Returns null for `(none)`
/// and for junk, which the resolver turns into a cached negative result.
WordLookupAnswer? parseWordLookup(String raw, {required String sourceWord}) {
  var t = raw.trim();
  if (t.startsWith('```')) {
    final firstBreak = t.indexOf('\n');
    if (firstBreak > 0) t = t.substring(firstBreak + 1);
    final fence = t.lastIndexOf('```');
    if (fence >= 0) t = t.substring(0, fence);
    t = t.trim();
  }
  if (t.length >= 2 &&
      ((t.startsWith('"') && t.endsWith('"')) ||
          (t.startsWith('「') && t.endsWith('」')))) {
    t = t.substring(1, t.length - 1).trim();
  }
  if (t.isEmpty || t.toLowerCase() == '(none)') return null;

  String? pos;
  String? meaning;
  String? reading;
  final alternatives = <String>[];
  final bare = <String>[];

  for (final line in t.split('\n')) {
    var l = line.trim();
    if (l.isEmpty) continue;
    if (l.startsWith('- ') || l.startsWith('* ')) l = l.substring(2).trim();
    final colon = l.indexOf(':');
    final label = colon > 0 ? l.substring(0, colon).trim().toUpperCase() : '';
    var value = colon > 0 ? l.substring(colon + 1).trim() : l;
    value = value.replaceAll(RegExp(r'^[\d.)\s]+'), '').trim();
    if (value.length >= 2 &&
        value.startsWith('"') &&
        value.endsWith('"')) {
      value = value.substring(1, value.length - 1).trim();
    }
    if (value.isEmpty || value.length > 400) continue;

    switch (label) {
      case 'POS':
        // The popup peels POS chips only when the label is plain ASCII.
        if (RegExp(r'^[A-Za-z][A-Za-z \-]{1,26}$').hasMatch(value)) {
          pos = value;
        }
        break;
      case 'MEANING':
        if (meaning == null) meaning = value;
        break;
      case 'READING':
        // Only kana is accepted: a model that answers romaji despite the
        // instruction must not put Latin letters in the furigana slot.
        if (reading == null && _isKana(value)) reading = value;
        break;
      case 'ALSO':
      case 'ALT':
      case 'OTHER':
        if (alternatives.length < 3 && !alternatives.contains(value)) {
          alternatives.add(value);
        }
        break;
      default:
        if (label.isEmpty || label.length <= 4) bare.add(value);
    }
  }

  // A small model may drop the labels. A single short bare line is still a
  // usable meaning; several bare lines are ambiguous, so reject them.
  if (meaning == null) {
    if (bare.length == 1) {
      meaning = bare.first;
    } else {
      return null;
    }
  }

  final clean = _cleanSense(meaning);
  if (clean.isEmpty ||
      clean.toLowerCase() == sourceWord.trim().toLowerCase()) {
    return null;
  }
  final cleanedAlternatives = <String>[];
  for (final a in alternatives) {
    final c = _cleanSense(a);
    if (c.isEmpty ||
        c.toLowerCase() == clean.toLowerCase() ||
        cleanedAlternatives.contains(c)) {
      continue;
    }
    cleanedAlternatives.add(c);
    if (cleanedAlternatives.length >= 3) break;
  }
  return WordLookupAnswer(
    meaning: clean,
    pos: pos,
    alternatives: cleanedAlternatives,
    reading: reading,
  );
}

/// True when [s] is only Japanese kana (hiragana, katakana and the long mark).
bool _isKana(String s) {
  if (s.isEmpty || s.length > 30) return false;
  for (final unit in s.codeUnits) {
    final kana = (unit >= 0x3041 && unit <= 0x309F) ||
        (unit >= 0x30A1 && unit <= 0x30FF);
    if (!kana) return false;
  }
  return true;
}

String _cleanSense(String s) {
  var v = s.replaceAll(RegExp(r'<[^>]*>'), '').trim();
  // A model that ignores the "(none) only as the whole reply" rule sometimes
  // emits it as a sense. It is a sentinel, never a translation.
  if (v.toLowerCase().contains('(none)')) return '';
  if (v.length > 80) v = '${v.substring(0, 79).trimRight()}…';
  return v;
}
