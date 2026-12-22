// Headless PC prompt evaluation for CustomDrill content tools.
//
// Compares the production prompt against candidate variants on the local
// model using the same word bank, and prints both raw replies and parsed
// results. Use it to choose prompts before editing custom_drill_prompts.dart.
//
//   dart run tool/custom_drill_prompt_eval.dart --url http://127.0.0.1:19090/v1 \
//       --kind dialogue --topics cooking,anime
//   ... --kind story --variant all
//   ... --kind word --variant all
//   ... --kind sentence --variant all
library;

import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_generator.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_prompts.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';

const Map<String, String> kBanks = {
  'family': '祖母、弟、夕食、手伝う、笑い声、思い出',
  'cooking': '包丁、レシピ、火加減、調味料、炒める、味見',
  'anime': '主人公、作画、考察、声優、展開、感動',
};

const String kCourseV1 = '''You are designing a sequential {target} course for a learner who speaks {native}.
Course topic: "{topic}" ({level} level).
Suggest {count} distinct lesson subtopics that belong in this course, ordered from concrete basics to richer conversation situations.
Rules:
- Each subtopic is a short NOUN PHRASE in {native} (1-4 words) naming an area of the topic, such as people, places, objects, activities or situations.
- Never write full sentences, commands or opinions like "I like...", "Watch...", "Good story".
- Cover different aspects of "{topic}", not four near-identical examples; never use "{topic}" itself or generic filler like "Introduction" or "Review".
Output ONLY a JSON array of {count} strings.
No numbering, no extra text, no markdown fences.''';

const String kDialogueV1 = '''You are writing a natural {target} conversation for a {level}-level learner who speaks {native}. Topic: "{topic}".
Write exactly 4 short lines between two {target}-speaking friends, A and B, in one specific moment related to "{topic}".
Plan the 4 turns so each line clearly reacts to the previous one:
1. A asks a concrete question about "{topic}".
2. B answers with a specific detail from experience, using 2-3 words from the bank.
3. A reacts to B's detail and asks a natural follow-up or shares a related detail.
4. B responds directly with a suggestion, plan or feeling that follows A's line.
Use only 2-4 words from this bank naturally; do not force every word: {words}
{avoid_block}
Keep each line short with simple beginner grammar and one main verb. End each line with normal punctuation.
Write each line on ONE line:
A: <{target} words separated by " / "> ||| <exact {native} translation>
B: ...
Write the {native} translation in {native} only. Join the tokens to form the {target} line.
{script_rules}
No numbering, no extra text.
{example}''';

const String kDialogueV2 = '''Write a tiny 4-line {target} chat between two friends, A and B, who are doing something concrete together related to "{topic}" ({level} level), for a learner who speaks {native}.
Give them a shared goal or situation (planning, shopping, cooking, watching, visiting, or solving a small problem), and make every line follow from the line before it. No random facts, no repeated "I like...".
Use 2-4 of these {target} words naturally; do not force all of them: {words}
{avoid_block}
Each line: short simple beginner grammar, one main verb, normal punctuation, exact {native} translation.
Format each line on ONE line:
A: <{target} words separated by " / "> ||| <exact {native} translation>
B: ...
{script_rules}
No extra text, no numbering.
{example}''';

const String kDialogueV3 = '''Imagine two {target}-speaking friends are chatting about "{topic}" ({level} level), for a learner who speaks {native}. Write exactly 4 short messages as ONE connected conversation in one specific moment:
1. A: start with a concrete question or comment about a specific part of "{topic}".
2. B: answer line 1 directly with a specific detail, experience or opinion.
3. A: react to line 2, then add a related detail or ask a natural follow-up about what B just said.
4. B: answer or respond directly to line 3 with a concrete suggestion, plan or feeling.
Each line must make sense only after reading the previous line; never write four separate example sentences or empty replies like "That is good".
Use 2-4 of these {target} words naturally; do not force every word: {words}
{avoid_block}
Short simple beginner grammar, one main verb per line, normal punctuation, exact {native} translation.
Write each line on ONE line:
A: <{target} words separated by " / "> ||| <exact {native} translation>
B: ...
Write the {native} translation in {native} only.
{script_rules}
No extra text, no numbering.
{example}''';

