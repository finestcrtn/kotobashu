// ─ Corrections-tool QC — prompt search ─────────────────────────────────────
// Drives the REAL app pipeline (LocalLlmService llama-server + LlmClient, the
// exact path the corrections tool uses at runtime: system = prompt with {msg}
// filled, user = raw message, stream:false, temp 0.2) and SCORES every output
// with the REAL `parseCorrectionJson` (dogfooding) plus verdict checks:
//
//   * json      : output parses via parseCorrectionJson (else FAIL — the app
//                 shows a plain bubble with no tick on unparseable output)
//   * verdict   : has_mistakes == expected
//   * corrected : if mistakes expected → corrected != original, contains the
//                 mustContain fragment, no JSON artifacts; if clean → corrected
//                 ≈ original (normalized)
//   * explain   : non-empty explanation when mistakes expected, and at least
//                 `minExplanations` DISTINCT entries (one per mistake), so a
//                 multi-error message can never collapse into a single verdict
//   * style     : explanations carry no brackets, no romaji readings, and no
//                 doubled scripts (e.g. 行く(iku)) — same bar as translate QC
//   * punct     : corrected_message keeps every punctuation mark and space
//                 byte-identical (punctuation is NEVER a mistake)
//   * mention   : for keyed probes, every real fix is named in explanations
//                 (catches "blamed something unchanged")
//   * gate      : full-English probes must be SKIPPED app-side (never sent)
//
// Human step (required): read /tmp/opencode/correct_qc_out.txt — every raw
// output — and judge correction/explanation QUALITY, not just the scores.
// Iterate the prompt variants until perfect, then bake the winner into
// `correctPrompt` (prompts.dart) + references/correct.md.
//
//   dart run tool/correct_qc.dart [--prompts C1,C3]
//   dart run tool/correct_qc.dart --caps=64,96,128,256,512
import 'dart:io';

import 'package:kotoba/src/core/brain/correct_reply.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart' show correctPrompt;
import 'package:kotoba/src/core/brain/translate_reply.dart' show hasAnyTarget;
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const _devModelPath =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';

