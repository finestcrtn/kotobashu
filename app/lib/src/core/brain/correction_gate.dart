// App-side gates for the "correct mistakes" tool.
//
// Two rules that the model cannot be trusted to enforce on its own:
//  * hidden, model-facing text (the roleplay initiator) is never learner input;
//  * for a same-script pair, "contains a Latin letter" is not a language test —
//    a native-language sentence must not be sent to the proofreader at all.
library;

import '../lang/pack_checks.dart';
import '../stt/language_pair.dart';

/// The roleplay initiator reaches the send pipeline as [sent] while the user
/// only sees [shown]. A differing pair is the app's marker for hidden text.
bool shouldCorrectUserTurn({
  required bool hidden,
  required String sent,
  required String shown,
}) => !hidden && sent.trim() == shown.trim();

/// Distinctive function words for same-script pairs. Only words that are not
/// ordinary English are listed: a word overlapping the native language would
/// let a native-only sentence through to the proofreader.
const Map<String, List<String>> kTargetLanguageHints = {
  'de': [
    'ich',
    'der',
    'den',
    'dem',
    'des',
    'und',
    'ist',
    'nicht',
    'ein',
    'eine',
    'einen',
    'einem',
    'einer',
    'für',
    'sich',
    'mir',
    'mich',
    'dir',
    'dich',
    'wir',
    'ihr',
    'wird',
    'werden',
    'haben',
    'hat',
    'kann',
    'muss',
    'möchte',
    'heute',
    'morgen',
    'gestern',
    'warum',
    'weil',
    'dass',
    'obwohl',
    'jedoch',
    'sondern',
    'doch',
    'halt',
    'eben',
    'wirklich',
    'vielleicht',
    'danke',
    'bitte',
    'nein',
    'mein',
    'dein',
    'unser',
    'mit',
    'auf',
    'zum',
    'zur',
    'beim',
    'dort',
    'schon',
    'auch',
    'aber',
    // A same-script pair cannot be gated by "has a Latin letter". These are
    // common German words with no ordinary English spelling, so a German
    // reply that happens to contain none of the function words above still
    // reaches the translate/explain/correction tools. Without them a reply
    // like "Wo willst du essen gehen?" was treated as native-only and the
    // buttons vanished from the bubble entirely.
    'du', 'bist', 'warst', 'seid', 'sind', 'bin', 'waren',
    'wo', 'wohin', 'woher', 'wie', 'was', 'wen', 'wem', 'wann', 'welche',
    'welcher', 'welches', 'wenn', 'ob', 'oder',
    'willst', 'wollen', 'wollte', 'möchtest', 'möchten', 'soll', 'sollst',
    'sollen', 'sollte', 'darf', 'darfst', 'dürfen', 'brauche', 'braucht',
    'gehen', 'gehe', 'gehst', 'geht', 'gegangen', 'essen', 'esse', 'isst',
    'gegessen', 'machst', 'machen', 'mache', 'gemacht', 'kommt', 'kommen',
    'kam', 'sage', 'sagst', 'sagen', 'sagte', 'weiß', 'wissen', 'wusste',
    'denke', 'denken', 'dachte', 'finde', 'finden', 'fand',
    'habe', 'hatte', 'hatten', 'hast',
    'jetzt', 'eigentlich', 'echt', 'ziemlich', 'wahrscheinlich', 'jedenfalls',
    'entspannt', 'locker', 'nett', 'schön', 'gut', 'super', 'später', 'früh',
    'spät', 'gerne', 'hallo', 'tschüss', 'ja', 'etwas', 'nichts', 'alles',
    'viele', 'viel', 'wenig', 'kein', 'keine', 'keinen', 'keinem',
    'sehr', 'total', 'gar', 'hier', 'da', 'drin', 'draußen', 'mal', 'gleich',
    'bald', 'er', 'es', 'ihn', 'ihm', 'sie', 'ihre', 'ihren', 'euer', 'eure',
    'deine', 'deinem', 'deinen', 'meine', 'meinem', 'meinen', 'unsere',
  ],
  // Spanish. Only words that never occur in ordinary English: a shared word
  // such as "no" or "son" would let an English-only message through to the
  // proofreader, which is the bug this table exists to prevent.
  'es': [
    'el', 'los', 'las', 'un', 'una', 'que', 'por', 'para', 'con', 'pero',
    'porque', 'sí', 'vale', 'gracias', 'hola', 'bueno', 'estoy', 'está',
    'es', 'muy', 'más', 'bien', 'casa', 'amigo', 'amiga', 'tiempo',
    'hoy', 'ayer', 'mañana', 'aquí', 'cómo', 'dónde', 'cuándo', 'quién',
    'entonces', 'también', 'nada', 'solo', 'qué', 'cómo', 'cuál', 'dónde',
    'cuándo', 'cuánto', 'te', 'gustan', 'hay', 'tienes', 'con', 'en',
  ],
  // French. No ordinary English words: "a", "on" and "si" would let an
  // English-only sentence through to the French proofreader.
  'fr': [
    'le', 'la', 'les', 'un', 'une', 'des', 'du', 'est', 'sont', 'ne', 'pas',
    'je', 'tu', 'il', 'elle', 'nous', 'vous', 'ils', 'elles', 'très', 'bon',
    'bonjour', 'merci', 'oui', 'mais', 'parce', 'avec', 'pour', 'dans', 'sur',
    'au', 'aux', 'quels', 'quel', 'quelle', 'quelles', 'comment', 'où',
    'pourquoi', 'quand', "aujourd'hui", 'demain', 'hier', 'ça', 'voilà',
    'allez', 'ouais', 'cuisiner', 'café', 'thé', 'temps', 'voulez', 'avez',
  ],
  // Italian. Ordinary English words like "come", "no" and "si" are excluded:
  // a shared word would let an English-only message through to the proofreader.
  'it': [
    'il', 'lo', 'gli', 'le', 'un', 'una', 'del', 'della', 'di', 'da', 'per',
    'con', 'in', 'su', 'è', 'sono', 'ho', 'hai', 'non', 'che', 'perché',
    'dove', 'quando', 'mi', 'ti', "c'è", 'ci sono', 'molto', 'bene',
    'grazie', 'ciao', 'prego', 'sì', 'ma', 'oggi', 'domani', 'ieri',
    'beh', 'cioè', 'insomma', 'dai', 'allora',
  ],
  // Brazilian Portuguese. Shared English words ("a", "o", "no", "sim") are
  // excluded: one would let an English-only message through to the proofreader.
  'pt': [
    'os', 'as', 'um', 'uma', 'do', 'da', 'dos', 'das', 'na', 'ao', 'à',
    'de', 'que', 'quem', 'para', 'por', 'com', 'em', 'é', 'são', 'está',
    'estou', 'tenho', 'tem', 'não', 'você', 'ele', 'ela', 'nós', 'eles',
    'elas', 'muito', 'bem', 'obrigado', 'obrigada', 'olá', 'beleza', 'mas',
    'porque', 'hoje', 'amanhã', 'ontem', 'né', 'então', 'legal', 'celular',
    'ônibus', 'gosta', 'quais',
  ],
  'en': [
    'the',
    'you',
    'we',
    'they',
    'is',
    'are',
    'was',
    'were',
    'have',
    'has',
    'does',
    'did',
    'will',
    'would',
    'can',
    'could',
    'should',
    'and',
    'this',
    'that',
    'my',
    'your',
    'our',
    'their',
    'with',
    'not',
    'yes',
    'please',
    'thanks',
    'today',
    'tomorrow',
    'yesterday',
    'because',
    'but',
    'if',
    'there',
    'here',
    'what',
    'when',
    'why',
    'how',
    'who',
    'which',
  ],
};

/// True when [text] plausibly contains the TARGET language.
///
/// Different scripts use the existing script check. Same-script pairs use the
/// hint lists above: without them, an all-English sentence would pass a German
/// proofreader just because it contains Latin letters.
bool hasTargetLanguageText({
  required String text,
  required String target,
  required String native,
}) {
  if (text.trim().isEmpty) return false;
  final targetFamily = LanguagePair.scriptFamily[target];
  final nativeFamily = LanguagePair.scriptFamily[native];
  if (targetFamily != nativeFamily) {
    return PackChecks.forTarget(target, native).hasAnyTarget(text);
  }
  if (target == 'de' && RegExp(r'[äöüßÄÖÜ]').hasMatch(text)) return true;
  final hints = kTargetLanguageHints[target];
  if (hints == null || hints.isEmpty) {
    // Pair not covered yet: leave the decision to the (hardened) prompt.
    return true;
  }
  final words = text
      .toLowerCase()
      .split(RegExp(r'[^\p{L}]+', unicode: true))
      .where((w) => w.isNotEmpty)
      .toSet();
  return words.any(hints.contains);
}