const String kDialogueV4 = '''Write a 4-line {target} conversation between two friends, A and B, about "{topic}" ({level} level), for a learner who speaks {native}.
A and B are in the middle of a real activity related to "{topic}" (for example preparing, watching, planning or solving something together). Make it a strict question-and-answer chain:
- A asks a specific question about what they are doing.
- B answers that exact question with a concrete detail using 1-2 words from the bank.
- A reacts to B's answer and asks one natural follow-up question.
- B answers the follow-up directly with a concrete action, plan or feeling.
Never change the subject, never give unrelated facts, never force all bank words.
Use 2-4 of these {target} words naturally: {words}
{avoid_block}
Simple beginner grammar, one main verb per line, normal punctuation, exact {native} translation.
Format:
A: <{target} words separated by " / "> ||| <exact {native} translation>
B: ...
{script_rules}
No extra text.
{example}''';

const String kDialogueV6 = '''Imagine two {target}-speaking friends are chatting about "{topic}" ({level} level), for a learner who speaks {native}. Write exactly 4 short messages as ONE connected conversation in one specific moment:
1. A: start with a concrete question or comment about a specific part of "{topic}".
2. B: answer line 1 directly with a specific detail, experience or opinion - if A asked a question, answer that exact question with a concrete fact, not a new subject.
3. A: react to line 2, then ask a natural follow-up about what B just said or add a related detail.
4. B: respond directly to line 3 with a concrete suggestion, plan or feeling.
Each line must make sense only after reading the previous line; never write four separate example sentences or empty replies like "That is good".
Use 2-4 of these {target} words naturally; do not force every word: {words}
{avoid_block}
Short simple beginner grammar, one main verb per line, normal punctuation, exact {native} translation.
Write each line on ONE line:
A: <{target} words separated by " / "> ||| <exact {native} translation>
B: ...
Write the {native} translation in {native} only.
{script_rules}
No extra text, no numbering.
{example}''';

const String kDialogueV5 = '''Imagine two {target}-speaking friends, A and B, are chatting about "{topic}" ({level} level), for a learner who speaks {native}. Write exactly 4 short lines of ONE connected exchange in one specific moment:
1. A asks a concrete question about a specific person, thing or action related to "{topic}".
2. B answers THAT SAME question directly with a concrete fact or experience. If A asks "who", name someone; if A asks "what", name a thing or action. Never change the subject or answer with empty praise.
3. A reacts briefly to B's answer, then asks a natural follow-up about what B just said.
4. B answers the follow-up directly with a concrete detail, plan or feeling.
Every line must depend on the line before it; four separate sentences about "{topic}" are not a conversation.
Use 2-4 of these {target} words naturally (at least one in B's answers; do not force all of them): {words}
{avoid_block}
Short simple beginner grammar, one main verb per line, normal punctuation, exact {native} translation.
Write each line on ONE line:
A: <{target} words separated by " / "> ||| <exact {native} translation>
B: ...
Write the {native} translation in {native} only.
{script_rules}
No extra text, no numbering.
{example}''';

const String kStoryV1 = '''Write a tiny 3-line {target} story about one person and one concrete event related to "{topic}" ({level} level), for a learner who speaks {native}.
Line 1: introduce the person, time or place and the activity.
Line 2: say what happened next - a specific action, problem or surprise - using 2-3 words from the bank.
Line 3: how the event ended or what the person felt.
The same person and event must run through all 3 lines; do not write three separate example sentences. Use only 2-4 words from this bank naturally, never force all of them: {words}
{avoid_block}
Simple beginner grammar, one verb per line, normal punctuation, exact {native} translation.
Write each line on ONE line: <{target} words separated by " / "> ||| <exact {native} translation>
Write the {native} translation in {native} only. Join the tokens to form the {target} line.
{script_rules}
No extra text, no numbering.
{example}''';

const String kStoryV2 = '''Write a 3-line first-person {target} mini-story about a real-feeling experience with "{topic}" ({level} level) for a {native} speaker.
Start by naming a time or place, continue with the main event using 2-3 words from the bank, and end with the result or a feeling.
Use 2-4 of these {target} words naturally; do not force every word: {words}
{avoid_block}
One continuous story, not disconnected sentences. Short simple beginner grammar, one verb per line, normal punctuation, exact {native} translation.
Format each line on ONE line: <{target} words separated by " / "> ||| <exact {native} translation>
Write the {native} translation in {native} only. Join the tokens to form the {target} line.
{script_rules}
No extra text, no numbering.
{example}''';