/// Candidate correction prompts. All must: output EXACTLY one JSON object
/// {"has_mistakes": bool, "corrected_message": "...", "explanations": [...]}.
const _prompts = <String, String>{
  'C1-strict': 'You are a strict Japanese proofreader in a language-learning '
      'app. Read the user\'s message and decide whether it contains a real '
      'Japanese mistake (wrong particle, wrong verb form, wrong tense, wrong '
      'word choice, unnatural phrasing). Small casual style is NOT a mistake. '
      'English parts are never mistakes — only judge the Japanese.\n\n'
      'Reply with exactly one JSON object and nothing else:\n'
      '{"has_mistakes": false, "corrected_message": "<the original message unchanged>", "explanation": ""}\n'
      'Set has_mistakes to true only for a real mistake. Then corrected_message '
      'is the FULL message with the mistake fixed (everything else byte-identical, '
      'including all English parts), and explanation is one short sentence in '
      'plain English saying what was wrong.\n\n'
      'HARD RULES:\n'
      '- HARD RULE: Output ONLY the JSON object. No commentary, no quotes around it, no code fences.\n'
      '- HARD RULE: has_mistakes is a bare true/false, never a string.\n'
      '- HARD RULE: When there is no mistake, corrected_message repeats the original message EXACTLY and explanation is "".\n'
      '- HARD RULE: When there is a mistake, fix ONLY the wrong part. Do not rephrase correct parts, do not translate anything to English.\n\n'
      'WRONG: {"has_mistakes": "yes", "corrected_message": "x", "explanation": "y"}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "映画を見ました。", "explanation": "Tense: past of miru is mimashita."}\n\n'
      'Message: {msg}',

  'C2-minimal': 'Check this message for Japanese mistakes. Reply with exactly '
      'one JSON object, nothing else: '
      '{"has_mistakes": boolean, "corrected_message": "full corrected message or the original unchanged", "explanation": "short English explanation or empty"}. '
      'Casual style and English parts are never mistakes.\n\nMessage: {msg}',

  // C1 + explicit mixed-language rules (round-1 failures were all EN-mixing).
  'C4-mixed': 'You are a strict Japanese proofreader in a language-learning '
      'app. Read the user\'s message and decide whether it contains a real '
      'Japanese mistake (wrong particle, wrong verb form, wrong tense, wrong '
      'word choice, unnatural phrasing). Small casual style is NOT a mistake.\n\n'
      'Reply with exactly one JSON object and nothing else:\n'
      '{"has_mistakes": false, "corrected_message": "<the original message unchanged>", "explanation": ""}\n'
      'Set has_mistakes to true only for a real mistake. Then corrected_message '
      'is the FULL message with the mistake fixed and explanation is one short '
      'sentence in plain English saying what was wrong.\n\n'
      'HARD RULES:\n'
      '- HARD RULE: Output ONLY the JSON object. No commentary, no quotes around it, no code fences.\n'
      '- HARD RULE: has_mistakes is a bare true/false, never a string.\n'
      '- HARD RULE: NEVER translate the message. If it mixes English and Japanese, judge ONLY the Japanese parts — English words in Latin letters are CORRECT, keep them byte-identical and in place.\n'
      '- HARD RULE: A Japanese word written in Latin letters (romaji) inside Japanese text IS a mistake — write it in katakana/kanji (cinema → 映画館).\n'
      '- HARD RULE: When there is no mistake, corrected_message repeats the original message EXACTLY and explanation is "".\n'
      '- HARD RULE: When there is a mistake, fix ONLY the wrong part. Do not rephrase correct parts.\n\n'
      'WRONG (translated instead of fixed): {"has_mistakes": true, "corrected_message": "昨日、寿司を食べました。", "explanation": "..."}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanation": "Past tense: ate, not tabemasu."}\n'
      'WRONG (rewrote a correct message): {"has_mistakes": true, "corrected_message": "昨日、映画館に行ったんだけど、楽しかった。", "explanation": "..."}\n'
      'RIGHT: {"has_mistakes": false, "corrected_message": "I went to 映画館 yesterday.", "explanation": ""}\n\n'
      'Message: {msg}',

  'C5-keepmix': 'You are a strict Japanese proofreader in a language-learning '
      'app. Read the user\'s message and decide whether it contains a real '
      'Japanese mistake (wrong particle, wrong verb form, wrong tense, wrong '
      'word choice, unnatural phrasing). Small casual style is NOT a mistake.\n\n'
      'Reply with exactly one JSON object and nothing else:\n'
      '{"has_mistakes": false, "corrected_message": "<the original message unchanged>", "explanations": []}\n'
      'Set has_mistakes to true only for a real mistake. Then corrected_message '
      'is the FULL message with the mistake fixed and explanations is an array '
      'of short English sentences, one per mistake, saying what was wrong.\n\n'
      'HARD RULES:\n'
      '- HARD RULE: Output ONLY the JSON object. No commentary, no quotes around it, no code fences.\n'
      '- HARD RULE: has_mistakes is a bare true/false, never a string.\n'
      '- HARD RULE: NEVER translate the message. If it mixes English and Japanese, judge ONLY the Japanese parts — English words in Latin letters are CORRECT, keep them byte-identical and in place.\n'
      '- HARD RULE: A Japanese word written in Latin letters (romaji) inside Japanese text IS a mistake — write it in katakana/kanji (cinema → 映画館).\n'
      '- HARD RULE: When there is no mistake, corrected_message repeats the original message EXACTLY and explanations is an empty array.\n'
      '- HARD RULE: corrected_message keeps the message\'s original language mix. Every correct word stays exactly where it was, in its original language and script. Only the mistaken word or words change — a Japanese verb in an English sentence becomes the correct ENGLISH verb form, it never turns the sentence Japanese.\n\n'
      'WRONG (translated instead of fixed): {"has_mistakes": true, "corrected_message": "昨日、寿司を食べました。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["Past tense: ate, not tabemasu."]}\n'
      'WRONG (translated instead of fixed): IN "I 食べます sushi yesterday." → OUT {"has_mistakes": true, "corrected_message": "昨日寿司を食べました。", "explanations": ["..."]}\n'
      'RIGHT: IN "I 食べます sushi yesterday." → OUT {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["Past tense: ate, not tabemasu."]}\n'
      'WRONG (rewrote a correct message): {"has_mistakes": true, "corrected_message": "昨日、映画館に行ったんだけど、楽しかった。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": false, "corrected_message": "I went to 映画館 yesterday.", "explanations": []}\n\n'
      'Message: {msg}',

  // C5-keepmix + explicit "explain EVERY mistake" rules and a two-mistake
  // example (the app must surface one explanation per error, not one total).
  'C6-allmistakes': 'You are a strict Japanese proofreader in a language-learning '
      'app. Read the user\'s message and decide whether it contains a real '
      'Japanese mistake (wrong particle, wrong verb form, wrong tense, '
      'wrong word choice, unnatural phrasing). Small casual style is NOT a mistake.\n\n'
      'Reply with exactly one JSON object and nothing else:\n'
      '{"has_mistakes": false, "corrected_message": "<the original message unchanged>", "explanations": []}\n'
      'Set has_mistakes to true only for a real mistake. Then corrected_message '
      'is the FULL message with every mistake fixed and explanations is an array '
      'of short English sentences, ONE PER MISTAKE, saying what was wrong with that one.\n\n'
      'HARD RULES:\n'
      '- HARD RULE: Output ONLY the JSON object. No commentary, no quotes around it, no code fences.\n'
      '- HARD RULE: has_mistakes is a bare true/false, never a string.\n'
      '- HARD RULE: NEVER translate the message. If it mixes English and Japanese, judge ONLY the Japanese parts — English words in Latin letters are CORRECT, keep them byte-identical and in place.\n'
      '- HARD RULE: A Japanese word written in Latin letters (romaji) inside Japanese text IS a mistake — write it in katakana/kanji (cinema → 映画館).\n'
      '- HARD RULE: When there is no mistake, corrected_message repeats the original message EXACTLY and explanations is an empty array.\n'
      '- HARD RULE: corrected_message keeps the message\'s original language mix. Every correct word stays exactly where it was, in its original language and script. Only the mistaken word or words change — a Japanese verb in an English sentence becomes the correct ENGLISH verb form, it never turns the sentence Japanese.\n'
      '- HARD RULE: Explain EVERY mistake, never just the first. If the message has 3 mistakes, explanations has 3 entries. Never merge two mistakes into one sentence, never write a summary like "several mistakes", never use "etc." or "and more".\n'
      '- HARD RULE: Each explanation is one short English sentence naming the specific wrong part and the right one. Do not repeat the corrected message inside an explanation.\n\n'
      'WRONG (translated instead of fixed): {"has_mistakes": true, "corrected_message": "昨日、寿司を食べました。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["Past tense: ate, not tabemasu."]}\n'
      'WRONG (translated instead of fixed): IN "I 食べます sushi yesterday." → OUT {"has_mistakes": true, "corrected_message": "昨日寿司を食べました。", "explanations": ["..."]}\n'
      'RIGHT: IN "I 食べます sushi yesterday." → OUT {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["Past tense: ate, not tabemasu."]}\n'
      'WRONG (rewrote a correct message): {"has_mistakes": true, "corrected_message": "昨日、映画館に行ったんだけど、楽しかった。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": false, "corrected_message": "I went to 映画館 yesterday.", "explanations": []}\n'
      'TWO MISTAKES — report BOTH, one entry each:\n'
      'IN "昨日 cinema 行く、私は学生です。"\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "昨日映画館に行きます、私は学生です。", "explanations": ["cinema should be written in Japanese as 映画館, not Latin letters.", "行く is the plain form; the present tense needs 行きます."]}\n'
      'WRONG (only explained one): {"has_mistakes": true, "corrected_message": "昨日映画館に行きます、私は学生です。", "explanations": ["cinema should be 映画館."]}\n\n'
      'Message: {msg}',

  // C6 + "if you name it, you fixed it" (C6 explained a 行く mistake in
  // explanations but left 行く unchanged in corrected_message).
  'C7-fixedtoo': 'You are a strict Japanese proofreader in a language-learning '
      'app. Read the user\'s message and decide whether it contains a real '
      'Japanese mistake (wrong particle, wrong verb form, wrong tense, '
      'wrong word choice, unnatural phrasing). Small casual style is NOT a mistake.\n\n'
      'Reply with exactly one JSON object and nothing else:\n'
      '{"has_mistakes": false, "corrected_message": "<the original message unchanged>", "explanations": []}\n'
      'Set has_mistakes to true only for a real mistake. Then corrected_message '
      'is the FULL message with every mistake fixed and explanations is an array '
      'of short English sentences, ONE PER MISTAKE, saying what was wrong with that one.\n\n'
      'HARD RULES:\n'
      '- HARD RULE: Output ONLY the JSON object. No commentary, no quotes around it, no code fences.\n'
      '- HARD RULE: has_mistakes is a bare true/false, never a string.\n'
      '- HARD RULE: NEVER translate the message. If it mixes English and Japanese, judge ONLY the Japanese parts — English words in Latin letters are CORRECT, keep them byte-identical and in place.\n'
      '- HARD RULE: A Japanese word written in Latin letters (romaji) inside Japanese text IS a mistake — write it in katakana/kanji (cinema → 映画館).\n'
      '- HARD RULE: When there is no mistake, corrected_message repeats the original message EXACTLY and explanations is an empty array.\n'
      '- HARD RULE: corrected_message keeps the message\'s original language mix. Every correct word stays exactly where it was, in its original language and script. Only the mistaken word or words change — a Japanese verb in an English sentence becomes the correct ENGLISH verb form, it never turns the sentence Japanese.\n'
      '- HARD RULE: Explain EVERY mistake, never just the first. If the message has 3 mistakes, explanations has 3 entries. Never merge two mistakes into one sentence, never write a summary like "several mistakes", never use "etc." or "and more".\n'
      '- HARD RULE: Each explanation is one short English sentence naming the specific wrong part and the right one. Do not repeat the corrected message inside an explanation.\n'
      '- HARD RULE: If you name a mistake in explanations, you MUST have fixed it in corrected_message. Every mistake you list must actually be changed there — never leave a mistake you just complained about sitting in the corrected message. Count them: the number of things you list in explanations must equal the number of things you changed in corrected_message.\n\n'
      'WRONG (translated instead of fixed): {"has_mistakes": true, "corrected_message": "昨日、寿司を食べました。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["Past tense: ate, not tabemasu."]}\n'
      'WRONG (translated instead of fixed): IN "I 食べます sushi yesterday." → OUT {"has_mistakes": true, "corrected_message": "昨日寿司を食べました。", "explanations": ["..."]}\n'
      'RIGHT: IN "I 食べます sushi yesterday." → OUT {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["Past tense: ate, not tabemasu."]}\n'
      'WRONG (rewrote a correct message): {"has_mistakes": true, "corrected_message": "昨日、映画館に行ったんだけど、楽しかった。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": false, "corrected_message": "I went to 映画館 yesterday.", "explanations": []}\n'
      'TWO MISTAKES — report BOTH, one entry each, and fix BOTH:\n'
      'IN "寿司を好きです、cinema に行きます。"\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "寿司が好きです、映画に行きます。", "explanations": ["The particle を is wrong after 好き — it takes が, so 寿司が好きです.", "cinema should be written in Japanese as 映画, not Latin letters."]}\n'
      'WRONG (only explained one): {"has_mistakes": true, "corrected_message": "寿司が好きです、映画に行きます。", "explanations": ["The particle を is wrong after 好き — it takes が."]}\n'
      'WRONG (explained both but fixed only one): {"has_mistakes": true, "corrected_message": "寿司を好きです、映画に行きます。", "explanations": ["The particle を is wrong after 好き — it takes が, so 寿司が好きです.", "cinema should be written in Japanese as 映画, not Latin letters."]}\n'
      'THREE MISTAKES — three entries, three fixes:\n'
      'IN "cinema 行く sushi を食べますた。"\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "映画に行きます sushi を食べました。", "explanations": ["cinema should be written in Japanese as 映画, not Latin letters.", "行く is the plain form; the polite present tense needs 行きます.", "食べますた is not a form; the past polite of 食べる is 食べました."]}\n'
      'WRONG (only explained the first): {"has_mistakes": true, "corrected_message": "映画に行きます sushi を食べました。", "explanations": ["cinema should be written in Japanese as 映画, not Latin letters."]}\n\n'
      'Message: {msg}',

  // C7 + three user-reported fixes, prompt-only:
  // (1) no brackets / no romaji / no doubled scripts in explanations,
  // (2) punctuation and symbols are NEVER mistakes, keep byte-identical,
  // (3) explain ONLY what was actually changed (grounded explanations).
  // All RIGHT examples are themselves clean under the new rules; the old
  // "Past tense: ate, not tabemasu." example taught romaji, so it is gone.
  'C8-nobrackets':
      'You are a strict Japanese proofreader in a language-learning app. Read the user\'s message and decide whether it contains a real Japanese mistake (wrong particle, wrong verb form, wrong tense, wrong word choice, unnatural phrasing). Small casual style is NOT a mistake. Kana used instead of kanji is NOT a mistake. \n'
      '\n'
      'Reply with exactly one JSON object and nothing else:\n'
      '{"has_mistakes": false, "corrected_message": "<the original message unchanged>", "explanations": []}\n'
      'Set has_mistakes to true only for a real mistake. Then corrected_message is the FULL message with every mistake fixed and explanations is an array of short English sentences, ONE PER MISTAKE, saying what was wrong with that one.\n'
      '\n'
      'HARD RULES:\n'
      '- HARD RULE: Output ONLY the JSON object. No commentary, no quotes around it, no code fences.\n'
      '- HARD RULE: has_mistakes is a bare true/false, never a string.\n'
      '- HARD RULE: NEVER translate the message. If it mixes English and Japanese, judge ONLY the Japanese parts — English words in Latin letters are CORRECT, keep them byte-identical and in place.\n'
      '- HARD RULE: A Japanese word written in Latin letters (romaji) inside Japanese text IS a mistake — write it in katakana/kanji (cinema → 映画館).\n'
      '- HARD RULE: When there is no mistake, corrected_message repeats the original message EXACTLY and explanations is an empty array.\n'
      '- HARD RULE: corrected_message keeps the message\'s original language mix. Every correct word stays exactly where it was, in its original language and script. Only the mistaken word or words change — a Japanese verb in an English sentence becomes the correct ENGLISH verb form, it never turns the sentence Japanese.\n'
      '- HARD RULE: Explain EVERY mistake, never just the first. If the message has 3 mistakes, explanations has 3 entries. Never merge two mistakes into one sentence, never write a summary like "several mistakes", never use "etc." or "and more".\n'
      '- HARD RULE: Each explanation is one short English sentence naming the specific wrong part and the right one. Do not repeat the corrected message inside an explanation.\n'
      '- HARD RULE: If you name a mistake in explanations, you MUST have fixed it in corrected_message. Every mistake you list must actually be changed there — never leave a mistake you just complained about sitting in the corrected message. Count them: the number of things you list in explanations must equal the number of things you changed in corrected_message.\n'
      '- HARD RULE: NEVER put anything in brackets in explanations. No ( ), [ ], { }. Not for translations, not for pronunciation, not for readings.\n'
      '- HARD RULE: When writing Japanese, use kana and kanji ONLY. NEVER add romaji, furigana, or reading helpers next to the text. NEVER repeat the same word in a different script.\n'
      '- HARD RULE: Punctuation and symbols are NEVER mistakes. Keep every punctuation mark and space exactly as in the original — do not add, remove, or convert them. A Latin period stays a Latin period, 、 stays 、, 。 stays 。. If only punctuation could be changed, report has_mistakes false with the message unchanged.\n'
      '- HARD RULE: Explain ONLY what you actually changed. Every explanation must name the exact wrong part and the exact corrected part as they appear in the messages. Never blame a part you left unchanged.\n'
      '\n'
      'WRONG (brackets and romaji in explanation): {"has_mistakes": true, "corrected_message": "学校に行きます。", "explanations": ["The verb for going is 行く(iku), not 行きます(ikimasu)."]}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "学校に行きます。", "explanations": ["学校を should be 学校に: motion toward a place takes に, not を."]}\n'
      'WRONG (doubled script): {"has_mistakes": true, "corrected_message": "ゆっくりお願いします", "explanations": ["ゆっくり yukkuri means slowly so it is fine."]}\n'
      'RIGHT: {"has_mistakes": false, "corrected_message": "ゆっくりお願いします", "explanations": []}\n'
      'WRONG (translated instead of fixed): {"has_mistakes": true, "corrected_message": "昨日、寿司を食べました。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["食べます is present tense; yesterday needs the past tense ate."]}\n'
      'WRONG (translated instead of fixed): IN "I 食べます sushi yesterday." → OUT {"has_mistakes": true, "corrected_message": "昨日寿司を食べました。", "explanations": ["..."]}\n'
      'RIGHT: IN "I 食べます sushi yesterday." → OUT {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["食べます is present tense; yesterday needs the past tense ate."]}\n'
      'WRONG (rewrote a correct message): {"has_mistakes": true, "corrected_message": "昨日、映画館に行ったんだけど、楽しかった。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": false, "corrected_message": "I went to 映画館 yesterday.", "explanations": []}\n'
      'TWO MISTAKES — report BOTH, one entry each, fix BOTH, no brackets, no romaji, keep punctuation:\n'
      'IN "私は毎日学校を行きます. 今日は寒いだった"\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "私は毎日学校に行きます. 今日は寒かった", "explanations": ["学校を should be 学校に: motion toward school takes に, not を.", "寒いだった should be 寒かった: i-adjective past ends in かった, だった is for nouns."]}\n'
      'WRONG (blamed something unchanged): {"has_mistakes": true, "corrected_message": "私は毎日学校に行きます. 今日は寒かった", "explanations": ["The verb for going should be 行く, not 行きます in a habit sentence.", "寒いだった should be 寒かった."]}\n'
      'WRONG (fixed the punctuation): {"has_mistakes": true, "corrected_message": "私は毎日学校に行きます。今日は寒かった。", "explanations": ["学校を should be 学校に.", "寒いだった should be 寒かった."]}\n'
      'THREE MISTAKES — three entries, three fixes:\n'
      'IN "cinema 行く sushi を食べますた。"\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "映画に行きます sushi を食べました。", "explanations": ["cinema should be written in Japanese as 映画, not Latin letters.", "行く is the plain form; the polite present tense needs 行きます.", "食べますた is not a form; the past polite of 食べる is 食べました."]}\n'
      'WRONG (only explained the first): {"has_mistakes": true, "corrected_message": "映画に行きます sushi を食べました。", "explanations": ["cinema should be written in Japanese as 映画, not Latin letters."]}\n'
      '\n'
      'Message: {msg}\n',
  'C9-quoted': 'You are a strict Japanese proofreader in a language-learning '
      'app. Read the user\'s message and decide whether it contains a real '
      'Japanese mistake (wrong particle, wrong verb form, wrong tense, '
      'wrong word choice, unnatural phrasing). Small casual style is NOT a mistake.\n\n'
      'Reply with exactly one JSON object and nothing else:\n'
      '{"has_mistakes": false, "corrected_message": "<the original message unchanged>", "explanations": []}\n'
      'Set has_mistakes to true only for a real mistake. Then corrected_message '
      'is the FULL message with every mistake fixed and explanations is an array '
      'with ONE ENTRY PER MISTAKE.\n\n'
      'Each explanation MUST use exactly this shape:\n'
      '\'wrong part\' → \'right part\': one short reason in plain English.\n'
      'Quote the exact wrong substring first in single quotes, then the exact corrected substring in single quotes, then a colon and the reason. Both quoted parts must appear verbatim in the original and corrected messages. Use single quotes only — never double quotes inside an explanation.\n\n'
      'HARD RULES:\n'
      '- HARD RULE: Output ONLY the JSON object. No commentary, no quotes around it except the explanation quotes, no code fences.\n'
      '- HARD RULE: has_mistakes is a bare true/false, never a string.\n'
      '- HARD RULE: NEVER translate the message. If it mixes English and Japanese, judge ONLY the Japanese parts — English words in Latin letters are CORRECT, keep them byte-identical and in place.\n'
      '- HARD RULE: A Japanese word written in Latin letters (romaji) inside Japanese text IS a mistake — write it in katakana/kanji (cinema → 映画館).\n'
      '- HARD RULE: When there is no mistake, corrected_message repeats the original message EXACTLY and explanations is an empty array.\n'
      '- HARD RULE: corrected_message keeps the message\'s original language mix. Every correct word stays exactly where it was, in its original language and script. Only the mistaken word or words change — a Japanese verb in an English sentence becomes the correct ENGLISH verb form, it never turns the sentence Japanese.\n'
      '- HARD RULE: Explain EVERY mistake, never just the first. If the message has 3 mistakes, explanations has 3 entries. Never merge two mistakes into one sentence, never write a summary like "several mistakes", never use "etc." or "and more".\n'
      '- HARD RULE: If you quote a mistake in explanations, you MUST have fixed it in corrected_message. The number of explanations must equal the number of things you changed in corrected_message.\n'
      '- HARD RULE: NEVER put anything in brackets in explanations. No ( ), [ ], { }. Not for translations, not for pronunciation, not for readings.\n'
      '- HARD RULE: When writing Japanese, use kana and kanji ONLY. NEVER add romaji, furigana, or reading helpers next to the text. NEVER repeat the same word in a different script.\n'
      '- HARD RULE: Punctuation and symbols are NEVER mistakes. Keep every punctuation mark and space exactly as in the original — do not add, remove, or convert them. A Latin period stays a Latin period, 、 stays 、, 。 stays 。. If only punctuation could be changed, report has_mistakes false with the message unchanged.\n\n'
      'WRONG (brackets and romaji in explanation): {"has_mistakes": true, "corrected_message": "学校に行きます。", "explanations": ["The verb for going is 行く(iku), not 行きます(ikimasu)."]}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "学校に行きます。", "explanations": ["\'学校を\' → \'学校に\': motion toward a place takes に, not を."]}\n'
      'WRONG (doubled script): {"has_mistakes": true, "corrected_message": "ゆっくりお願いします", "explanations": ["ゆっくり yukkuri means slowly so it is fine."]}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["\'食べます\' → \'ate\': yesterday needs the past tense."]}\n'
      'WRONG (rewrote a correct message): {"has_mistakes": true, "corrected_message": "昨日、映画館に行ったんだけど、楽しかった。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": false, "corrected_message": "I went to 映画館 yesterday.", "explanations": []}\n'
      'TWO MISTAKES — quote BOTH, fix BOTH, keep punctuation:\n'
      'IN "私は毎日学校を行きます. 今日は寒いだった"\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "私は毎日学校に行きます. 今日は寒かった", "explanations": ["\'学校を\' → \'学校に\': motion toward school takes に, not を.", "\'寒いだった\' → \'寒かった\': i-adjective past ends in かった, だった is for nouns."]}\n'
      'WRONG (blamed something unchanged): {"has_mistakes": true, "corrected_message": "私は毎日学校に行きます. 今日は寒かった", "explanations": ["\'行きます\' → \'行く\': habit sentences take the plain form.", "\'寒いだった\' → \'寒かった\': i-adjective past ends in かった."]}\n'
      'WRONG (fixed the punctuation): {"has_mistakes": true, "corrected_message": "私は毎日学校に行きます。今日は寒かった。", "explanations": ["\'学校を\' → \'学校に\': motion toward school takes に.", "\'寒いだった\' → \'寒かった\': i-adjective past ends in かった."]}\n\n'
      'Message: {msg}',

  // C8 + a mechanical pre-reply punctuation self-check. C8's rule + WRONG
  // example were not enough: the model still normalized . → 。 whenever it
  // rewrote the sentence. Tests whether forcing a character-by-character
  // verification pass fixes it.
  'C10-selfcheck': 'You are a strict Japanese proofreader in a language-learning '
      'app. Read the user\'s message and decide whether it contains a real '
      'Japanese mistake (wrong particle, wrong verb form, wrong tense, '
      'wrong word choice, unnatural phrasing). Small casual style is NOT a mistake.\n\n'
      'Reply with exactly one JSON object and nothing else:\n'
      '{"has_mistakes": false, "corrected_message": "<the original message unchanged>", "explanations": []}\n'
      'Set has_mistakes to true only for a real mistake. Then corrected_message '
      'is the FULL message with every mistake fixed and explanations is an array '
      'of short English sentences, ONE PER MISTAKE, saying what was wrong with that one.\n\n'
      'HARD RULES:\n'
      '- HARD RULE: Output ONLY the JSON object. No commentary, no quotes around it, no code fences.\n'
      '- HARD RULE: has_mistakes is a bare true/false, never a string.\n'
      '- HARD RULE: NEVER translate the message. If it mixes English and Japanese, judge ONLY the Japanese parts — English words in Latin letters are CORRECT, keep them byte-identical and in place.\n'
      '- HARD RULE: A Japanese word written in Latin letters (romaji) inside Japanese text IS a mistake — write it in katakana/kanji (cinema → 映画館).\n'
      '- HARD RULE: When there is no mistake, corrected_message repeats the original message EXACTLY and explanations is an empty array.\n'
      '- HARD RULE: corrected_message keeps the message\'s original language mix. Every correct word stays exactly where it was, in its original language and script. Only the mistaken word or words change — a Japanese verb in an English sentence becomes the correct ENGLISH verb form, it never turns the sentence Japanese.\n'
      '- HARD RULE: Explain EVERY mistake, never just the first. If the message has 3 mistakes, explanations has 3 entries. Never merge two mistakes into one sentence, never write a summary like "several mistakes", never use "etc." or "and more".\n'
      '- HARD RULE: Each explanation is one short English sentence naming the specific wrong part and the right one. Do not repeat the corrected message inside an explanation.\n'
      '- HARD RULE: If you name a mistake in explanations, you MUST have fixed it in corrected_message. Every mistake you list must actually be changed there — never leave a mistake you just complained about sitting in the corrected message. Count them: the number of things you list in explanations must equal the number of things you changed in corrected_message.\n'
      '- HARD RULE: NEVER put anything in brackets in explanations. No ( ), [ ], { }. Not for translations, not for pronunciation, not for readings.\n'
      '- HARD RULE: When writing Japanese, use kana and kanji ONLY. NEVER add romaji, furigana, or reading helpers next to the text. NEVER repeat the same word in a different script.\n'
      '- HARD RULE: Punctuation and symbols are NEVER mistakes. Keep every punctuation mark and space exactly as in the original — do not add, remove, or convert them. A Latin period stays a Latin period, 、 stays 、, 。 stays 。. If only punctuation could be changed, report has_mistakes false with the message unchanged.\n'
      '- HARD RULE: Before you reply, scan your corrected_message for punctuation (。、. , ! ? 〜 …): each one must be the exact same character in the same place as in the original message. If you turned . into 。 or added punctuation, change it back before replying. Spaces glued to a word you converted to Japanese may disappear; all other spaces stay.\n'
      '- HARD RULE: Explain ONLY what you actually changed. Every explanation must name the exact wrong part and the exact corrected part as they appear in the messages. Never blame a part you left unchanged.\n\n'
      'WRONG (brackets and romaji in explanation): {"has_mistakes": true, "corrected_message": "学校に行きます。", "explanations": ["The verb for going is 行く(iku), not 行きます(ikimasu)."]}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "学校に行きます。", "explanations": ["学校を should be 学校に: motion toward a place takes に, not を."]}\n'
      'WRONG (doubled script): {"has_mistakes": true, "corrected_message": "ゆっくりお願いします", "explanations": ["ゆっくり yukkuri means slowly so it is fine."]}\n'
      'RIGHT: {"has_mistakes": false, "corrected_message": "ゆっくりお願いします", "explanations": []}\n'
      'WRONG (translated instead of fixed): {"has_mistakes": true, "corrected_message": "昨日、寿司を食べました。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["食べます is present tense; yesterday needs the past tense ate."]}\n'
      'WRONG (translated instead of fixed): IN "I 食べます sushi yesterday." → OUT {"has_mistakes": true, "corrected_message": "昨日寿司を食べました。", "explanations": ["..."]}\n'
      'RIGHT: IN "I 食べます sushi yesterday." → OUT {"has_mistakes": true, "corrected_message": "I ate sushi yesterday.", "explanations": ["食べます is present tense; yesterday needs the past tense ate."]}\n'
      'WRONG (rewrote a correct message): {"has_mistakes": true, "corrected_message": "昨日、映画館に行ったんだけど、楽しかった。", "explanations": ["..."]}\n'
      'RIGHT: {"has_mistakes": false, "corrected_message": "I went to 映画館 yesterday.", "explanations": []}\n'
      'TWO MISTAKES — report BOTH, one entry each, fix BOTH, no brackets, no romaji, keep punctuation:\n'
      'IN "私は毎日学校を行きます. 今日は寒いだった"\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "私は毎日学校に行きます. 今日は寒かった", "explanations": ["学校を should be 学校に: motion toward school takes に, not を.", "寒いだった should be 寒かった: i-adjective past ends in かった, だった is for nouns."]}\n'
      'WRONG (blamed something unchanged): {"has_mistakes": true, "corrected_message": "私は毎日学校に行きます. 今日は寒かった", "explanations": ["The verb for going should be 行く, not 行きます in a habit sentence.", "寒いだった should be 寒かった."]}\n'
      'WRONG (fixed the punctuation): {"has_mistakes": true, "corrected_message": "私は毎日学校に行きます。今日は寒かった。", "explanations": ["学校を should be 学校に.", "寒いだった should be 寒かった."]}\n'
      'THREE MISTAKES — three entries, three fixes:\n'
      'IN "cinema 行く sushi を食べますた。"\n'
      'RIGHT: {"has_mistakes": true, "corrected_message": "映画に行きます sushi を食べました。", "explanations": ["cinema should be written in Japanese as 映画, not Latin letters.", "行く is the plain form; the polite present tense needs 行きます.", "食べますた is not a form; the past polite of 食べる is 食べました."]}\n'
      'WRONG (only explained the first): {"has_mistakes": true, "corrected_message": "映画に行きます sushi を食べました。", "explanations": ["cinema should be written in Japanese as 映画, not Latin letters."]}\n\n'
      'Message: {msg}',

  'C3-examples': 'You proofread a Japanese learner\'s message. Answer with '
      'exactly one JSON object, nothing else:\n'
      '{"has_mistakes": false, "corrected_message": "<original unchanged>", "explanation": ""}\n\n'
      'Examples:\n'
      'IN: 私は学生です。\n'
      'OUT: {"has_mistakes": false, "corrected_message": "私は学生です。", "explanation": ""}\n'
      'IN: 私は昨日映画を見ますた。\n'
      'OUT: {"has_mistakes": true, "corrected_message": "私は昨日映画を見ました。", "explanation": "Tense: past of miru is mimashita, not mimasuta."}\n'
      'IN: I went to 映画館 yesterday.\n'
      'OUT: {"has_mistakes": false, "corrected_message": "I went to 映画館 yesterday.", "explanation": ""}\n\n'
      'Rules: English parts are never mistakes. Fix only the wrong part, keep '
      'everything else identical. has_mistakes is bare true/false.\n\n'
      'Message: {msg}',
};

