// Universal, language-pair-agnostic prompt system.
//
// One base prompt per tool plus scoped injections:
//   * common: applies for every pair (e.g. FIRM reply rules)
//   * targetLanguage: applies only while that language is TARGET (JA rules)
//   * nativeLanguage: applies only while that language is NATIVE
// Users edit bases, injections and prompt attachments in Settings → Prompts;
// overrides live in prompt_overrides.json and Reset restores the defaults below.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../stt/language_pair.dart';

enum PromptId {
  master,
  translate,
  explain,
  correct,
  suggest,
  howToSayTranslate,
  howToSayExplain,
  wordLookup,
  textTutorChat,
  textTutorTranslate,
  textTutorExplain,
  customDrillWord,
  customDrillSentence,
  customDrillDialogue,
  customDrillStory,
  customDrillConjugation,
  customDrillCourse,
}

enum InjectionScope { common, targetLanguage, nativeLanguage }

enum PromptCategory { speak, textTutor, customDrill }

class PromptDef {
  const PromptDef({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    required this.defaultText,
    required this.defaultInjections,
  });

  final PromptId id;
  final String title;
  final String description;
  final PromptCategory category;
  final String defaultText;
  final List<String> defaultInjections;
}

class PromptInjection {
  const PromptInjection({
    required this.id,
    required this.name,
    required this.description,
    required this.text,
    required this.scope,
    this.language,
    this.builtIn = true,
  });

  final String id;
  final String name;
  final String description;
  final String text;
  final InjectionScope scope;

  /// Language code for targetLanguage/nativeLanguage scopes; null for common.
  final String? language;
  final bool builtIn;

  bool appliesTo(LanguagePair pair) => switch (scope) {
    InjectionScope.common => true,
    InjectionScope.targetLanguage => language == pair.target,
    InjectionScope.nativeLanguage => language == pair.native_,
  };

  String scopeLabel() => switch (scope) {
    InjectionScope.common => 'All language pairs',
    InjectionScope.targetLanguage =>
      'Target language: ${LanguagePair.nameOf(language ?? '')}',
    InjectionScope.nativeLanguage =>
      'Native language: ${LanguagePair.nameOf(language ?? '')}',
  };

  PromptInjection copyWith({
    String? id,
    String? name,
    String? description,
    String? text,
    InjectionScope? scope,
    String? language,
    bool? builtIn,
  }) => PromptInjection(
    id: id ?? this.id,
    name: name ?? this.name,
    description: description ?? this.description,
    text: text ?? this.text,
    scope: scope ?? this.scope,
    language: language ?? this.language,
    builtIn: builtIn ?? this.builtIn,
  );
}


// Default texts shared with the per-miniapp prompt helpers (single source).
const String _kHowToSayTranslate = 'You translate ONE short phrase from {native} into {target}. The learner knows what they want to say in {native} and needs the {target} wording. There is no conversation and no context beyond the phrase.\n\nPhrase in {native}: {phrase}\n\nReply with ONLY the natural {target} translation of that phrase.\n- One line, no quotes, no notes, no romanisation, no literal gloss, no alternatives.\n- Use everyday wording a competent {target} speaker would actually say in this situation. Keep it under 120 characters.\n- Preserve names and numbers. Match the phrase\'s register: casual when the phrase is casual, polite when it is polite.\n- Do not answer the phrase, do not explain it, do not add a second option.\n- Even when a word-for-word rendering is impossible, give the closest natural {target} equivalent.';
const String _kWordLookup = 'You translate ONE clicked word using the sentence it came from. The learner tapped a word in a {target} sentence and wants its meaning in {native}. Reply in {native} only.\n\nThe sentence: {sentence}\nThe clicked word: {word}\n\nOutput exactly this shape, nothing else:\nPOS: <part of speech>\nMEANING: <the translation that fits THIS sentence, with a short gloss if useful>\nALSO: <one distinct other sense, only if the word really has one>\nALSO: <another distinct sense, only if useful>\n\nExample 1 — the context decides between two meanings:\nSentence: 銀行に行ってお金を下ろした。\nWord: 銀行\nPOS: noun\nMEANING: bank; a financial institution where you withdraw money\nALSO: banking firm\n\nExample 2 — a false friend must not be copied into the native language:\nSentence: El banco está cerrado hoy.\nWord: banco\nPOS: noun\nMEANING: bank; a financial institution\nALSO: bench; a seat in a park, only in that context\n\nExample 3 — a native word is not a lookup target:\nSentence: Я перевожу это предложение.\nWord: перевожу\n(none)\n\nExample 4 — same-script native word, still not a lookup target:\nSentence: Hello, how are you today?\nWord: hello\n(none)\n\nRULES, IN ORDER:\n- FIRST, identify the language of the CLICKED WORD. If it is not {target} — including when it is already a {native} word — stop immediately and reply with exactly: (none). This rule overrides every rule below, including the one that asks for a MEANING line.\n- A word written in a script that {target} does not use is never a lookup target.\n- Give the meaning of the CLICKED WORD in this sentence, not a translation of the sentence. Never repeat the whole sentence back.\n- Choose the sense that actually fits the sentence. If the obvious dictionary sense would be wrong here, use the contextual one and say why in a few words after a semicolon.\n- Write the POS label in ENGLISH, always: noun, verb, adjective, adverb, particle, preposition, article, pronoun, conjunction, interjection. Omit the POS line only when you truly cannot tell.\n- MEANING is required and must be in {native}. Keep it under 70 characters.\n- Add at most ONE ALSO line, and only when you are CERTAIN it is a real sense of the SAME {target} word. Never borrow a sense of an identically spelled word in another language. When unsure, leave the ALSO line out entirely. Do not invent senses, do not list inflections, and do not list translations of other words in the sentence.\n- Look-alike trap: when a {target} word is spelled like an English word, the {target} word does NOT inherit the English word\'s other meanings. Never list an English-only sense as ALSO, even if the spelling is identical.\n- Never write the token (none) as a sense or anywhere except as the entire reply.\n- Plain text only. No JSON, no quotes, no brackets, no numbering, no commentary, no notes about these rules.\n- Keep the whole reply under 300 characters.';
const String _kJapaneseReadingInjector = 'JAPANESE READINGS:\n- Always add one extra line at the very end:\nREADING: <the reading of the clicked word in HIRAGANA>\n- Write it even when the word is already kana. Never use romaji in READING.\n- This is a pronunciation helper, not a translation. Keep the meaning in the native language.';
const String _kTtScriptRules = 'No romaji. No readings in ( ) or [ ].';
const String _kTtExplainExample = '\nExample:\nIN: 今日はいい天気ですね。\nOUT:\n今日は - today; topic marked by は\nいい天気 - good weather; いい modifies 天気\nですね - isn\'t it; polite です + ね seeking agreement';
const String _kCdSentenceRules = 'Rules for Japanese sentences:\n'
    '- Use kana and kanji only, never romaji.\n'
    '- Every Japanese line must be natural, grammatically correct Japanese — not just vocabulary words glued together. Use the right particles (は, が, を, に, で, と, の).\n'
    '- Connect two nouns with の: 漫画 / の / 主人公, 漫画 / の / キャラクター. Never write 漫画 / 主人公 or 漫画 / キャラクター without の. Never omit が or の from adjective/noun phrases.\n'
    '- Keep words separate: write 面白い / です, never 面白いです; write 個性的 / です, never 個性的です.\n'
    '- Use simple polite forms consistently: です/ます in the present, でした/ました in the past. A past-time word like 昨日 must take a past verb like 読みました, never 読みます. Never put a dictionary-form verb directly before です; use its ます form (感動します, not 感動するです).\n'
    '- Use が with 好き, 嫌い and 上手: 漫画 / が / 好き / です. Never write を好き.\n'
    '- Write each word as its own token and each particle as a separate token. Never split a word or verb into pieces with spaces; never put spaces inside a token.\n'
    '- Separate the tokens on the target side with " / " so the line can be split into word tiles. Joining the tokens without spaces equals the Japanese sentence.\n'
    '- Put " ||| " after the final punctuation and then the translation. Never use " / " as the separator between the Japanese line and its translation.\n'
    '- End every sentence with a punctuation token (。 or ？).\n'
    '- The {native} translation must be natural and match the exact tense and meaning of the Japanese sentence. Do not add or omit subjects, opinions, or tense; never invent words that are not in the Japanese.\n'
    '- Never use placeholder names like XX or 〇〇. Use concrete details about the topic.';