const String kStoryV3 = '''Write a 3-line first-person {target} mini-story about one concrete experience with "{topic}" ({level} level), for a {native} speaker.
Line 1: name a specific time or place and what the speaker started doing.
Line 2: say what happened next using a natural time/order connector (such as "then", "after that", or "so" in {target}) and 2-3 words from the bank.
Line 3: the result, ending or feeling about that same event.
Keep the same speaker and the same event through all 3 lines - one continuous little story, not three separate example sentences. Use only 2-4 words from this bank naturally; never force all of them: {words}
{avoid_block}
Short simple beginner grammar, one verb per line, normal punctuation, exact {native} translation.
Write each line on ONE line: <{target} words separated by " / "> ||| <exact {native} translation>
Write the {native} translation in {native} only.
{script_rules}
No extra text, no numbering.
{example}''';

const String kWordV1 = '''You are a native {target} speaker helping a learner who speaks {native} prepare for a real conversation about "{topic}".
Choose {count} {target} words or short phrases for that conversation. Include specific people, objects, actions and opinions - not generic words that fit any topic - and never use the topic word itself.
Include a mix of parts of speech: 2-3 nouns, at least 1 verb and 1-2 adjectives/adverbs/expressions.
{avoid_block}
Output ONLY a JSON array. Each item has 4 strings: [{target} word, reading, {native} translation, part of speech].
Part of speech: noun, verb, adjective, adverb, or expression.
Write the word in {target} and the translation in {native} only. The translation must be a real {native} meaning - never the word itself, its reading, or a transliteration.
The reading field is a pronunciation or reading guide (it may repeat the word).
{script_rules}
No duplicates, no extra text, no markdown fences.
{example}''';

const String kWordV2 = '''You are a native {target} speaker helping a {native}-speaking learner join a real conversation about "{topic}".
Pick {count} concrete, useful {target} words and short phrases they could actually say: at least one specific verb, one specific noun, one describing word and one natural short expression. Never use the topic word itself or generic filler.
{avoid_block}
Output ONLY a JSON array of 4-string items: [{target} word, reading, {native} translation, part of speech].
Part of speech: noun, verb, adjective, adverb, or expression.
Write the word in {target} and the translation in {native} only. The translation must be a real {native} meaning, never a reading or transliteration.
The reading field is a pronunciation or reading guide (it may repeat the word).
{script_rules}
No duplicates, no extra text, no markdown fences.
{example}''';

const String kWordPlainPipe = '''You are a native {target} speaker helping a learner who speaks {native} prepare for a real conversation about "{topic}".
Choose {count} useful {target} words or short phrases for that conversation. Include specific people, objects, actions and opinions — not generic filler — and never use the topic word itself.
Include a mix of parts of speech: 2–3 nouns, at least 1 verb and 1–2 adjectives/adverbs/expressions.
{avoid_block}
Write one entry per line as simple plain text — no JSON, no quotes, no markdown:
{target} word | reading | {native} translation | part of speech
Part of speech: noun, verb, adjective, adverb, or expression.
The translation must be the real, accurate {native} meaning of that exact {target} word or phrase — never a different word, never a reading, never a transliteration.
The reading is a pronunciation guide in {target} script (it may repeat the word).
{script_rules}
Write only the lines, no numbering, no extra text.''';

const String kWordPlainPipe3 = '''You are a native {target} speaker helping a learner who speaks {native} prepare for a real conversation about "{topic}".
Choose {count} useful {target} words or short phrases for that conversation. Include specific people, objects, actions and opinions — not generic filler — and never use the topic word itself.
Include a mix of parts of speech: 2–3 nouns, at least 1 verb and 1–2 adjectives/adverbs/expressions.
{avoid_block}
Write one entry per line as simple plain text — no JSON, no quotes, no markdown:
{target} word | {native} translation | part of speech
Part of speech: noun, verb, adjective, adverb, or expression.
The translation must be the real, accurate {native} meaning of that exact {target} word or phrase — never a different word, never a reading, never a transliteration.
{script_rules}
Write only the lines, no numbering, no extra text.''';