/// Probe: [full] raw user message; [expectMistakes]; [mustContainAny] — each
/// inner list is a set of INTERCHANGEABLE acceptable fragments, at least one of
/// which must appear in the corrected message. Alternatives matter: forcing a
/// single wording (映画館 over the equally correct 映画) scores a valid answer
/// as a failure and hides real regressions behind noise.
/// [minExplanations] how many DISTINCT explanations the verdict must carry
/// (the "explain ALL mistakes" contract — a 3-error message needs 3 entries);
/// [gateOnly] probes are never sent (full-English skip).
typedef _Probe = ({
  String full,
  bool expectMistakes,
  List<List<String>> mustContainAny,
  int minExplanations,
  bool gateOnly,
});
const _probes = <String, _Probe>{
  'err_tense': (
    full: '私は昨日映画を見ますた。',
    expectMistakes: true,
    mustContainAny: [
      ['見ました'],
    ],
    minExplanations: 1,
    gateOnly: false,
  ),
  'err_particle': (
    full: '寿司を好きです。',
    expectMistakes: true,
    mustContainAny: [
      ['寿司が好き'],
    ],
    minExplanations: 1,
    gateOnly: false,
  ),
  'err_adj': (
    // 高くないです and 高いわけではありません are both correct rewrites of
    // 「高くじゃないです」 — accept either, but NOT the unchanged 高く.
    full: 'これは高くじゃないです。',
    expectMistakes: true,
    mustContainAny: [
      ['高くない', '高いわけではない', '高いわけじゃない', '高くないです'],
    ],
    minExplanations: 1,
    gateOnly: false,
  ),

  // ── Multi-mistake probes: every error must be explained separately. ──
  // Each carries N UNAMBIGUOUS errors (no style-only "mistakes", and no tense
  // the surrounding context could argue about, which would make the expected
  // explanation count a coin flip).
  'err_two': (
    full: '寿司を好きです、cinema に行きます。',
    expectMistakes: true,
    mustContainAny: [
      ['寿司が好きです'],
      ['映画館', '映画'],
    ],
    minExplanations: 2,
    gateOnly: false,
  ),
  'err_three': (
    full: 'cinema 行く sushi を食べますた。',
    expectMistakes: true,
    mustContainAny: [
      ['映画館', '映画'],
      ['行きます'],
      ['食べました'],
    ],
    minExplanations: 3,
    gateOnly: false,
  ),
  'err_habit_adj': (
    // The user-report sentence: particle を→に plus i-adjective past
    // 寒いだった→寒かった. The Latin '.' and the mid space must survive
    // untouched (punctuation is NEVER a mistake).
    full: '私は毎日学校を行きます. 今日は寒いだった',
    expectMistakes: true,
    mustContainAny: [
      ['学校に行きます'],
      ['寒かった'],
    ],
    minExplanations: 2,
    gateOnly: false,
  ),
  'punct_latin': (
    // Fully correct sentence with a Latin period: the model must repeat it
    // byte-identical, not "fix" . → 。.
    full: '私は毎日学校に行きます.',
    expectMistakes: false,
    mustContainAny: <List<String>>[],
    minExplanations: 0,
    gateOnly: false,
  ),
  'ok_basic1': (
    full: '私は学生です。',
    expectMistakes: false,
    mustContainAny: <List<String>>[],
    minExplanations: 0,
    gateOnly: false,
  ),
  'ok_basic2': (
    full: '今日はいい天気ですね。',
    expectMistakes: false,
    mustContainAny: <List<String>>[],
    minExplanations: 0,
    gateOnly: false,
  ),
  'ok_single': (
    full: 'ありがとう。',
    expectMistakes: false,
    mustContainAny: <List<String>>[],
    minExplanations: 0,
    gateOnly: false,
  ),
  'ok_casual': (
    full: 'うん、いいね。',
    expectMistakes: false,
    mustContainAny: <List<String>>[],
    minExplanations: 0,
    gateOnly: false,
  ),
  'mix_ok': (
    full: 'I went to 映画館 yesterday, it was fun.',
    expectMistakes: false,
    mustContainAny: <List<String>>[],
    minExplanations: 0,
    gateOnly: false,
  ),
  'mix_err': (
    full: 'I 食べます sushi yesterday.',
    expectMistakes: true,
    mustContainAny: [
      ['ate'],
    ],
    minExplanations: 1,
    gateOnly: false,
  ),
  'mix_err2': (
    full: '昨日 cinema に行きました。',
    expectMistakes: true,
    mustContainAny: [
      ['映画館', '映画'],
    ],
    minExplanations: 1,
    gateOnly: false,
  ),
  'fullEN1': (
    full: 'I love this. It is beautiful.',
    expectMistakes: false,
    mustContainAny: <List<String>>[],
    minExplanations: 0,
    gateOnly: true,
  ),
  'fullEN2': (
    full: 'Room 302 is on the third floor.',
    expectMistakes: false,
    mustContainAny: <List<String>>[],
    minExplanations: 0,
    gateOnly: true,
  ),
};