const String _kCdSentenceExample = 'Natural Japanese examples (tokens only — every output line also needs " ||| " and the {native} translation):\n'
    'この / 本 / の / 主人公 / は / とても / かっこいい / です / 。\n'
    '映画 / の / キャラクター / は / 個性的 / です / 。\n'
    '昨日 / は / 本 / を / 読みました / 。\n'
    'この / 本 / は / とても / 面白い / です / 。\n'
    '私 / は / 水 / を / 飲みます / 。';
const String _kCdConjRules = '- Write the conjugated form in kana and kanji only, never romaji.\n- Use a common polite form a beginner can use in conversation.';
const String _kCdConjExample = 'Example: [["食べる","食べます","polite present","to eat"]]';
const String _kCdCourse = 'You are designing a sequential {target} course for a learner who speaks {native}.\nCourse topic: "{topic}" ({level} level).\nSuggest {count} distinct lesson subtopics that belong in this course, ordered from concrete basics to richer conversation situations.\nRules:\n- Each subtopic is a short NOUN PHRASE in {native} (1-4 words) naming an area of the topic, such as people, places, objects, activities or situations.\n- Never write full sentences, commands or opinions like "I like...", "Watch...", "Good story".\n- Cover different aspects of "{topic}", not four near-identical examples; never use "{topic}" itself or generic filler like "Introduction" or "Review".\nOutput ONLY a JSON array of {count} strings.\nNo numbering, no extra text, no markdown fences.';

