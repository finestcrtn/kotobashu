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
  customDrillTranslate,
  customDrillTokenize,
  customDrillWrongNative,
  customDrillWrongTarget,
  customDrillWrongWordMeanings,
  customDrillWrongWords,
  customDrillGrammarIntro,
  customDrillGrammarRules,
  customDrillGrammarExamples,
  customDrillGrammarSentences,
  customDrillGrammarWrong,
  customDrillLevelBeginner,
  customDrillLevelNormal,
  customDrillLevelIntermediate,
  customDrillLevelAdvanced,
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
const String _kCdConjRules = '- Write the conjugated form in kana and kanji only, never romaji.\n- Use a common polite form a beginner can use in conversation.';
const String _kCdCourse = 'You are designing a sequential {target} course for a learner who speaks {native}.\nCourse topic: "{topic}" ({level} level).\nSuggest {count} distinct lesson subtopics that belong in this course, ordered from concrete basics to richer conversation situations.\nRules:\n- Each subtopic is a short NOUN PHRASE in {native} (1-4 words) naming an area of the topic, such as people, places, objects, activities or situations.\n- Never write full sentences, commands or opinions like "I like...", "Watch...", "Good story".\n- Cover different aspects of "{topic}", not four near-identical examples; never use "{topic}" itself or generic filler like "Introduction" or "Review".\nOutput ONLY a JSON array of {count} strings.\nNo numbering, no extra text, no markdown fences.';

const String _kCdGrammarIntro =
    'You are a patient {target} grammar teacher helping a learner who speaks {native}.\n'
    'Explain how "{topic}" works in {target}, using {native} for the explanation and short {target} phrases for the forms.\n'
    'Write {count} short plain paragraphs — no headings, no markdown, no bullet lists, no quotes.\n'
    'Be concrete and accurate: say what the grammar means, when it is used, and how it is formed.\n'
    'Write the explanation in {native} only; use {target} only for short quoted forms, never for full sentences and never for explanation text.\n'
    'Double-check every form you mention; state only forms you are certain of and never guess an ending.\n'
    'Keep the whole explanation under 100 words. Do not write example sentences; examples come separately.';

const String _kCdGrammarRules =
    'List exactly {count} key rules or patterns for "{topic}" in {target} for a {native}-speaking learner.\n'
    'Write one rule per line in plain text — no numbering, no markdown, no quotes.\n'
    'Each line must be: <short {target} pattern or form> - <brief {native} explanation of when or why to use it>.\n'
    'Write the explanation after the dash in {native} only — never in {target} and never in a third language.\n'
    'Keep each line under 20 words. Make every rule distinct and accurate. Do not write example sentences.';

const String _kCdGrammarExamples =
    'Write exactly {count} short, clear example sentences in {target} that correctly use "{topic}".\n'
    'Use everyday vocabulary and natural contexts. Every sentence must use the exact grammar point "{topic}" itself, not a merely related or similar construction, and be under 12 words.\n'
    'One sentence per line — no numbering, no quotes, no translations, no explanations.\n'
    'Make the examples different from each other, going from simple to natural.';

const String _kCdGrammarSentences =
    'Write exactly {count} natural {target} sentences that use "{topic}" correctly in everyday situations, for a {native}-speaking learner.\n'
    'Use varied everyday vocabulary — any words you like — and different situations; never write about grammar, lists or studying.\n'
    'Every sentence must use the exact grammar point "{topic}" itself — not a related or similar structure — and be complete, natural and under 14 words.\n'
    'One sentence per line — no numbering, no quotes, no translations, no explanations.\n'
    '{avoid_block}';