const String kWordPlainEquals = '''You are a native {target} speaker helping a learner who speaks {native} prepare for a real conversation about "{topic}".
Choose {count} useful {target} words or short phrases for that conversation. Include specific people, objects, actions and opinions — not generic filler — and never use the topic word itself.
Include a mix of parts of speech: 2–3 nouns, at least 1 verb and 1–2 adjectives/adverbs/expressions.
{avoid_block}
Write one entry per line as simple plain text — no JSON, no quotes, no markdown:
{target} word = {native} translation (part of speech)
Part of speech: noun, verb, adjective, adverb, or expression.
The translation must be the real, accurate {native} meaning of that exact {target} word or phrase — never a different word, never a reading, never a transliteration.
{script_rules}
Write only the lines, no numbering, no extra text.''';

const String kSentenceV1 = '''Imagine a {target}-speaking friend is texting a learner who speaks {native} about "{topic}" ({level} level). Write exactly {count} short {target} messages they might send in that conversation:
- one sharing a specific detail or experience
- one asking the learner's opinion or a question
- one recommending or suggesting something
- one reacting with an opinion
Use 2-3 of these {target} words naturally in each message (at least one from the list; do not force all of them): {words}
{context_block}
{avoid_block}
Make every message specific to "{topic}" - mention real details, people, things, actions, places or opinions. Avoid generic lines like "I like {topic}", "{topic} is interesting" or other empty praise such as "is amazing/fun". Do not repeat the same message pattern.
Keep every message short and natural with simple beginner grammar: one verb per sentence, no long clauses. The {native} translation must mean exactly the same as the {target} message.
Write each message on ONE line with two parts separated by " ||| ":
<{target} message with " / " between natural words> ||| <{native} translation>
Write the {native} translation in {native} only. Join the word tokens to form the {target} sentence.
{script_rules}
No numbering, no extra text, no explanation.
{example}''';

const String kSentenceV2 = '''A {target}-speaking friend is texting a {native}-speaking learner about "{topic}" ({level} level). Write {count} short messages that form one natural chat thread about a concrete moment or plan, not four unrelated sentences.
Cover a specific detail, a question to the learner, a suggestion and a reaction - each message should make sense after the previous one.
Use 2-3 of these {target} words naturally (at least one per message; do not force all of them): {words}
{context_block}
{avoid_block}
Be specific to "{topic}": real people, objects, actions, places or opinions. Never write "I like {topic}", "{topic} is interesting" or empty praise. Simple beginner grammar, one verb per message, exact {native} translation.
Write each message on ONE line: <{target} words separated by " / "> ||| <{native} translation>
Write the {native} translation in {native} only.
{script_rules}
No numbering, no extra text.
{example}''';