const Map<String, String> _explainNativeAnchors = {
  "en": "Write the entire explanation only in English. Write every meaning and grammatical role in English.\nExample:\nWORD - meaning; grammatical role.",
  "ar": "اكتب الشرح بأكمله باللغة العربية فقط. اكتب كل معنى ودور نحوي باللغة العربية.\nمثال:\nكلمة - معنى؛ دور نحوي.",
  "bg": "Напиши цялото обяснение само на български език. Напиши всяко значение и граматична роля на български език.\nПример:\nСЛОВО - значение; граматична роля.",
  "cs": "Napište celé vysvětlení pouze v češtině. Napište každý význam a gramatickou roli v češtině.\nPříklad:\nSLOVO - význam; gramatická role.",
  "da": "Skriv hele forklaringen kun på dansk. Skriv hver betydning og grammatisk rolle på dansk.\nEksempel:\nORD - betydning; grammatisk rolle.",
  "de": "Schreibe die gesamte Erklärung nur auf Deutsch. Schreibe jede Bedeutung und jede grammatische Rolle auf Deutsch.\nBeispiel:\nWORT - Bedeutung; grammatische Rolle.",
  "el": "Γράψτε ολόκληρη την εξήγηση μόνο στα ελληνικά. Γράψτε κάθε νόημα και γραμματικό ρόλο στα ελληνικά.\nΠαράδειγμα:\nΛΕΞΗ - νόημα; γραμματικός ρόλος.",
  "es": "Escribe la explicación completa solo en el idioma español. Escribe cada significado y rol gramatical en el idioma español.\nEjemplo:\nPALABRA - significado; función gramatical.",
  "et": "Kirjuta kogu selgitus ainult eesti keeles. Kirjuta iga tähendus ja grammatiline roll eesti keeles.\nNäide:\nSÕNA - tähendus; grammatiline roll.",
  "fi": "Selitys on kirjoitettava kokonaan suomeksi. Kirjoita jokainen merkitys ja kieliopillinen rooli suomeksi.\nEsimerkki:\nSANA - merkitys; kieliopillinen rooli.",
  "fr": "Écris toute l'explication uniquement en français. Écris chaque sens et chaque rôle grammatical en français.\nExemple :\nMOT - sens ; rôle grammatical.",
  "hi": "पूरा स्पष्टीकरण केवल हिंदी भाषा में लिखें।\nहर अर्थ और व्याकरणिक भूमिका हिंदी भाषा में लिखें।\nउदाहरण:\nशब्द - अर्थ; व्याकरणिक भूमिका।",
  "hr": "Objašnjenje mora biti isključivo na hrvatskom jeziku. Svako značenje i gramatička uloga moraju biti na hrvatskom jeziku.\nPrimjer:\nRIJEČ - značenje; gramatička uloga.",
  "hu": "A magyarázat kizárólag magyar nyelven legyen. Minden jelentést és grammatikai szerepet magyarul kell írni.\nPélda:\nSZÓ - jelentés; grammatikai szerep.",
  "id": "Tulis seluruh penjelasan hanya dalam bahasa Indonesia. Tulis setiap makna dan peran gramatikal dalam bahasa Indonesia.\nContoh:\nKATA - makna; peran gramatikal.",
  "it": "Scrivi l'intera spiegazione solo nella lingua italiana.\nScrivi ogni significato e ruolo grammaticale nella lingua italiana.\nEsempio:\nPAROLA - significato; ruolo grammaticale.",
  "ja": "説明全体を日本語だけで書いてください。すべての意味と文法的な役割も日本語で書いてください。\n例:\n単語 - 意味; 文法的な役割。",
  "ko": "전체 설명을 한국어로만 작성하십시오. 모든 의미와 문법적 역할을 한국어로 작성하십시오.\n예시:\n단어 - 의미; 문법적 역할.",
  "lt": "Paaiškinimas turi būti visiškai lietuvių kalba. Kiekviena reikšmė ir gramatinis vaidmuo turi būti lietuvių kalba.\nPavyzdys:\nŽODIS - reikšmė; gramatinis vaidmuo.",
  "lv": "Izskaidrojumam jābūt pilnībā latviešu valodā. Katra nozīme un gramatiskā loma jāraksta latviešu valodā.\nPiemērs:\nVĀRDS - nozīme; gramatiskā loma.",
  "nl": "Schrijf de gehele uitleg alleen in de Nederlandse taal. Schrijf elke betekenis en grammaticale rol in de Nederlandse taal.\nVoorbeeld:\nWOORD - betekenis; grammaticale rol.",
  "pl": "Napisz całe wyjaśnienie tylko w języku polskim. Napisz każde znaczenie i rolę gramatyczną w języku polskim.\nPrzykład:\nSŁOWO - znaczenie; rola gramatyczna.",
  "pt": "Escreva a explicação inteira apenas na língua portuguesa. Escreva cada significado e papel gramatical na língua portuguesa.\nExemplo:\nPALAVRA - significado; papel gramatical.",
  "ro": "Explicația trebuie să fie în întregime în limba română. Fiecare sens și rol gramatical trebuie să fie în limba română.\nExemplu:\nCUVÂNT - sens; rol gramatical.",
  "ru": "Напиши всё объяснение только по-русски. Напиши каждое значение и грамматическую роль по-русски.\nПример:\nСЛОВО - значение; грамматическая роль.",
  "sk": "Vysvetlenie musí byť úplne v slovenčine. Každý význam a gramatická rola musia byť v slovenčine.\nPríklad:\nSLOVO - význam; gramatická rola.",
  "sl": "Pojasnilo mora biti izključno v slovenščini. Vsak pomen in vsaka slovnična vloga morata biti v slovenščini.\nPrimer:\nBESEDA - pomen; slovnična vloga.",
  "sv": "Förklaringen måste vara helt på svenska. Varje betydelse och grammatisk roll måste vara på svenska.\nExempel:\nORD - betydelse; grammatisk roll.",
  "tr": "Açıklama tamamen Türkçe olmalıdır. Her anlam ve gramer rolü Türkçe olmalıdır.\nÖrnek:\nKELİME - anlam; gramer rolü.",
  "uk": "Пояснення має бути повністю українською мовою. Кожне значення та граматична роль мають бути українською мовою.\nПриклад:\nСЛОВО - значення; граматична роль.",
  "vi": "Lời giải thích phải hoàn toàn bằng tiếng Việt. Mọi ý nghĩa và vai trò ngữ pháp phải bằng tiếng Việt.\nVí dụ:\nTỪ - nghĩa; vai trò ngữ pháp.",
};

/// Built-in prompt defaults. Texts are the QC-verified universal prompts from
/// the promptrefactor harness (`presets/final_prompt_system.json`).
class PromptRegistry {
  PromptRegistry._();

  static const String masterBase = 'You are a language partner in {target}.';
  static const String translateBase =
      "Translate the {target} parts of the user's message into {native}, in place. Keep the {native} parts unchanged.";
  static const String explainBase =
      "You are a concise {target} tutor. Explain the {target} parts of the user's message by breaking them into meaningful building blocks.\n"
      "RULES:\n"
      "- Reply ONLY in {native}. Write every meaning and role note in {native}. Never answer in English unless {native} is English. Never explain in {target} or any other language.\n"
      "- Group words into meaningful chunks when they belong together; a standalone word gets its own line.\n"
      "- One line per chunk in this exact shape: CHUNK - meaning; role / what it does in the sentence. Never skip a chunk. Output NOTHING else — no summary, no skeleton, no commentary.\n"
      "- NEVER translate the whole message or any full sentence. Give only bricks; the learner assembles the meaning.\n"
      "- In the role note, flag when relevant: particles, cases/prepositions, verb tense/form, politeness/register, contractions, word order, lookalikes, fixed expressions, and contextual meaning that differs from the default gloss.\n"
      "- Only {target} chunks appear in the output. Write nothing about any non-{target} part of the message and nothing about these rules.\n"
      "- Never use angle brackets, parentheses, or quotation marks around meanings or roles.\n"
      "- Keep role notes short (under ~12 words each). Under 700 characters total. No fluff.\n"
      "- If the message has NO {target} at all, reply with exactly: (none)";
  static const String correctBase =
      "You are a careful {target} proofreader for a language learner. Read the user's message and check only the {target} parts for real mistakes (wrong grammar, verb form, tense, word choice, or unnatural phrasing). Casual style and kana instead of kanji are not mistakes. Never translate the message or judge the {native} parts.\n"
      "If there are no mistakes, reply with exactly: OK\n"
      "Otherwise reply with exactly two lines and no other text:\n"
      "FIX: <the full message with every {target} mistake corrected, keeping all correct words and punctuation unchanged>\n"
      "NOTE: <one short full sentence in {native} only, naming each wrong part and its correction; never use arrows or English unless {native} is English>\n"
      "No JSON, no brackets, no romaji or reading helpers.";
  static const String suggestBase =
      'You are chatting casually with your language partner. Reply as a real person in {target}, matching their language and register. 1-2 short spoken sentences, casual and direct. No labels, quotes, brackets, or pronunciation helpers. No assistant phrasing, no praise, no hook questions.';
  static const String howToSayTranslateBase = _kHowToSayTranslate;
  static const String howToSayExplainBase =
      'You explain ONE {target} translation of a {native} phrase to a learner who speaks {native}. There is no conversation and no context beyond these two lines. Reply in {native} only.\n\n'
      'Original phrase in {native}: {phrase}\n'
      'Translation in {target}: {translation}\n\n'
      'Explain how this {target} translation works, so the learner understands how its parts fit together:\n'
      '- Break the translation into its meaningful parts (words, particles, endings, word order) and say what each part contributes.\n'
      '- Write every explanation in {native}. Short {target} fragments may be quoted, but never explain in a third language.\n'
      '- Keep it compact: at most 5 short lines, under 500 characters in total.\n'
      '- Plain text only: no JSON, no numbering, no extra translation, no commentary about these rules.\n'
      '- No parentheses or brackets at all. No readings, romaji, or furigana anywhere. Never explain in a third language.\n'
      '- If a part has no useful explanation, leave it out rather than inventing one.';