const String _kCdGrammarWrong =
    'You write minimal-pair grammar mistakes for a {native}-speaking learner of {target} practising "{topic}".\n'
    'The user message lists numbered correct {target} sentences.\n'
    'For EVERY numbered item, write exactly {count} different WRONG versions of that sentence:\n'
    '- change ONLY the part that uses "{topic}": the wrong verb form, ending, particle, auxiliary, agreement or word order\n'
    '- keep every other word, the vocabulary and the intended meaning intact\n'
    '- each wrong version must be clearly ungrammatical in {target}, never a natural alternative or a synonym swap\n'
    '- never copy the correct sentence, never write {native}, never write romaji or transliteration\n'
    'Output one line per wrong version using the item number, like this:\n'
    '1: wrong sentence\n'
    '1: another wrong sentence\n'
    'No extra text, no quotes.';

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

  static const String customDrillLevelBeginnerBase =
      'LEVEL: BEGINNER (absolute beginner, CEFR A1) for a {native}-speaking learner of {target}.\n'
      'Follow these rules strictly.\n'
      '- Vocabulary: use only very common everyday words (people, family, home, food, water, book, day, good, bad, big, small, new, old, like, want, have, go, come, eat, drink, see, read, speak, live, be) and the simplest concrete words for the topic. Never use slang, idioms, rare or abstract words.\n'
      '- For vocabulary lists: output dictionary/citation forms only — verbs in the infinitive/dictionary form with no subject pronoun, nouns in the basic singular form. Never copy a conjugated or inflected form from a sentence.\n'
      '- Sentences: very short, about 3-6 words, ONE idea, exactly ONE verb (or "to be"), simple present tense only. Use only these basic patterns: A is B, A has B, A does B, A is in/at/on B, or a simple question.\n'
      '- Never combine two verbs: no "like to travel", "want to go", "can see", no infinitive or gerund after another verb. No past, future, perfect, passive, conditional or relative clauses.\n'
      '- Every line must be complete, natural and sensible in the real world; never write a fragment or omit a needed object. After see, read, eat, drink, like or have, include the thing (I see a cat, I read a book).\n'
      '- Dialogue: very short 3-6 word lines using only the same basic patterns, one verb per line. Every line is complete and directly answers or reacts to the previous line.\n'
      '- Story: very short 3-6 word lines with one verb each and simple present tense only. Tell one simple sequence of events with a simple feeling at the end. Use only complete, natural sentences.';
  static const String customDrillLevelNormalBase =
      'LEVEL: NORMAL (false beginner, CEFR A2) for a {native}-speaking learner of {target}.\n'
      '- Vocabulary: common everyday words plus simple topic words a learner meets early on. Prefer concrete words and simple actions. Avoid rare, formal, literary, technical words, slang and idioms. For vocabulary lists use dictionary/citation forms only.\n'
      '- Sentences: short, natural everyday sentences of about 6-10 words. Mostly one main verb per sentence; simple clauses are fine, but no long complex sentences or rare grammar. Use simple present, past and future forms naturally with everyday casual wording. Make the set varied: a detail, a question, an opinion or suggestion, and a reaction.\n'
      '- Dialogue: short natural lines of about 5-10 words with direct reactions and questions; simple everyday grammar and common casual forms. No long complex lines or idioms.\n'
      '- Story: a connected simple mini-story with a clear time or place, one simple event and a simple feeling or result. Short simple sentences, simple past or present, basic connectors (and, but, then, because).';
  static const String customDrillLevelIntermediateBase =
      'LEVEL: INTERMEDIATE (CEFR B1-B2) for a {native}-speaking learner of {target}.\n'
      '- Vocabulary: broader everyday vocabulary, common collocations, useful topic-specific words and a few natural expressions. Avoid rare, academic or archaic words. For vocabulary lists use dictionary/citation forms only.\n'
      '- Sentences: natural sentences of about 8-15 words, mixing simple and connected sentences. At least half join two ideas with a common connector (because, so, but, when, if, after, although, that/which/who/where) or a natural relative clause. Vary tenses and structures naturally (present, past, future, present perfect or equivalent, modals like can/should/might) and keep the grammar correct and practical. Avoid repeating the same pattern; include a question, an opinion with a reason, and a reaction.\n'
      '- Dialogue: natural conversational lines of about 7-14 words that react to the previous line with a reason, opinion, detail or follow-up question. Use a few longer connected sentences; sound like real speech with natural connectors, not textbook lines. Do not copy or lightly rephrase the practice sentences; write a fresh conversation.\n'
      '- Story: a connected mini-story where each line is about 9-16 words, with a clear setting, a main event, a complication or detail, and a feeling or result. Use narrative past or present consistently and two or three connectors or subordinate clauses.';
  static const String customDrillLevelAdvancedBase =
      'LEVEL: ADVANCED (CEFR C1) for a {native}-speaking learner of {target}.\n'
      '- Vocabulary: rich, precise, idiomatic vocabulary and natural collocations, including nuanced topic-specific words a fluent speaker would really use. Choose natural words a fluent speaker actually says or writes; avoid obscure, archaic, flowery, poetic or overly dramatic words used just to sound advanced (e.g. avoid "utterly captivated my entire being", "profound introspection", "unparalleled personal discovery"). For vocabulary lists use dictionary/citation forms only.\n'
      '- Sentences: natural, fluent sentences of about 10-20 words with varied length. Use advanced but natural grammar: subordinate and relative clauses, conditionals, passive or impersonal structures, gerunds/participles, perfect/continuous and nuanced tense/aspect where natural, and varied connectors (although, unless, whereas, so that, despite). Avoid textbook stiffness and repeated openings; include shades of meaning (opinion, doubt, suggestion, contrast, cause/effect). Keep the wording clear, concrete and natural, not ornate, dramatic or essay-like; avoid stiff phrases like "one must".\n'
      '- Dialogue: natural idiomatic conversational lines of about 8-18 words. Make speakers react, disagree or build on each other, with follow-up questions, reasons, reservations and natural discourse markers or contractions. Mix short reactions with longer connected turns and sound like real fluent speech. Use real spoken style — contractions, short reactions, concrete details and natural idioms — not essay wording such as "one must", "it is essential to" or dramatic phrases. Do not copy or lightly rephrase the practice sentences; write a fresh conversation.\n'
      '- Story: a vivid, cohesive mini-story where each line is about 10-20 words. Use varied narrative structures, natural temporal/causal/purpose clauses, concrete sensory or emotional detail, and consistent narrative tenses. Keep it clear and natural, not melodramatic or overloaded with rare words. Make it flow like a real short story, not disjointed sentences.';
  static const String customDrillWordBase =
      'You choose {count} useful {target} vocabulary words for a {native}-speaking learner preparing to talk about "{topic}".\n'
      'Read the {target} lines in the user message. Pick words that actually appear in the lines. Use the dictionary/citation form of each word, not an inflected form copied from a line. Do not choose the topic word itself. Prefer single words or short phrases, never full sentences. Include a mix of parts of speech: 2-3 nouns, at least 1 verb and 1-2 adjectives/adverbs/expressions.\n'
      '{level_rules}\n'
      '{avoid_block}\n'
      'Write one entry per line as simple plain text — no JSON, no quotes, no markdown:\n'
      '{word_line_format}\n'
      'Every line MUST contain every field separated by " | ", and the last field MUST be one of: noun, verb, adjective, adverb, expression. Never omit the part of speech.\n'
      'The translation must be the real, accurate {native} meaning of that exact {target} word or phrase — never a reading, never a transliteration, never mixed with {target} words.\n'
      'No duplicates. Write only the lines, no numbering, no extra text.';
  static const String customDrillSentenceBase =
      'Write {count} natural, useful {target} practice sentences about "{topic}" for a {native}-speaking learner.\n'
      '{level_rules}\n'
      '{words_block}\n'
      '{context_block}\n'
      '{avoid_block}\n'
      'Output ONLY the {target} sentences, one per line, no numbering, no quotes, no translations, no extra text.';
  static const String customDrillDialogueBase =
      'Write one connected {count}-line {target} dialogue between two friends about "{topic}" for a {native}-speaking learner. Start with A and alternate A and B. Every line must react to or answer the previous line; use no placeholder names.\n'
      '{level_rules}\n'
      '{words_block}\n'
      '{avoid_block}\n'
      '{tool_rules}\n'
      'Output exactly {count} lines in this format:\n'
      'A: ...\n'
      'B: ...\n'
      'No translations, no numbering, no extra text.';
  static const String customDrillStoryBase =
      'Write one connected {count}-sentence first-person {target} mini-story about "{topic}" for a {native}-speaking learner. Tell one experience from start to end; every line is a complete natural sentence with a subject and a verb.\n'
      '{level_rules}\n'
      '{words_block}\n'
      '{avoid_block}\n'
      '{tool_rules}\n'
      'Output ONLY the {target} sentences, one per line, no numbering, no quotes, no translations, no extra text.';
  static const String customDrillConjugationBase =
      'You are a {target} teacher helping a learner who speaks {native}.\n'
      'For each {target} verb below, give one common conjugated form a beginner would use in conversation, plus a short grammar label and meaning in {native}.\n'
      'Verbs: {words}\n'
      '{avoid_block}\n'
      'Output ONLY one entry per line in exactly this format:\n'
      'dictionary verb | conjugated form | grammar label in {native} | meaning in {native}\n'
      'The conjugated form must be different from the dictionary form. Write both forms in {target} script only, never a transliteration.\n'
      'No extra text, no numbering, no markdown fences, no JSON.';
  static const String customDrillTranslateBase =
      'You translate {target} lines into natural {native}. The lines come from a language lesson; translate each line accurately and naturally, keeping the exact meaning, tone, tense, person, number and negation. Preserve the exact verb meaning: do not substitute a different verb or add or remove an idea.\n'
      'The user message contains one {target} line per line. Output ONLY the {native} translations, one per line, in the same order. Prefer natural, idiomatic {native} phrasing rather than a word-for-word calque. Do not add line numbers, quotes, notes, or extra text.';
  static const String customDrillTokenizeBase =
      'Split each {target} line in the user message into word tokens separated by " / ".\n'
      'Rules:\n'
      '- Keep every particle (は, が, を, に, で, と, の, へ, や, も, か, ね, よ) as its own token.\n'
      '- Keep punctuation (。 , 、 ？ ！) as its own token.\n'
      '- Keep each word or verb form together as one token; do not change, add, or remove any word.\n'
      '- Never add a speaker label to a line that does not already have one.\n'
      '- Output ONLY the tokenized lines, same number and order as input.\n'
      'Example:\n'
      'IN: 最近、新しい漫画を読み始めたんだ。\n'
      'OUT: 最近 / 、 / 新しい / 漫画 / を / 読み始めた / んだ / 。\n'
      'IN: すごく面白いキャラクターがたくさん出てくるよ。\n'
      'OUT: すごく / 面白い / キャラクター / が / たくさん / 出てくる / よ / 。';
  static const String customDrillWrongNativeBase =
      'You write plausible wrong translations for a {native}-speaking learner of {target}.\n'
      'The user message lists numbered {target} sentences. Each line has a {target} sentence, then " ||| ", then its correct {native} meaning.\n'
      'For EVERY numbered item, write exactly 2 different wrong {native} answers that are clearly wrong but plausible:\n'
      '- keep the same topic and similar length and grammar; do not write nonsense or unrelated things\n'
      '- change the meaning clearly: opposite/negated idea, different person, number, object, action, place, or tense\n'
      '- NEVER write a synonym, paraphrase, or a milder version that could still be accepted as correct\n'
      '- never copy the correct answer and never translate another item\n'
      '- write only in {native}, never use {target} words or script\n'
      'Output one answer per line using the item number, like this:\n'
      '1: wrong answer\n'
      '1: wrong answer\n'
      '2: wrong answer\n'
      'No extra text, no numbering other than the item number, no quotes.';
  static const String customDrillWrongTargetBase =
      'You write plausible wrong {target} choices for a {native}-speaking learner.\n'
      'The user message lists numbered {target} sentences. Each line has a correct {target} sentence, then " ||| ", then its {native} meaning.\n'
      'For EVERY numbered item, write exactly 2 different wrong {target} sentences that are clearly wrong but plausible:\n'
      '- change the meaning or make a real grammar mistake: different person, object, action, place, tense, negation, wrong word order, or wrong particle/form\n'
      '- keep the topic and length similar, but the wrong sentence must NOT mean the same thing\n'
      '- NEVER write a valid paraphrase, synonym swap, another natural sentence with the same meaning, or just a different ending/particle that still sounds natural\n'
      '- if a native speaker could say the wrong line for the same meaning, it is not wrong enough: change an object, action, person, place, tense or negation instead\n'
      '- never copy the correct line, never write {native} text, never write romaji or transliteration\n'
      '- write only in natural {target} script\n'
      'Output one line per answer using the item number, like this:\n'
      '1: wrong line\n'
      '1: wrong line\n'
      '2: wrong line\n'
      'No extra text, no quotes.';
  static const String customDrillWrongWordMeaningsBase =
      'You write wrong answer choices for a {native}-speaking learner of {target} vocabulary.\n'
      'The user message lists numbered {target} words. Each line is the word, " ||| ", its correct {native} meaning, and its part of speech.\n'
      'For EVERY numbered item, write exactly 2 other {native} meanings that are clearly WRONG for this word:\n'
      '- use real, common {native} words from the same topic and the same part of speech\n'
      '- the meaning must be clearly different from the correct meaning; opposites or different objects/actions are best\n'
      '- NEVER use a synonym, near-synonym, paraphrase, related form, or any word that shares even one dictionary sense with the correct meaning\n'
      '- never copy the correct meaning and write only in {native}, never {target} words or script\n'
      'Output one answer per line using the item number, like this:\n'
      '1: wrong meaning\n'
      '1: wrong meaning\n'
      '2: wrong meaning\n'
      'No extra text, no quotes.';
  static const String customDrillWrongWordsBase =
      'You write wrong answer choices for a {native}-speaking learner of {target} vocabulary.\n'
      'The user message lists numbered {target} words. Each line is the word, " ||| ", its {native} meaning, and its part of speech.\n'
      'For EVERY numbered item, write exactly 2 other real {target} words that are clearly WRONG for this meaning:\n'
      '- use the same part of speech and a similar topic (noun for noun, verb for verb, adjective for adjective)\n'
      '- the word must have a clearly different or opposite meaning from the given word; opposites or different objects/actions are best\n'
      '- NEVER use a synonym, near-synonym, paraphrase, inflection, or any word that shares even one dictionary sense with the given word\n'
      '- write a single word or very short phrase, in natural {target} script only, never {native} and never romaji\n'
      'Output one line per answer using the item number, like this:\n'
      '1: wrong word\n'
      '1: wrong word\n'
      '2: wrong word\n'
      'No extra text, no quotes.';
  static const String customDrillCourseBase = _kCdCourse;
  static const String customDrillGrammarIntroBase = _kCdGrammarIntro;
  static const String customDrillGrammarRulesBase = _kCdGrammarRules;
  static const String customDrillGrammarExamplesBase = _kCdGrammarExamples;
  static const String customDrillGrammarSentencesBase = _kCdGrammarSentences;
  static const String customDrillGrammarWrongBase = _kCdGrammarWrong;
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
      description: 'Picks vocabulary from the generated lesson lines.',
      category: PromptCategory.customDrill,
      defaultText: customDrillWordBase,
      defaultInjections: ['ja_cd_word_rules'],
    ),
    PromptId.customDrillSentence: PromptDef(
      id: PromptId.customDrillSentence,
      title: 'CustomDrill sentences',
      description: 'Writes natural target-language sentences for a topic.',
      category: PromptCategory.customDrill,
      defaultText: customDrillSentenceBase,
      defaultInjections: [],
    ),
    PromptId.customDrillDialogue: PromptDef(
      id: PromptId.customDrillDialogue,
      title: 'CustomDrill dialogue',
      description: 'Writes a natural connected dialogue for a topic.',
      category: PromptCategory.customDrill,
      defaultText: customDrillDialogueBase,
      defaultInjections: [],
    ),
    PromptId.customDrillStory: PromptDef(
      id: PromptId.customDrillStory,
      title: 'CustomDrill story',
      description: 'Writes a natural short mini-story for a topic.',
      category: PromptCategory.customDrill,
      defaultText: customDrillStoryBase,
      defaultInjections: [],
    ),
    PromptId.customDrillConjugation: PromptDef(
      id: PromptId.customDrillConjugation,
      title: 'CustomDrill conjugation',
      description: 'Generates conjugated verb forms.',
      category: PromptCategory.customDrill,
      defaultText: customDrillConjugationBase,
      defaultInjections: ['ja_cd_conj_rules'],
    ),
    PromptId.customDrillCourse: PromptDef(
      id: PromptId.customDrillCourse,
      title: 'CustomDrill course outline',
      description: 'Generates a multi-lesson course outline.',
      category: PromptCategory.customDrill,
      defaultText: customDrillCourseBase,
      defaultInjections: [],
    ),
    PromptId.customDrillTranslate: PromptDef(
      id: PromptId.customDrillTranslate,
      title: 'CustomDrill translation',
      description: 'Translates generated lesson lines into the native language.',
      category: PromptCategory.customDrill,
      defaultText: customDrillTranslateBase,
      defaultInjections: [],
    ),
    PromptId.customDrillTokenize: PromptDef(
      id: PromptId.customDrillTokenize,
      title: 'CustomDrill word tokens',
      description: 'Splits Japanese lesson lines into word tokens.',
      category: PromptCategory.customDrill,
      defaultText: customDrillTokenizeBase,
      defaultInjections: [],
    ),
    PromptId.customDrillWrongNative:
        PromptDef(
          id: PromptId.customDrillWrongNative,
          title: 'CustomDrill wrong meanings',
          description: 'Writes plausible wrong native answers for smarter choices.',
          category: PromptCategory.customDrill,
          defaultText: customDrillWrongNativeBase,
          defaultInjections: [],
        ),
    PromptId.customDrillWrongTarget:
        PromptDef(
          id: PromptId.customDrillWrongTarget,
          title: 'CustomDrill wrong target lines',
          description: 'Writes plausible wrong target sentences.',
          category: PromptCategory.customDrill,
          defaultText: customDrillWrongTargetBase,
          defaultInjections: [],
        ),
    PromptId.customDrillWrongWordMeanings:
        PromptDef(
          id: PromptId.customDrillWrongWordMeanings,
          title: 'CustomDrill wrong word meanings',
          description: 'Writes plausible wrong native meanings for vocabulary choices.',
          category: PromptCategory.customDrill,
          defaultText: customDrillWrongWordMeaningsBase,
          defaultInjections: [],
        ),
    PromptId.customDrillWrongWords:
        PromptDef(
          id: PromptId.customDrillWrongWords,
          title: 'CustomDrill wrong target words',
          description: 'Writes plausible wrong target words for vocabulary choices.',
          category: PromptCategory.customDrill,
          defaultText: customDrillWrongWordsBase,
          defaultInjections: [],
        ),
    PromptId.customDrillGrammarIntro: PromptDef(
      id: PromptId.customDrillGrammarIntro,
      title: 'CustomDrill grammar introduction',
      description: 'Explains how a grammar topic works in the target language.',
      category: PromptCategory.customDrill,
      defaultText: customDrillGrammarIntroBase,
      defaultInjections: ['grammar_coach', 'ja_cd_grammar_rules'],
    ),
    PromptId.customDrillGrammarRules: PromptDef(
      id: PromptId.customDrillGrammarRules,
      title: 'CustomDrill grammar key rules',
      description: 'Lists short, clear grammar patterns for the intro page.',
      category: PromptCategory.customDrill,
      defaultText: customDrillGrammarRulesBase,
      defaultInjections: ['grammar_coach', 'ja_cd_grammar_rules'],
    ),
    PromptId.customDrillGrammarExamples: PromptDef(
      id: PromptId.customDrillGrammarExamples,
      title: 'CustomDrill grammar examples',
      description: 'Writes clear example sentences for the grammar intro page.',
      category: PromptCategory.customDrill,
      defaultText: customDrillGrammarExamplesBase,
      defaultInjections: ['grammar_coach', 'ja_cd_grammar_rules'],
    ),
    PromptId.customDrillGrammarSentences: PromptDef(
      id: PromptId.customDrillGrammarSentences,
      title: 'CustomDrill grammar practice sentences',
      description: 'Writes natural sentences using the chosen grammar topic.',
      category: PromptCategory.customDrill,
      defaultText: customDrillGrammarSentencesBase,
      defaultInjections: ['grammar_coach', 'ja_cd_grammar_rules'],
    ),
    PromptId.customDrillGrammarWrong: PromptDef(
      id: PromptId.customDrillGrammarWrong,
      title: 'CustomDrill grammar wrong forms',
      description: 'Creates minimal-pair ungrammatical variants for grammar tasks.',
      category: PromptCategory.customDrill,
      defaultText: customDrillGrammarWrongBase,
      defaultInjections: ['grammar_coach', 'ja_cd_grammar_rules'],
    ),
    PromptId.customDrillLevelBeginner: PromptDef(
      id: PromptId.customDrillLevelBeginner,
      title: 'CustomDrill level — Beginner',
      description: 'Level rules injected into lesson content for absolute beginners.',
      category: PromptCategory.customDrill,
      defaultText: customDrillLevelBeginnerBase,
      defaultInjections: [
        'ja_cd_level_rules',
        'ja_cd_beginner_rules',
        'ru_cd_beginner_rules',
        'en_cd_beginner_rules',
      ],
    ),
    PromptId.customDrillLevelNormal: PromptDef(
      id: PromptId.customDrillLevelNormal,
      title: 'CustomDrill level — Normal',
      description: 'Level rules injected into lesson content for normal learners.',
      category: PromptCategory.customDrill,
      defaultText: customDrillLevelNormalBase,
      defaultInjections: ['ja_cd_level_rules', 'ru_cd_word_rules'],
    ),
    PromptId.customDrillLevelIntermediate: PromptDef(
      id: PromptId.customDrillLevelIntermediate,
      title: 'CustomDrill level — Intermediate',
      description: 'Level rules injected into lesson content for intermediate learners.',
      category: PromptCategory.customDrill,
      defaultText: customDrillLevelIntermediateBase,
      defaultInjections: ['ja_cd_level_rules', 'ru_cd_word_rules'],
    ),
    PromptId.customDrillLevelAdvanced: PromptDef(
      id: PromptId.customDrillLevelAdvanced,
      title: 'CustomDrill level — Advanced',
      description: 'Level rules injected into lesson content for advanced learners.',
      category: PromptCategory.customDrill,
      defaultText: customDrillLevelAdvancedBase,
      defaultInjections: ['ja_cd_level_rules', 'ru_cd_word_rules'],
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
      description: 'Kana/kanji word, hiragana reading, four fields.',
      text:
          'For Japanese: write the word in kana and kanji only, never romaji. Write the reading in hiragana only, never romaji. Put the four fields on every line, separated by " | ". Never omit the part of speech.\n'
          'Example: 面白い | おもしろい | interesting | adjective\n'
          'Example verb: 見つける | みつける | to find | verb',
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_cd_level_rules': PromptInjection(
      id: 'ja_cd_level_rules',
      name: 'Japanese — CustomDrill level content rules',
      description: 'Script, natural collocations, correct verb forms and no spaces for Japanese.',
      text:
          'For Japanese:\n'
          '- Write natural Japanese in kana and kanji only, never romaji, never English words.\n'
          '- Never put spaces between Japanese words or particles.\n'
          '- Use correct, natural verb-object and topic collocations: 本やマンガを読む (not 見る), 映画やテレビを見る, ご飯を食べる, 水を飲む, 学校に行く, 家にいる, 公園に行く.\n'
          '- Check every verb form carefully: 読む→読みます, 見る→見ます, 食べる→食べます, 行く→行きます, する→します, 来る→来ます. Never write a wrong form like 読まます.\n'
          '- Use particles は, が, を, に, で, と, の correctly, and finish sentences with 。 or ？. Say 家にいます / 公園にいます (existence uses に, never 家でいます).\n'
          '- When the level rules ask for simple present tense only, use consistent です/ます forms and end every sentence with です/ます or ですか/ますか. Never end a beginner sentence with a plain dictionary form like 読む, 見る or 行く. For other levels use natural casual or polite Japanese that fits the level.',
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ja_cd_beginner_rules': PromptInjection(
      id: 'ja_cd_beginner_rules',
      name: 'Japanese — CustomDrill beginner rules',
      description: 'Very simple polite Japanese for absolute beginners.',
      text:
          'For Japanese beginners:\n'
          '- Use short polite です/ます sentences: マンガはいいです。 マンガを読みます。 本が好きです。 これは本です。\n'
          '- Simple questions: マンガは好きですか。 本を読みますか。 これは何ですか。\n'
          '- Never use advanced potential/causative/passive forms (not 読めます); use 読む/読みます.\n'
          '- Use natural collocations: 本やマンガを読む, 映画やテレビを見る, 水を飲む, ご飯を食べる.\n'
          '- In a simple dialogue, ask one simple question, answer it directly, then react or ask one simple follow-up. Do not repeat the same question. Use a comma after はい/いいえ: はい、〜です。',
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'ru_cd_word_rules': PromptInjection(
      id: 'ru_cd_word_rules',
      name: 'Russian — CustomDrill dictionary forms',
      description: 'Dictionary forms in vocabulary and natural cases/collocations for Russian.',
      text:
          'For Russian vocabulary and content:\n'
          '- In vocabulary lists always use dictionary/citation forms: verbs in the infinitive, nouns in nominative singular, adjectives in masculine nominative singular (открытый, терпеливый, весёлый, непринуждённый). Never list case forms like открытым, терпеливым, непринужденным or conjugated verbs like люблю, хочет.\n'
          '- In sentences keep cases and agreement correct and natural; use natural collocations (читать книгу, смотреть фильм, слушать музыку, говорить по-русски).',
      scope: InjectionScope.targetLanguage,
      language: 'ru',
    ),
    'ru_cd_beginner_rules': PromptInjection(
      id: 'ru_cd_beginner_rules',
      name: 'Russian — CustomDrill beginner rules',
      description: 'Very simple Russian forms and correct cases for absolute beginners.',
      text:
          'For Russian beginners:\n'
          '- For vocabulary, use dictionary forms only: verbs in infinitive (любить, хотеть, читать, идти, пить), nouns in nominative singular (девушка, друг, город, кофе). Never list conjugated forms like люблю, любишь, хочет or case forms like девушку, человека.\n'
          '- Write short complete sentences with one present-tense verb. Patterns are like: Я люблю музыку. Он хороший друг. Мы идём в парк. Use these only as grammar patterns, not as lines to copy: write new sentences about the topic and output only the requested number of lines.\n'
          '- Keep cases correct. Prefer simple forms without adjectives when unsure of endings. After любить or видеть use the correct object: Я люблю тебя. Я вижу девушку. Never leave a verb without its object (not "Я люблю." or "Я хочу встретить.").\n'
      '- Use natural verb-object pairs: читать книгу/журнал (never "смотреть книгу"), смотреть фильм, слушать музыку, пить воду/кофе, есть хлеб, идти в парк/кафе, говорить по-русски.\n'
          '- Ask simple natural questions: Ты любишь кофе? Где ты? Что это? Avoid two-verb phrases like "хочешь встречаться" or "хочешь пойти" in beginner lines; use one-verb questions like "Ты любишь...?" or simple statements.',
      scope: InjectionScope.targetLanguage,
      language: 'ru',
    ),
    'en_cd_beginner_rules': PromptInjection(
      id: 'en_cd_beginner_rules',
      name: 'English — CustomDrill beginner rules',
      description: 'Very simple correct English for absolute beginners.',
      text:
          'For English beginners:\n'
          '- Use standard simple English. Each sentence has one main verb (a helping do/does/is/are in a question is fine) and 3-6 words.\n'
          '- Never combine two verbs: no "I like to go", "I want to see", "I like to travel". Say "I go", "I see a city", "I travel", "I like the city".\n'
          '- Questions need do/does/is/are: Do you like coffee? Does she like music? Is this a book? Never write "You like travel?".\n'
          '- Always use a/an/the with singular nouns: a book, a big city, the city, the park. Never write "I like big city" or "We see new place". Use "I like the city/books/food" rather than "I like travel".\n'
          '- Complete natural sentences only: after see/like/read/have include the object. Use simple present -s for he/she/it (He likes, She goes). Examples are patterns only: write new topic sentences and output only the requested number of lines.',
      scope: InjectionScope.targetLanguage,
      language: 'en',
    ),
    'ja_cd_conj_rules': PromptInjection(
      id: 'ja_cd_conj_rules',
      name: 'Japanese — CustomDrill conjugation rules',
      description: 'Kana/kanji only, common polite form.',
      text: _kCdConjRules,
      scope: InjectionScope.targetLanguage,
      language: 'ja',
    ),
    'grammar_coach': PromptInjection(
      id: 'grammar_coach',
      name: 'Grammar — teaching style',
      description: 'Accurate, clear and learner-friendly grammar explanations for every pair.',
      text:
          'Grammar mode rules:\n'
          '- Teach the grammar point accurately and concretely; never invent forms or rules that do not exist in {target}.\n'
          '- Keep explanations in {native} short, direct and learner-friendly; avoid heavy linguistic jargon.\n'
          '- Show every {target} form in normal {target} script only, never a transliteration.\n'
          '- Keep every example natural, complete and truly illustrative of the topic.',
      scope: InjectionScope.common,
    ),
    'ja_cd_grammar_rules': PromptInjection(
      id: 'ja_cd_grammar_rules',
      name: 'Japanese — CustomDrill grammar rules',
      description: 'Kana/kanji only, no spaces, minimal-pair grammar mistakes.',
      text:
          'For Japanese grammar:\n'
          '- Write Japanese in kana and kanji only, never romaji, and never put spaces between Japanese words or particles.\n'
          '- Use correct, natural forms and particles; end polite sentences with です/ます or ですか/ますか and plain sentences with a natural plain ending.\n'
          '- In wrong variants, break ONLY the targeted grammar point (for example 読めます vs 読みます, を vs が, ている vs た), never the vocabulary or politeness level of the rest of the sentence.',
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

/// Optional tool-specific guidance for dialogue/story prompts. Kept out of
/// the shared level block so sentence generation never mimics dialogue
/// examples (small models tend to copy the last example lines).
String customDrillDialoguePatternFor(Object? level) {
  final value = level is String ? level.trim().toLowerCase() : '';
  if (value != 'beginner' && value != 'beginner level') return '';
  return 'Simple dialogue pattern (translate naturally into {target} and adapt to one concrete thing from the topic):\n'
      '- Line 1 (A): a simple yes/no question, e.g. "Do you like coffee?" or "Is the book good?"\n'
      '- Line 2 (B): a direct answer starting with yes or no plus one simple fact, e.g. "Yes, I like coffee."\n'
      '- Line 3 (A): one simple reaction to B\'s answer, e.g. "That is good." or "Me too." or a simple follow-up question.\n'
      'Every line has exactly one verb and is complete, natural and connected to the line before it.';
}

String customDrillStoryPatternFor(Object? level) {
  final value = level is String ? level.trim().toLowerCase() : '';
  if (value != 'beginner' && value != 'beginner level') return '';
  return 'Simple story pattern (translate naturally into {target} and adapt nouns to the topic):\n'
      '- Line 1: a place or time with a simple fact, e.g. "I am at home." or "Today I go to the park."\n'
      '- Line 2: what happens or what I see, e.g. "I see a friend." or "I read a book."\n'
      '- Line 3: a simple feeling or result, e.g. "I am happy." or "It is good." or "I like it."\n'
      'Every line has exactly one verb and is a complete, natural sentence.';
}

/// Default level rules for the CustomDrill content tools. Accepts current ids
/// and old pre-rename ids/labels (old easy -> Normal).
String customDrillLevelRulesFor(Object? raw) {
  final value = raw is String ? raw.trim().toLowerCase() : '';
  switch (value) {
    case 'beginner':
    case 'beginner level':
      return PromptRegistry.customDrillLevelBeginnerBase;
    case 'easy':
    case 'normal':
    case 'normal level':
      return PromptRegistry.customDrillLevelNormalBase;
    case 'intermediate':
    case 'intermediate level':
      return PromptRegistry.customDrillLevelIntermediateBase;
    case 'advanced':
    case 'advanced level':
      return PromptRegistry.customDrillLevelAdvancedBase;
    default:
      return PromptRegistry.customDrillLevelNormalBase;
  }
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