Future<void> main(List<String> args) async {
  String? url;
  var kind = 'dialogue';
  var variant = 'all';
  var topics = <String>['cooking', 'anime'];
  var targetCode = 'ja';
  var nativeCode = 'en';
  var wordsOverride = '';
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--url':
        url = args[++i];
      case '--kind':
        kind = args[++i];
      case '--variant':
        variant = args[++i];
      case '--topics':
        topics = args[++i].split(',').map((t) => t.trim()).toList();
      case '--target':
        targetCode = args[++i];
      case '--native':
        nativeCode = args[++i];
      case '--words':
        wordsOverride = args[++i];
      default:
        stderr.writeln('Unknown arg ${args[i]}');
        exit(2);
    }
  }
  if (url == null) {
    stderr.writeln('Pass --url http://127.0.0.1:PORT/v1');
    exit(2);
  }
  final client = LlmClient(baseUrl: url, streaming: false);
  final pairLanguageTarget = LanguagePair.nameOf(targetCode);
  final pairLanguageNative = LanguagePair.nameOf(nativeCode);

  final templates = <String, String>{
    'control': switch (kind) {
      'dialogue' => customDrillDialoguePrompt,
      'story' => customDrillStoryPrompt,
      'word' => customDrillWordPrompt,
      'sentence' => customDrillSentencePrompt,
      'course' => customDrillCoursePrompt,
      _ => '',
    },
    'v1': switch (kind) {
      'course' => kCourseV1,
      'dialogue' => kDialogueV1,
      'story' => kStoryV1,
      'word' => kWordV1,
      'sentence' => kSentenceV1,
      _ => '',
    },
    'v2': switch (kind) {
      'dialogue' => kDialogueV2,
      'story' => kStoryV2,
      'word' => kWordV2,
      'sentence' => kSentenceV2,
      _ => '',
    },
    'v3': switch (kind) {
      'dialogue' => kDialogueV3,
      'story' => kStoryV3,
      'word' => kWordPlainPipe,
      _ => '',
    },
    'v4': switch (kind) {
      'dialogue' => kDialogueV4,
      'word' => kWordPlainPipe3,
      _ => '',
    },
    'v5': switch (kind) {
      'dialogue' => kDialogueV5,
      'word' => kWordPlainEquals,
      _ => '',
    },
    'v6': switch (kind) {
      'dialogue' => kDialogueV6,
      _ => '',
    },
  };
  final chosen = variant == 'all'
      ? templates.keys.toList()
      : variant.split(',').map((v) => v.trim()).toList();

  for (final name in chosen) {
    final template = templates[name];
    if (template == null) {
      stderr.writeln('Unknown variant $name');
      exit(2);
    }
    for (final topic in topics) {
      final sw = Stopwatch()..start();
      final words = wordsOverride.isNotEmpty
          ? wordsOverride
          : (kBanks[topic] ?? '');
      String system;
      String user = topic;
      if (kind == 'course') {
        system = fillCustomDrillCoursePrompt(
          template,
          nativeLanguage: pairLanguageNative,
          targetLanguage: pairLanguageTarget,
          topic: topic,
          level: 'easy',
          count: 4,
        );
      } else if (kind == 'word') {
        system = fillCustomDrillWordPrompt(
          template,
          nativeLanguage: pairLanguageNative,
          targetLanguage: pairLanguageTarget,
          targetCode: targetCode,
          nativeCode: nativeCode,
          topic: topic,
          level: 'easy',
          count: 6,
        );
      } else if (kind == 'sentence') {
        system = fillCustomDrillSentencePrompt(
          template,
          nativeLanguage: pairLanguageNative,
          targetLanguage: pairLanguageTarget,
          targetCode: targetCode,
          nativeCode: nativeCode,
          topic: topic,
          level: 'easy',
          words: words,
          count: 4,
        );
      } else if (kind == 'dialogue') {
        system = fillCustomDrillDialoguePrompt(
          template,
          nativeLanguage: pairLanguageNative,
          targetLanguage: pairLanguageTarget,
          targetCode: targetCode,
          nativeCode: nativeCode,
          topic: topic,
          level: 'easy',
          words: words,
          count: 4,
        );
      } else {
        system = fillCustomDrillStoryPrompt(
          template,
          nativeLanguage: pairLanguageNative,
          targetLanguage: pairLanguageTarget,
          targetCode: targetCode,
          nativeCode: nativeCode,
          topic: topic,
          level: 'easy',
          words: words,
          count: 3,
        );
      }
      try {
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': user},
          ],
          stream: false,
          temperature: kind == 'word' ? 0.15 : 0.5,
          maxTokens: kind == 'word' ? 650 : 620,
        );
        stdout.writeln(
          '=== $kind/$name topic="$topic" ${sw.elapsedMilliseconds}ms ===',
        );
        stdout.writeln(raw.trim());
        switch (kind) {
          case 'word':
            final parsed = parseCustomDrillWords(
              raw,
              targetLang: targetCode,
              nativeLang: nativeCode,
            );
            stdout.writeln(
              'PARSED ${parsed.length}: ${parsed.map((w) => '${w.word}=${w.meaning}(${w.pos})').join(', ')}',
            );
          case 'sentence':
            final parsed = parseCustomDrillSentences(
              raw,
              targetLang: targetCode,
              nativeLang: nativeCode,
            );
            stdout.writeln('PARSED ${parsed.length} sentences');
          case 'dialogue':
            final parsed = parseCustomDrillDialogue(
              raw,
              targetLang: targetCode,
              nativeLang: nativeCode,
            );
            stdout.writeln(
              'PARSED ${parsed?.lines.length ?? 0} dialogue lines',
            );
          case 'story':
            final parsed = parseCustomDrillStory(
              raw,
              targetLang: targetCode,
              nativeLang: nativeCode,
            );
            stdout.writeln('PARSED ${parsed?.lines.length ?? 0} story lines');
          case 'course':
            final parsed = parseCustomDrillCourseTopics(
              raw,
              topic: topic,
              limit: 4,
            );
            stdout.writeln('PARSED ${parsed.length}: ${parsed.join(' | ')}');
        }
        stdout.writeln('');
      } catch (e) {
        stdout.writeln('=== $kind/$name topic="$topic" ERROR $e ===');
      }
    }
  }
}

String _usage() {
  stderr.writeln('Unknown --kind');
  exit(2);
}