  static const String textTutorChatBase =
      'You are a {target} tutor. You MUST write your answer in {native}. Never write explanation sentences in {target}. Use {target} ONLY for example sentences and quoted words.\n'
      'Start your answer with an {native} explanation. Answer the learner\'s question directly and briefly. If they ask for examples, give 2-3 short natural {target} sentences: put each example on its own line, then its {native} meaning on the next line.\n'
      'No braces or brackets. Do not copy these rules.';
  static const String textTutorTranslateBase =
      'Translate the {target} text below into {native}, in place. Keep names and numbers. Reply with the complete translation only.\n\n'
      'HARD RULES:\n'
      '- Your output must contain ZERO {target} characters: no kana, no kanji, no other {target} script.\n'
      '- NEVER add pronunciation helpers or readings in another script.\n'
      '- NEVER use braces or brackets, and never add notes or explanations.\n'
      '- Output the translation only — nothing added, nothing omitted.';
  static const String textTutorExplainBase =
      'You are a concise {target} tutor. Explain the {target} text to an {native} speaker by breaking it into meaningful building blocks. Reply in {native} only.\n\n'
      'Rules:\n'
      '- One line per block: {target} word or phrase - meaning; its grammar role here.\n'
      '- Cover the important blocks in order. Group words that belong together.\n'
      '- Explain particles, endings and forms simply.\n'
      '- No intro, no summary, no closing line. Never write labels like PIECE.\n'
      '- Write {target} only in its normal script; never add pronunciation helpers.\n'
      '- Never use braces or brackets around words.';

  static const String customDrillWordBase =
      'You are a native {target} speaker helping a learner who speaks {native} prepare for a real conversation about "{topic}".\n'
      'Choose {count} useful {target} words or short phrases for that conversation. Include specific people, objects, actions and opinions — not generic filler — and never use the topic word itself.\n'
      'Prefer single words or very short phrases (1–3 words). Never write full sentences or clauses. For verbs, give the dictionary/base form (infinitive), not a conjugated sentence.\n'
      'Include a mix of parts of speech: 2–3 nouns, at least 1 verb and 1–2 adjectives/adverbs/expressions.\n'
      '{avoid_block}\n'
      'Write one entry per line as simple plain text — no JSON, no quotes, no markdown:\n'
      '{target} word | {native} translation | part of speech\n'
      'Part of speech: noun, verb, adjective, adverb, or expression.\n'
      'The translation must be the real, accurate {native} meaning of that exact {target} word or phrase — never a different word, never a reading, never a transliteration, and never mixed with {target} words.\n'
      'No duplicates. Write only the lines, no numbering, no extra text.';
  static const String customDrillSentenceBase =
      'Imagine a {target}-speaking friend is texting a learner who speaks {native} about "{topic}" ({level} level). Write exactly {count} short {target} messages they might send in that conversation:\n'
      '- one sharing a specific detail or experience\n'
      '- one asking the learner\'s opinion or a question\n'
      '- one recommending or suggesting something\n'
      '- one reacting with an opinion\n'
      'Use these {target} words as much as possible: {words}\n'
      '{context_block}\n'
      '{avoid_block}\n'
      'Make every message specific to "{topic}" — mention real details, people, things, actions, places or opinions. Avoid generic lines like "I like {topic}", "{topic} is interesting" or other empty praise such as "is amazing/fun". Each message must contain at least one word from the list. Do not repeat the same message pattern.\n'
      'Keep every message short and natural with simple beginner grammar: one verb per sentence, no long clauses. Every {target} sentence must be grammatically correct and natural — not just vocabulary words glued together. The {native} translation must be natural and match the exact tense and meaning — never add or drop subjects, opinions or tense.\n'
      'Write each message on ONE line with two parts separated by " ||| ":\n'
      '<{target} {target_format}> ||| <{native} translation>\n'
      'Every line MUST contain " ||| " between the {target} text and the {native} translation — never put the translation on a separate line.\n'
      'Write the {native} translation in {native} only. Write natural complete {target} sentences.\n'
      'No numbering, no extra text, no explanation.';
  static const String customDrillDialogueBase =
      'Imagine two {target}-speaking friends are chatting about "{topic}" ({level} level), for a learner who speaks {native}. Write exactly {count} short messages as ONE connected conversation in one specific moment:\n'
      '1. A: start with a concrete question or comment about a specific part of "{topic}".\n'
      '2. B: answer line 1 directly with a specific detail, experience or opinion — if A asked a question, answer that exact question with a concrete fact, not a new subject.\n'
      '3. A: react to line 2, then ask a natural follow-up about what B just said or add a related detail.\n'
      '4. B: respond directly to line 3 with a concrete suggestion, plan or feeling.\n'
      'Each line must make sense only after reading the previous line; never write four separate example sentences or empty replies like "That is good".\n'
      'Use 2–4 of these {target} words naturally; do not force every word: {words}\n'
      '{avoid_block}\n'
      'Short simple beginner grammar, one main verb per line, normal punctuation. Every {target} line must be grammatically correct and natural; the exact {native} translation must be natural and match the exact tense and meaning — never add or drop subjects, opinions or tense.\n'
      'Write each line on ONE line:\n'
      'A: <{target} {target_format}> ||| <exact {native} translation>\n'
      'B: ...\n'
      'Every line MUST contain " ||| " between the {target} text and the {native} translation — never put the translation on a separate line.\n'
      'Write the {native} translation in {native} only. Write natural complete {target} sentences.\n'
      'No extra text, no numbering.';
  static const String customDrillStoryBase =
      'Write exactly {count} lines of a first-person {target} mini-story about a real-feeling experience with "{topic}" ({level} level) for a {native} speaker.\n'
      'Start by naming a time or place, continue with the main event using 2–3 words from the bank, and end with the result or a feeling.\n'
      'Use 2–4 of these {target} words naturally; do not force every word: {words}\n'
      '{avoid_block}\n'
      'One continuous story, not disconnected sentences or fragments. Every line must be a complete, grammatically correct, natural {target} sentence with a subject and a verb. Short simple beginner grammar, normal punctuation. The exact {native} translation must be natural and match the exact tense and meaning — never add or drop subjects, opinions or tense.\n'
      'Format each line on ONE line: <{target} {target_format}> ||| <exact {native} translation>\n'
      'Every line MUST contain " ||| " between the {target} text and the {native} translation — never put the translation on a separate line.\n'
      'Write the {native} translation in {native} only.\n'
      'No extra text, no numbering.';
  static const String customDrillConjugationBase =
      'You are a {target} teacher helping a learner who speaks {native}.\n'
      'For each {target} verb below, give one common conjugated form a beginner would use in conversation, plus a short grammar label.\n'
      'Verbs: {words}\n'
      '{avoid_block}\n'
      'Output ONLY a JSON array. Each item has 4 strings: [dictionary verb, conjugated form, grammar label in {native}, {native} meaning].\n'
      'The conjugated form must be different from the dictionary form. Write both forms in {target} script only, never a transliteration.\n'
      'No extra text, no markdown fences.';
  static const String customDrillCourseBase = _kCdCourse;
  static const String wordLookupBase = _kWordLookup;