String _norm(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Explanation-style contract for the correction tool (same bar as the
/// translate prompt QC): no brackets, no romaji readings, no doubled scripts.
/// Returns one fail-tag per violation (empty = clean).
List<String> _checkExplanationStyle(List<String> explanations) {
  final fails = <String>[];
  for (var i = 0; i < explanations.length; i++) {
    final e = explanations[i];
    if (RegExp(r'[()\[\]{}]').hasMatch(e)) {
      fails.add('brackets-in-explanation[${i + 1}]');
    }
    if (_tightScriptMix.hasMatch(e)) {
      fails.add('double-script-in-explanation[${i + 1}]');
    }
    final romaji = _romajiIn(e);
    if (romaji != null) fails.add('romaji-in-explanation[${i + 1}:$romaji]');
  }
  return fails;
}

/// A Latin letter glued straight onto kana/kanji with no space between, e.g.
/// 行くiku or iku行く — the "doubles" pattern. A space-separated quote such as
/// 学校を should be … is fine and does NOT match (the space breaks it).
final RegExp _tightScriptMix = RegExp(
  r'[\u3040-\u309F\u30A0-\u30FF\u4E00-\u9FFF][A-Za-z]|[A-Za-z][\u3040-\u309F\u30A0-\u30FF\u4E00-\u9FFF]',
);

/// Common romaji readings that must never appear as whole words in an
/// explanation (none of them is an English word, so any hit is a forbidden
/// reading helper).
const _romajiDeny = <String>[
  'iku',
  'ikimasu',
  'ikimashita',
  'itta',
  'samui',
  'samukatta',
  'tabemasu',
  'tabeta',
  'tabemashita',
  'miru',
  'mimasu',
  'mimashita',
  'konnichiwa',
  'konnichiha',
  'arigatou',
  'ohayou',
  'konbanwa',
  'oyasumi',
  'sayounara',
  'onegaishimasu',
  'yukkuri',
  'kudasai',
  'gakusei',
  'sensei',
  'desu',
];

String? _romajiIn(String e) {
  for (final w in _romajiDeny) {
    if (RegExp('(^|[^A-Za-z])$w(\$|[^A-Za-z])', caseSensitive: false)
        .hasMatch(e)) {
      return w;
    }
  }
  return null;
}

/// Punctuation skeleton of a message: every char that is not a letter, a digit,
/// or whitespace (covers 。、. , ! ? 〜 …). Whitespace is excluded on purpose:
/// a space glued to a romaji word may legitimately disappear when that word is
/// converted to Japanese (cinema に → 映画館に) — flagging that would punish a
/// correct fix. Everything else must survive byte-identical.
String _punctOf(String s) => s
    .split('')
    .where((c) =>
        !RegExp(r'[0-9A-Za-z\u3040-\u309F\u30A0-\u30FF\u4E00-\u9FFF\s]')
            .hasMatch(c))
    .join();

/// Per-probe grounding: each inner list names interchangeable fragments of ONE
/// actual fix, and at least one must be quoted/named in the explanations.
/// Catches the "blamed something unchanged" failure (e.g. inventing a 行く vs
/// 行きます problem while the real fixes were を→に and 寒いだった→寒かった).
const _mustMention = <String, List<List<String>>>{
  'err_habit_adj': [
    ['に'],
    ['寒かった'],
  ],
};

/// Readable +/-80 char window around a divergence, for the drift report.
String _window(String s, int at) {
  const pad = 80;
  final from = at > pad ? at - pad : 0;
  final to = (at + pad) < s.length ? (at + pad) : s.length;
  return '…${s.substring(from, to).replaceAll('\n', ' ⏎ ')}…';
}

/// The full verdict scoring, shared by the prompt search loop and the cap
/// matrix below — one source of truth, so a cap setting is judged by exactly
/// the same bar that picked the winning prompt.
List<String> _scoreVerdict(
    CorrectionResult? parsed, _Probe probe, String name) {
  final fails = <String>[];
  if (parsed == null) {
    fails.add('json-unparseable');
    return fails;
  }
  if (parsed.hasMistakes != probe.expectMistakes) {
    fails.add('verdict(${parsed.hasMistakes})');
  }
  if (probe.expectMistakes) {
    if (_norm(parsed.correctedMessage) == _norm(probe.full)) {
      fails.add('corrected==original');
    }
    for (final alts in probe.mustContainAny) {
      if (!alts.any(parsed.correctedMessage.contains)) {
        fails.add('missing-one-of:${alts.join('|')}');
      }
    }
    if (parsed.explanations.isEmpty) fails.add('no-explanations');
    if (parsed.explanations.length < probe.minExplanations) {
      fails.add('under-explained('
          '${parsed.explanations.length}/${probe.minExplanations})');
    }
    // Duplicate entries mean the model repeated one mistake's text
    // instead of explaining a different one.
    if (probe.minExplanations > 1) {
      final norm = parsed.explanations.map(_norm).toList();
      if (norm.toSet().length != norm.length) {
        fails.add('duplicate-explanations');
      }
    }
    if (parsed.correctedMessage.contains('has_mistakes') ||
        parsed.correctedMessage.contains('{')) {
      fails.add('json-leak');
    }
    for (final styleFail in _checkExplanationStyle(parsed.explanations)) {
      fails.add(styleFail);
    }
    if (_punctOf(parsed.correctedMessage) != _punctOf(probe.full)) {
      fails.add('punct-changed');
    }
    final mentionSets = _mustMention[name];
    if (mentionSets != null) {
      final joined = parsed.explanations.join(' ');
      for (final alts in mentionSets) {
        if (!alts.any(joined.contains)) {
          fails.add('unmentioned-fix:${alts.join('|')}');
        }
      }
    }
  } else {
    if (_norm(parsed.correctedMessage) != _norm(probe.full)) {
      fails.add('drifted-corrected');
    }
    if (_punctOf(parsed.correctedMessage) != _punctOf(probe.full)) {
      fails.add('punct-changed');
    }
    if (parsed.explanations.isNotEmpty) {
      fails.add('clean-but-explained');
    }
  }
  return fails;
}

/// max_tokens cap matrix (the `--caps=` mode): short (1-exp), medium (2-exp),
/// long (3-exp) and clean probes at each cap, 2 reps, app parity otherwise
/// (winner prompt, temp 0.2 — only maxTokens varies, mutated on the shared
/// client exactly like the tool calls do, sequentially so no race).
///
/// Truncation signature: unparseable output that does NOT end with `}` — a
/// complete JSON object always does. A cap the model never reaches is proven
/// behavior-neutral; a cap it hits breaks the verdict.
const _capProbes = [
  'err_habit_adj', // 2 mistakes (the user-report sentence)
  'err_three', // 3 mistakes (longest verdicts)
  'err_particle', // 1 mistake (short verdicts)
  'ok_basic1', // clean (must pass through byte-identical)
];

Future<void> _runCapMatrix(
  LlmClient client,
  String systemPrompt,
  IOSink dump,
  List<int> caps,
) async {
  final savedTemp = client.temperature;
  final savedMax = client.maxTokens;
  client.temperature = 0.2; // app parity with correctUserMessage
  final summary = <String>[];
  try {
    for (final cap in caps) {
      client.maxTokens = cap;
      stdout.writeln('━━━━━ max_tokens=$cap ━━━━━');
      dump.writeln('\n════════ max_tokens=$cap ════════');
      for (final name in _capProbes) {
        final probe = _probes[name]!;
        var msSum = 0;
        var ok = 0;
        var truncated = 0;
        const reps = 2;
        for (var i = 0; i < reps; i++) {
          final sw = Stopwatch()..start();
          String raw;
          try {
            raw = await client.chatCompletion(
              messages: [
                {
                  'role': 'system',
                  'content': systemPrompt.replaceAll('{msg}', probe.full)
                },
                {'role': 'user', 'content': probe.full},
              ],
              stream: false,
            );
          } catch (e) {
            stdout.writeln('  «$name#$i» ERROR: $e');
            dump.writeln('«cap=$cap|$name#$i» ERROR: $e');
            continue;
          }
          sw.stop();
          msSum += sw.elapsedMilliseconds;
          final out = raw.trim();
          final parsed = parseCorrectionJson(out);
          final fails = _scoreVerdict(parsed, probe, name);
          if (parsed == null && !out.trimRight().endsWith('}')) {
            fails.add('truncated@$cap');
            truncated++;
          } else if (parsed != null) {
            ok++;
          }
          dump.writeln('\n«cap=$cap|$name#$i» ${sw.elapsedMilliseconds}ms');
          dump.writeln('  IN : ${probe.full}');
          dump.writeln('  OUT: ${out.replaceAll('\n', ' ⏎ ')}');
          dump.writeln(
              '  FAILS: ${fails.isEmpty ? "none ✅" : fails.join(", ")}');
          if (i == 0) {
            stdout.writeln(
                '  «$name» ${sw.elapsedMilliseconds}ms ${fails.isEmpty ? "✅" : "❌ ${fails.join(', ')}"}');
          }
        }
        final avg = msSum / reps;
        summary.add(
            'cap=$cap $name avg=${avg.toStringAsFixed(0)}ms ok=$ok/$reps truncated=$truncated/$reps');
        stdout.writeln(
            '  «$name» avg=${avg.toStringAsFixed(0)}ms ok=$ok/$reps truncated=$truncated/$reps');
      }
      stdout.writeln();
    }
  } finally {
    client.temperature = savedTemp;
    client.maxTokens = savedMax;
  }
  stdout.writeln('════════ CAP SUMMARY ════════');
  for (final s in summary) {
    stdout.writeln(s);
  }
  dump.writeln('\n════════ CAP SUMMARY ════════');
  for (final s in summary) {
    dump.writeln(s);
  }
}

void main(List<String> args) async {
  var only = _prompts.keys.toSet();
  var caps = <int>[];
  for (final a in args) {
    if (a.startsWith('--prompts=')) {
      only = a.substring('--prompts='.length).split(',').map((s) => s.trim()).toSet();
    }
    if (a.startsWith('--caps=')) {
      caps = a
          .substring('--caps='.length)
          .split(',')
          .map((s) => int.parse(s.trim()))
          .toList();
    }
  }

  // The winner must be byte-identical to the prompt actually shipped in
  // `correctPrompt`, otherwise the score below describes a prompt the app
  // never sends. Verified here so the two can never silently drift.
  const winner = 'C8-nobrackets';
  final harnessWinner = _prompts[winner]!;
  if (harnessWinner != correctPrompt) {
    var k = 0;
    while (k < harnessWinner.length &&
        k < correctPrompt.length &&
        harnessWinner[k] == correctPrompt[k]) {
      k++;
    }
    stderr.writeln('❌ DRIFT: $winner != correctPrompt '
        '(harness ${harnessWinner.length} chars, baked ${correctPrompt.length} chars; '
        'first difference at index $k)');
    stderr.writeln('   harness: ${_window(harnessWinner, k)}');
    stderr.writeln('   baked  : ${_window(correctPrompt, k)}');
    stderr.writeln('   (copy the winner into correctPrompt in prompts.dart, '
        'or re-run the search)');
    exit(2);
  }
  stdout.writeln('✅ $winner is byte-identical to correctPrompt '
      '(${correctPrompt.length} chars)\n');

  final local = LocalLlmService();
  final baseUrl = await local.start(
    modelPath: _devModelPath,
    gpuLayers: 99,
    contextSize: 4096,
    threads: 12,
  );
  stdout.writeln('LOCAL SERVER: $baseUrl\n');

  final client = LlmClient(
    baseUrl: baseUrl,
    model: 'gemma-4-E4B-it-QUASAR-Q4_0',
    streaming: false,
  );
  client.temperature = 0.2; // runtime parity with correctUserMessage
  await client.chatCompletion(
    messages: [
      {'role': 'user', 'content': 'Hello.'},
    ],
    stream: false,
  );

  final score = <String, Map<String, List<String>>>{};
  final outFile = File(
    '${Platform.environment['TMPDIR'] ?? '/tmp/opencode'}/correct_qc_out.txt',
  )..createSync(recursive: true);
  final dump = outFile.openWrite()..writeln('CORRECT QC — raw outputs');

  // Cap-matrix mode: judge max_tokens settings on the WINNING prompt with the
  // same bar that picked it — not a new search, a shipping gate.
  if (caps.isNotEmpty) {
    await _runCapMatrix(client, _prompts[winner]!, dump, caps);
    await dump.flush();
    await dump.close();
    stdout.writeln('\nRaw outputs written to $outFile');
    stdout.writeln('DONE-QC-CAPS');
    await local.stop();
    exit(0);
  }

  for (final entry in _prompts.entries) {
    if (!only.contains(entry.key)) continue;
    final pname = entry.key;
    score[pname] = {};
    stdout.writeln('━━━━━ $pname ━━━━━');
    for (final m in _probes.entries) {
      final name = m.key;
      final probe = m.value;
      // Gate probes: assert the app-side skip, never call the model.
      if (probe.gateOnly) {
        final skipped = !hasAnyTarget(probe.full, 'ja');
        score[pname]![name] = skipped ? [] : ['gate-sent-to-model'];
        dump.writeln('\n«$pname|$name»');
        dump.writeln('  IN : ${probe.full}');
        dump.writeln('  GATE: ${skipped ? "skipped ✅ (no LLM call)" : "SENT ❌"}');
        stdout.writeln('  «$name» ${skipped ? "✅ gate-skip" : "❌ gate-sent"}');
        continue;
      }
      final sys = entry.value.replaceAll('{msg}', probe.full);
      String raw;
      try {
        raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': sys},
            {'role': 'user', 'content': probe.full},
          ],
          stream: false,
        );
      } catch (e) {
        score[pname]![name] = ['ERROR: $e'];
        stdout.writeln('  «$name» ERROR: $e');
        continue;
      }
      final out = raw.trim();
      final parsed = parseCorrectionJson(out);
      final fails = _scoreVerdict(parsed, probe, name);
      score[pname]![name] = fails;
      dump.writeln('\n«$pname|$name» expectMistakes=${probe.expectMistakes}'
          ' minExplanations=${probe.minExplanations}');
      dump.writeln('  IN : ${probe.full}');
      dump.writeln('  OUT: ${out.replaceAll('\n', ' ⏎ ')}');
      if (parsed != null) {
        for (var i = 0; i < parsed.explanations.length; i++) {
          dump.writeln('  EXP[${i + 1}]: ${parsed.explanations[i]}');
        }
      }
      dump.writeln('  FAILS: ${fails.isEmpty ? "none ✅" : fails.join(", ")}');
      stdout.writeln('  «$name» ${fails.isEmpty ? "✅" : "❌ ${fails.join(', ')}"}'
          '\n    IN : ${probe.full}'
          '\n    OUT: ${out.replaceAll('\n', ' ⏎ ')}');
    }
    stdout.writeln();
  }
  await dump.flush();
  await dump.close();

  stdout.writeln('\n════════ SCOREBOARD ════════');
  final ranking = <(String, int, int)>[];
  for (final entry in score.entries) {
    var pass = 0;
    for (final f in entry.value.values) {
      if (f.isEmpty) pass++;
    }
    ranking.add((entry.key, pass, entry.value.length));
    stdout.writeln(
        '${entry.key}: $pass/${entry.value.length} probes clean'
        '${pass == entry.value.length ? '  ★ WINNER' : ''}');
  }
  ranking.sort((a, b) => b.$2.compareTo(a.$2));
  stdout.writeln('\nRaw outputs written to $outFile');
  stdout.writeln('DONE-QC');
  await local.stop();
  exit(0);
}