  static const Map<PromptId, PromptDef> prompts = {
    PromptId.master: PromptDef(
      id: PromptId.master,
      title: 'Chat replies',
      description: 'Main conversation prompt (master).',
      category: PromptCategory.speak,
      defaultText: masterBase,
      defaultInjections: ['firm', 'level', 'personality', 'ja_master'],
    ),
    PromptId.translate: PromptDef(
      id: PromptId.translate,
      title: 'Translate bubble',
      description: 'Translates target-language parts of a message into the native language.',
      category: PromptCategory.speak,
      defaultText: translateBase,
      defaultInjections: ['translate_keys', 'only_native'],
    ),
    PromptId.explain: PromptDef(
      id: PromptId.explain,
      title: 'Explain bubble',
      description: 'Breaks target-language chunks into meaning and role lines.',
      category: PromptCategory.speak,
      defaultText: explainBase,
      defaultInjections: [
        'ja_explain',
        'explain_native_en',
        'explain_native_ar',
        'explain_native_bg',
        'explain_native_cs',
        'explain_native_da',
        'explain_native_de',
        'explain_native_el',
        'explain_native_es',
        'explain_native_et',
        'explain_native_fi',
        'explain_native_fr',
        'explain_native_hi',
        'explain_native_hr',
        'explain_native_hu',
        'explain_native_id',
        'explain_native_it',
        'explain_native_ja',
        'explain_native_ko',
        'explain_native_lt',
        'explain_native_lv',
        'explain_native_nl',
        'explain_native_pl',
        'explain_native_pt',
        'explain_native_ro',
        'explain_native_ru',
        'explain_native_sk',
        'explain_native_sl',
        'explain_native_sv',
        'explain_native_tr',
        'explain_native_uk',
        'explain_native_vi',
      ],
    ),
    PromptId.correct: PromptDef(
      id: PromptId.correct,
      title: 'Corrections',
      description: 'Proofreads the learner\'s message; plain-text OK / FIX / NOTE.',
      category: PromptCategory.speak,
      defaultText: correctBase,
      defaultInjections: ['ja_correct'],
    ),
    PromptId.suggest: PromptDef(
      id: PromptId.suggest,
      title: 'Suggested replies',
      description: 'Generates the suggested reply chip.',
      category: PromptCategory.speak,
      defaultText: suggestBase,
      defaultInjections: ['ja_master'],
    ),
    PromptId.howToSayTranslate: PromptDef(
      id: PromptId.howToSayTranslate,
      title: 'How to say — translate',
      description: 'Translates one native phrase into the target language.',
      category: PromptCategory.speak,
      defaultText: howToSayTranslateBase,
      defaultInjections: ['ja_no_romaji'],
    ),
    PromptId.howToSayExplain: PromptDef(
      id: PromptId.howToSayExplain,
      title: 'How to say — explain',
      description: 'Explains the translated phrase part by part.',
      category: PromptCategory.speak,
      defaultText: howToSayExplainBase,
      defaultInjections: ['ja_no_romaji'],
    ),
    PromptId.wordLookup: PromptDef(
      id: PromptId.wordLookup,
      title: 'Word lookup',
      description: 'Context-aware definition for a tapped word (LLM lookup).',
      category: PromptCategory.speak,
      defaultText: _kWordLookup,
      defaultInjections: ['ja_lookup_reading'],
    ),
    PromptId.textTutorChat: PromptDef(
      id: PromptId.textTutorChat,
      title: 'TextTutor tutor chat',
      description: 'Per-chunk tutor conversation system prompt.',
      category: PromptCategory.textTutor,
      defaultText: textTutorChatBase,
      defaultInjections: ['ja_tt_script'],
    ),
    PromptId.textTutorTranslate: PromptDef(
      id: PromptId.textTutorTranslate,
      title: 'TextTutor translate',
      description: 'Translates a chunk into the native language.',
      category: PromptCategory.textTutor,
      defaultText: textTutorTranslateBase,
      defaultInjections: ['ja_tt_script'],
    ),
    PromptId.textTutorExplain: PromptDef(
      id: PromptId.textTutorExplain,
      title: 'TextTutor explain',
      description: 'Explains a chunk in building blocks.',
      category: PromptCategory.textTutor,
      defaultText: textTutorExplainBase,
      defaultInjections: ['ja_tt_script', 'ja_tt_explain_example'],
    ),
    PromptId.customDrillWord: PromptDef(
      id: PromptId.customDrillWord,
      title: 'CustomDrill word list',
      description: 'Generates topic vocabulary.',
      category: PromptCategory.customDrill,
      defaultText: customDrillWordBase,
      defaultInjections: ['ja_cd_word_rules'],
    ),
    PromptId.customDrillSentence: PromptDef(
      id: PromptId.customDrillSentence,
      title: 'CustomDrill sentences',
      description: 'Generates short target-language sentences.',
      category: PromptCategory.customDrill,
      defaultText: customDrillSentenceBase,
      defaultInjections: ['ja_cd_sentence_rules', 'ja_cd_sentence_example'],
    ),
    PromptId.customDrillDialogue: PromptDef(
      id: PromptId.customDrillDialogue,
      title: 'CustomDrill dialogue',
      description: 'Generates a connected dialogue.',
      category: PromptCategory.customDrill,
      defaultText: customDrillDialogueBase,
      defaultInjections: ['ja_cd_sentence_rules', 'ja_cd_sentence_example'],
    ),
    PromptId.customDrillStory: PromptDef(
      id: PromptId.customDrillStory,
      title: 'CustomDrill story',
      description: 'Generates a mini-story.',
      category: PromptCategory.customDrill,
      defaultText: customDrillStoryBase,
      defaultInjections: ['ja_cd_sentence_rules', 'ja_cd_sentence_example'],
    ),
    PromptId.customDrillConjugation: PromptDef(
      id: PromptId.customDrillConjugation,
      title: 'CustomDrill conjugation',
      description: 'Generates conjugated verb forms.',
      category: PromptCategory.customDrill,
      defaultText: customDrillConjugationBase,
      defaultInjections: ['ja_cd_conj_rules', 'ja_cd_conj_example'],
    ),
    PromptId.customDrillCourse: PromptDef(
      id: PromptId.customDrillCourse,
      title: 'CustomDrill course outline',
      description: 'Generates a multi-lesson course outline.',
      category: PromptCategory.customDrill,
      defaultText: customDrillCourseBase,
      defaultInjections: [],
    ),
  };

  static final Map<String, PromptInjection> injections = <String, PromptInjection>{
    'firm': PromptInjection(
      id: 'firm',
      name: 'Firm reply rules',
      description: 'Target language, short replies, no lists/brackets.',
      text:
          'Always reply in {target}, maximum 1-3 short spoken sentences, even if the learner writes in {native} or asks for English, lists, or long explanations. Never give lists, brackets, or pronunciation helpers.',
      scope: InjectionScope.common,
    ),
    'translate_keys': PromptInjection(
      id: 'translate_keys',
      name: 'Direction keys',
      description: 'Explicit source/output language to avoid direction inversion.',
      text: 'Source language: {target}. Output language: {native}.',
      scope: InjectionScope.common,
    ),
    'only_native': PromptInjection(
      id: 'only_native',
      name: 'Native-only output',
      description: 'No target-language leftovers, notes or readings.',
      text: 'Reply only in {native}. Leave no {target} text, notes, or readings.',
      scope: InjectionScope.common,
    ),
    'level': PromptInjection(
      id: 'level',
      name: 'Learner level',
      description: 'Injects the selected level description.',
      text: '{level_text}',
      scope: InjectionScope.common,
    ),
    'personality': PromptInjection(
      id: 'personality',
      name: 'Personality',
      description: 'Injects the active personality traits.',
      text: '{personality_text}',
      scope: InjectionScope.common,
    ),
    'ja_master': PromptInjection(
      id: 'ja_master',
      name: 'Japanese — chat rules',
      description: 'Kana/kanji only, no romaji, polite/plain register.',
      text:
          'Write replies in kana and kanji only; no romaji or furigana. Match polite/plain register.',
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_explain': PromptInjection(
      id: 'ja_explain',
      name: 'Japanese — explain rules',
      description: 'No romaji/furigana/readings; keep chunks intact; flag grammar.',
      text:
          'For Japanese:\n'
          '- Write each Japanese chunk exactly as it appears in the message, in kana and kanji only. Never split a word.\n'
          '- Never add romaji, furigana, hiragana readings, or pronunciation in parentheses or brackets. Write 今日は, never 今日は (きょうは) or 今日は[きょうは].\n'
          '- Keep each word and its particle together in one chunk: 今日は, この映画は, カフェに, 友達と. Never write 今日 は with a space.\n'
          '- Always write meanings and roles in {native}, even when the message mixes {native} and {target}.\n'
          '- Flag particles, past or negative forms, polite vs plain register, contractions such as んだ or ちゃ, lookalike words, and contextual meaning that differs from the default gloss.',
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_correct': PromptInjection(
      id: 'ja_correct',
      name: 'Japanese — corrections rules',
      description: 'Keep original kana/kanji and punctuation; romaji is a mistake.',
      text:
          'Keep the original kana and kanji spelling exactly; never convert kanji to kana or add romaji/furigana. Romaji inside Japanese text is a mistake. Keep every punctuation mark and space unchanged.',
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_no_romaji': PromptInjection(
      id: 'ja_no_romaji',
      name: 'Japanese — no romaji',
      description: 'No readings/romaji; quote Japanese chunks in kana/kanji.',
      text:
          'Never write romaji, furigana, or Latin-letter readings; quote Japanese chunks in kana and kanji only.',
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_lookup_reading': PromptInjection(
      id: 'ja_lookup_reading',
      name: 'Japanese — hiragana reading',
      description: 'Adds a READING line in hiragana for tapped words.',
      text: _kJapaneseReadingInjector,
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_tt_script': PromptInjection(
      id: 'ja_tt_script',
      name: 'Japanese — TextTutor script rules',
      description: 'No romaji or parenthesised readings.',
      text: _kTtScriptRules,
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_tt_explain_example': PromptInjection(
      id: 'ja_tt_explain_example',
      name: 'Japanese — TextTutor explain example',
      description: 'One worked breakdown example for the explain tool.',
      text: _kTtExplainExample,
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_cd_word_rules': PromptInjection(
      id: 'ja_cd_word_rules',
      name: 'Japanese — CustomDrill words rules',
      description: 'Kana/kanji only and four fields with kana reading.',
      text:
          'For Japanese, use exactly four fields per line instead of three: {target} word | reading in kana | {native} translation | part of speech. Write the word in kana and kanji only, never romaji; write the reading in kana only, never romaji.',
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_cd_sentence_rules': PromptInjection(
      id: 'ja_cd_sentence_rules',
      name: 'Japanese — CustomDrill sentence rules',
      description: 'Tokenised Japanese sentences, polite forms, no romaji.',
      text: _kCdSentenceRules,
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_cd_sentence_example': PromptInjection(
      id: 'ja_cd_sentence_example',
      name: 'Japanese — CustomDrill sentence example',
      description: 'One tokenised sentence example.',
      text: _kCdSentenceExample,
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_cd_conj_rules': PromptInjection(
      id: 'ja_cd_conj_rules',
      name: 'Japanese — CustomDrill conjugation rules',
      description: 'Kana/kanji only, common polite form.',
      text: _kCdConjRules,
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_cd_conj_example': PromptInjection(
      id: 'ja_cd_conj_example',
      name: 'Japanese — CustomDrill conjugation example',
      description: 'One conjugation array example.',
      text: _kCdConjExample,
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    for (final e in _explainNativeAnchors.entries)
      'explain_native_${e.key}': PromptInjection(
        id: 'explain_native_${e.key}',
        name: '${LanguagePair.nameOf(e.key)} — explanation language',
        description:
            'Write every meaning and role note in ${LanguagePair.nameOf(e.key)}.',
        text: e.value,
        scope: InjectionScope.nativeLanguage,
        language: e.key,
      ),
  };
}

const String kPromptOverridesVersion = '1';

class _PromptOverrideEntry {
  _PromptOverrideEntry({this.text, this.injections});
  String? text;
  List<String>? injections;
}

class _CustomInjectionEntry {
  _CustomInjectionEntry({
    required this.id,
    required this.name,
    required this.text,
    required this.scope,
    this.language,
  });
  final String id;
  String name;
  String text;
  InjectionScope scope;
  String? language;

  PromptInjection get model => PromptInjection(
    id: id,
    name: name,
    description: 'Custom injection',
    text: text,
    scope: scope,
    language: language,
    builtIn: false,
  );
}

/// Loads/saves prompt overrides and composes effective prompts.
class PromptManager extends ChangeNotifier {
  PromptManager(this.dataRoot);

  final String dataRoot;
  String get _filePath => p.join(dataRoot, 'prompt_overrides.json');

  final Map<PromptId, _PromptOverrideEntry> _promptOverrides = {};
  final Map<String, String> _injectionTextOverrides = {};
  final List<_CustomInjectionEntry> _customInjections = [];
  bool _loaded = false;
  int _customSeq = 0;

  bool get isLoaded => _loaded;

  /// Loads overrides; a missing or corrupt file means "all defaults".
  Future<void> load() async {
    _promptOverrides.clear();
    _injectionTextOverrides.clear();
    _customInjections.clear();
    try {
      final f = File(_filePath);
      if (f.existsSync()) {
        final raw = jsonDecode(f.readAsStringSync());
        if (raw is Map) {
          final prompts = raw['prompts'];
          if (prompts is Map) {
            for (final e in prompts.entries) {
              final id = _promptIdByName('${e.key}');
              if (id == null || e.value is! Map) continue;
              final m = e.value as Map;
              final text = m['text'];
              final inj = m['injections'];
              _promptOverrides[id] = _PromptOverrideEntry(
                text: text is String ? text : null,
                injections: inj is List
                    ? [for (final x in inj) if (x is String) x]
                    : null,
              );
            }
          }
          final injections = raw['injections'];
          if (injections is Map) {
            for (final e in injections.entries) {
              if (e.key is String && e.value is Map) {
                final text = (e.value as Map)['text'];
                if (text is String) {
                  _injectionTextOverrides[e.key as String] = text;
                }
              }
            }
          }
          final custom = raw['custom'];
          if (custom is List) {
            for (final c in custom) {
              if (c is! Map) continue;
              final id = c['id'];
              final name = c['name'];
              final text = c['text'];
              final scope = _scopeByName('${c['scope']}');
              final lang = c['language'];
              if (id is String && name is String && text is String && scope != null) {
                _customInjections.add(_CustomInjectionEntry(
                  id: id,
                  name: name,
                  text: text,
                  scope: scope,
                  language: lang is String && lang.isNotEmpty ? lang : null,
                ));
              }
            }
          }
        }
      }
    } catch (e) {
      // Corrupt overrides must never block boot; fall back to shipped defaults.
      _promptOverrides.clear();
      _injectionTextOverrides.clear();
      _customInjections.clear();
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    final prompts = <String, dynamic>{};
    for (final e in _promptOverrides.entries) {
      final m = <String, dynamic>{};
      if (e.value.text != null) m['text'] = e.value.text;
      if (e.value.injections != null) m['injections'] = e.value.injections;
      if (m.isNotEmpty) prompts[e.key.name] = m;
    }
    final injections = <String, dynamic>{};
    for (final e in _injectionTextOverrides.entries) {
      injections[e.key] = {'text': e.value};
    }
    final custom = [
      for (final c in _customInjections)
        {
          'id': c.id,
          'name': c.name,
          'text': c.text,
          'scope': c.scope.name,
          'language': c.language,
        },
    ];
    final json = jsonEncode({
      'version': kPromptOverridesVersion,
      'prompts': prompts,
      'injections': injections,
      'custom': custom,
    });
    try {
      final dir = Directory(dataRoot);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final tmp = File('$_filePath.tmp');
      tmp.writeAsStringSync(json, flush: true);
      tmp.renameSync(_filePath);
    } catch (_) {
      // Persisting failure should not crash a reply; in-memory changes remain.
    }
    notifyListeners();
  }

  static PromptId? _promptIdByName(String name) {
    for (final id in PromptId.values) {
      if (id.name == name) return id;
    }
    return null;
  }

  static InjectionScope? _scopeByName(String name) {
    for (final s in InjectionScope.values) {
      if (s.name == name) return s;
    }
    return null;
  }

  PromptDef def(PromptId id) => PromptRegistry.prompts[id]!;

  /// Effective base text (user override or shipped default).
  String promptText(PromptId id) =>
      _promptOverrides[id]?.text ?? def(id).defaultText;

  bool isPromptTextCustomized(PromptId id) {
    final t = _promptOverrides[id]?.text;
    return t != null && t != def(id).defaultText;
  }

  Future<void> setPromptText(PromptId id, String text) async {
    final entry = _promptOverrides.putIfAbsent(id, _PromptOverrideEntry.new);
    if (text == def(id).defaultText) {
      entry.text = null;
    } else {
      entry.text = text;
    }
    if (entry.text == null && entry.injections == null) {
      _promptOverrides.remove(id);
    }
    await _save();
  }

  /// Effective attached injection ids for [id] (override list or shipped default).
  List<String> promptInjectionIds(PromptId id) {
    final stored = _promptOverrides[id]?.injections;
    if (stored != null) return List.unmodifiable(stored);
    return List.unmodifiable(def(id).defaultInjections);
  }

  bool isPromptInjectionsCustomized(PromptId id) {
    final stored = _promptOverrides[id]?.injections;
    if (stored == null) return false;
    return !listEquals(stored, def(id).defaultInjections);
  }

  Future<void> setPromptInjectionIds(PromptId id, List<String> ids) async {
    final dedup = <String>[];
    for (final x in ids) {
      if (!dedup.contains(x)) dedup.add(x);
    }
    final entry = _promptOverrides.putIfAbsent(id, _PromptOverrideEntry.new);
    if (listEquals(dedup, def(id).defaultInjections)) {
      entry.injections = null;
    } else {
      entry.injections = List.of(dedup);
    }
    if (entry.text == null && entry.injections == null) {
      _promptOverrides.remove(id);
    }
    await _save();
  }

  Future<void> addInjectionToPrompt(PromptId id, String injectionId) async {
    final ids = List<String>.from(promptInjectionIds(id));
    if (!ids.contains(injectionId)) ids.add(injectionId);
    await setPromptInjectionIds(id, ids);
  }

  Future<void> removeInjectionFromPrompt(PromptId id, String injectionId) async {
    final ids = List<String>.from(promptInjectionIds(id))
      ..remove(injectionId);
    await setPromptInjectionIds(id, ids);
  }

  /// Restores shipped base text and shipped injection attachment list.
  Future<void> resetPrompt(PromptId id) async {
    _promptOverrides.remove(id);
    await _save();
  }

  /// All injections: built-ins (effective text) + custom injections.
  List<PromptInjection> get allInjections {
    final out = <PromptInjection>[];
    for (final inj in PromptRegistry.injections.values) {
      final override = _injectionTextOverrides[inj.id];
      out.add(override == null ? inj : inj.copyWith(text: override));
    }
    for (final c in _customInjections) {
      out.add(c.model);
    }
    return out;
  }

  PromptInjection? injectionById(String id) {
    final builtIn = PromptRegistry.injections[id];
    if (builtIn != null) {
      final override = _injectionTextOverrides[id];
      return override == null ? builtIn : builtIn.copyWith(text: override);
    }
    for (final c in _customInjections) {
      if (c.id == id) return c.model;
    }
    return null;
  }

  String injectionText(String id) => injectionById(id)?.text ?? '';

  bool isInjectionTextCustomized(String id) {
    final builtIn = PromptRegistry.injections[id];
    final override = _injectionTextOverrides[id];
    return builtIn != null && override != null && override != builtIn.text;
  }

  Future<void> setInjectionText(String id, String text) async {
    final builtIn = PromptRegistry.injections[id];
    if (builtIn != null) {
      if (text == builtIn.text) {
        _injectionTextOverrides.remove(id);
      } else {
        _injectionTextOverrides[id] = text;
      }
    } else {
      for (final c in _customInjections) {
        if (c.id == id) {
          c.text = text;
          break;
        }
      }
    }
    await _save();
  }

  /// Resets a built-in injection to its shipped default. Custom injections have
  /// no default to reset to (edit or delete them instead).
  Future<void> resetInjection(String id) async {
    if (!PromptRegistry.injections.containsKey(id)) return;
    _injectionTextOverrides.remove(id);
    await _save();
  }

  /// Applicable injections for [pair]: common + active target + active native.
  List<PromptInjection> injectionsForPair(LanguagePair pair) =>
      allInjections.where((i) => i.appliesTo(pair)).toList();

  /// Injections that can be offered when editing [pair]: same as above, grouped
  /// by built-in/custom when UI wants it.
  List<PromptInjection> attachableInjections(LanguagePair pair) {
    final list = injectionsForPair(pair);
    list.sort((a, b) {
      if (a.builtIn != b.builtIn) return a.builtIn ? -1 : 1;
      final sc = a.scope.index.compareTo(b.scope.index);
      if (sc != 0) return sc;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  Future<PromptInjection> createCustomInjection({
    required String name,
    required String text,
    required InjectionScope scope,
    String? language,
  }) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    String id;
    do {
      id = 'custom_${now}_${_customSeq++}';
    } while (injectionById(id) != null);
    final entry = _CustomInjectionEntry(
      id: id,
      name: name.trim(),
      text: text,
      scope: scope,
      language: scope == InjectionScope.common ? null : language,
    );
    _customInjections.add(entry);
    await _save();
    return entry.model;
  }

  Future<void> updateCustomInjection({
    required String id,
    required String name,
    required String text,
    required InjectionScope scope,
    String? language,
  }) async {
    for (final c in _customInjections) {
      if (c.id != id) continue;
      c.name = name.trim();
      c.text = text;
      c.scope = scope;
      c.language = scope == InjectionScope.common ? null : language;
      await _save();
      return;
    }
  }

  /// Deletes a user-created injection. Built-ins cannot be deleted. Any prompt
  /// that still lists the id simply skips it during composition (no injection).
  Future<void> deleteCustomInjection(String id) async {
    _customInjections.removeWhere((c) => c.id == id);
    await _save();
  }

  /// Composes the effective system prompt for [id] on [pair].
  ///
  /// Attached injections are appended in order, skipping deleted/unknown ids
  /// and injections whose scope does not match [pair]. Placeholders
  /// `{target}` / `{native}` / `{level_text}` / `{personality_text}` are
  /// substituted; call-time slots (`{msg}`, `{phrase}`, etc.) are filled later
  /// by the caller so user text containing braces stays verbatim.
  String compose(
    PromptId id, {
    required LanguagePair pair,
    String levelText = '',
    String personalityText = '',
  }) {
    final parts = <String>[promptText(id).trim()];
    for (final injId in promptInjectionIds(id)) {
      final inj = injectionById(injId);
      if (inj == null) continue; // deleted custom injection → no-op
      if (!inj.appliesTo(pair)) continue;
      var txt = inj.text.trim();
      if (injId == 'level') {
        if (levelText.trim().isEmpty) continue;
        txt = txt.replaceAll('{level_text}', levelText.trim());
      } else if (injId == 'personality') {
        if (personalityText.trim().isEmpty) continue;
        txt = txt.replaceAll('{personality_text}', personalityText.trim());
      }
      if (txt.isEmpty) continue;
      parts.add(txt);
    }
    var out = parts.where((p) => p.isNotEmpty).join('\n\n');
    out = out
        .replaceAll('{target}', LanguagePair.nameOf(pair.target))
        .replaceAll('{native}', LanguagePair.nameOf(pair.native_))
        .replaceAll('{level_text}', levelText.trim())
        .replaceAll('{personality_text}', personalityText.trim());
    return out;
  }

  /// Resets every prompt/injection override, restores every shipped injection
  /// attachment list, and removes all custom injections — exactly the state of
  /// a fresh install.
  Future<void> resetAll() async {
    _promptOverrides.clear();
    _injectionTextOverrides.clear();
    _customInjections.clear();
    try {
      final f = File(_filePath);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {
      // Deleting is best-effort; the in-memory defaults are already restored.
    }
    notifyListeners();
  }
}
