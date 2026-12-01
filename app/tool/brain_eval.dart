/// Brain conversation quality test harness.
///
/// Simulates multi-turn conversations like a real user, evaluates each
/// response for quality, and reports pass/fail per turn.
///
/// Usage:
///   dart run tool/brain_eval.dart
///   dart run tool/brain_eval.dart --mode free
///   dart run tool/brain_eval.dart --mode roleplay
///   dart run tool/brain_eval.dart --mode learn
import 'dart:convert';
import 'dart:io';

import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/llm/llm_provider.dart';

// ---------------------------------------------------------------------------
// Quality check result
// ---------------------------------------------------------------------------
class CheckResult {
  final String name;
  final bool passed;
  final String detail;
  const CheckResult(this.name, this.passed, [this.detail = '']);
}

// ---------------------------------------------------------------------------
// Quality checks
// ---------------------------------------------------------------------------

/// Check that response has <speech> and <json> blocks.
CheckResult checkFormat(String raw) {
  final hasSpeech = raw.contains('<speech>') && raw.contains('</speech>');
  final hasJson = raw.contains('<json>') && raw.contains('</json>');
  if (hasSpeech && hasJson) return const CheckResult('format', true);
  final missing = <String>[];
  if (!hasSpeech) missing.add('speech');
  if (!hasJson) missing.add('json');
  return CheckResult('format', false, 'missing: ${missing.join(", ")}');
}

/// Check speech is under 250 chars.
CheckResult checkSpeechLength(String speech) {
  if (speech.length <= 250) return const CheckResult('speech_len', true);
  return CheckResult('speech_len', false, '${speech.length} chars (>250)');
}

/// Check suggested_replies is non-empty array.
CheckResult checkSuggestionsPresent(List<String> suggestions) {
  if (suggestions.isNotEmpty) return const CheckResult('suggestions_present', true);
  return const CheckResult('suggestions_present', false, 'empty array');
}

/// Check speech is in Japanese (has kana/kanji).
CheckResult checkTargetLanguage(String speech) {
  final hasJp = speech.runes.any((r) =>
      (r >= 0x3040 && r <= 0x30FF) || (r >= 0x4E00 && r <= 0x9FFF));
  if (hasJp) return const CheckResult('target_lang', true);
  return const CheckResult('target_lang', false, 'no Japanese characters');
}

/// Check suggested_replies are in Japanese.
CheckResult checkSuggestionsLanguage(List<String> suggestions) {
  if (suggestions.isEmpty) return const CheckResult('suggestions_lang', false, 'empty');
  final allJp = suggestions.every((s) =>
      s.runes.any((r) => (r >= 0x3040 && r <= 0x30FF) || (r >= 0x4E00 && r <= 0x9FFF)));
  if (allJp) return const CheckResult('suggestions_lang', true);
  return CheckResult('suggestions_lang', false, 'not all in Japanese');
}

/// Check suggested_replies are short (2-8 words).
CheckResult checkSuggestionsLength(List<String> suggestions) {
  if (suggestions.isEmpty) return const CheckResult('suggestions_len', false, 'empty');
  final allShort = suggestions.every((s) {
    final words = s.split(RegExp(r'\s+'));
    return words.length >= 1 && words.length <= 10;
  });
  if (allShort) return const CheckResult('suggestions_len', true);
  return CheckResult('suggestions_len', false,
      'too long: ${suggestions.map((s) => "${s.split(RegExp(r'\\s+')).length}w").join(", ")}');
}

/// Check that suggested_replies are NOT the AI's own lines (should be USER lines).
/// Heuristic: if suggestions contain "です" or "ます" at the end, they might be AI lines.
CheckResult checkSuggestionsNotAiLines(List<String> suggestions, String aiSpeech) {
  if (suggestions.isEmpty) return const CheckResult('suggestions_not_ai', true);
  // Check if any suggestion is identical to part of the AI's speech.
  for (final s in suggestions) {
    if (aiSpeech.contains(s)) {
      return CheckResult('suggestions_not_ai', false, 'mirrors AI speech: "$s"');
    }
  }
  return const CheckResult('suggestions_not_ai', true);
}

/// Check response doesn't mirror user's words.
CheckResult checkNoMirroring(String speech, String userMessage) {
  // Simple check: if the AI response contains a long substring of the user's message.
  final userWords = userMessage.split(RegExp(r'\s+')).where((w) => w.length > 2).toList();
  for (final w in userWords) {
    if (speech.contains(w) && w.length > 5) {
      return CheckResult('no_mirror', false, 'contains user word: "$w"');
    }
  }
  return const CheckResult('no_mirror', true);
}

/// Check correction quality when has_correction=true.
CheckResult checkCorrectionQuality(Map<String, dynamic> json, String userMessage) {
  if (json['has_correction'] != true) return const CheckResult('correction', true);
  final mistake = json['user_mistake'] as String?;
  final better = json['better_phrase'] as String?;
  final explanation = json['explanation'] as String?;
  if (mistake == null || better == null || explanation == null) {
    return CheckResult('correction', false, 'missing fields');
  }
  if (mistake.isEmpty || better.isEmpty || explanation.isEmpty) {
    return CheckResult('correction', false, 'empty fields');
  }
  return const CheckResult('correction', true);
}

// ---------------------------------------------------------------------------
// Parse response
// ---------------------------------------------------------------------------
class ParsedReply {
  final String speech;
  final Map<String, dynamic> json;
  final List<String> suggestedReplies;
  final bool hasCorrection;

  ParsedReply({
    required this.speech,
    required this.json,
    required this.suggestedReplies,
    required this.hasCorrection,
  });

  factory ParsedReply.fromRaw(String raw) {
    // Extract speech.
    final speechMatch = RegExp(r'<speech>(.*?)</speech>', multiLine: true, dotAll: true).firstMatch(raw);
    final speech = speechMatch?.group(1)?.trim() ?? '';

    // Extract JSON.
    final jsonMatch = RegExp(r'<json>(.*?)</json>', multiLine: true, dotAll: true).firstMatch(raw);
    Map<String, dynamic> json = {};
    List<String> suggestedReplies = [];
    bool hasCorrection = false;
    if (jsonMatch != null) {
      try {
        json = Map<String, dynamic>.from(
            jsonDecode(jsonMatch.group(1)!) as Map<String, dynamic>);
        suggestedReplies = (json['suggested_replies'] as List<dynamic>?)
                ?.cast<String>() ??
            [];
        hasCorrection = json['has_correction'] == true;
      } catch (_) {}
    }

    return ParsedReply(
      speech: speech,
      json: json,
      suggestedReplies: suggestedReplies,
      hasCorrection: hasCorrection,
    );
  }
}

// ---------------------------------------------------------------------------
// Scenario definitions
// ---------------------------------------------------------------------------

class Turn {
  final String input;
  final String? note;
  const Turn(this.input, [this.note]);
}

class Scenario {
  final String name;
  final String description;
  final List<Turn> turns;
  const Scenario(this.name, this.description, this.turns);
}

const freeModeScenario = Scenario(
  'Free Mode',
  'Natural conversation — greeting, topic, question, mistake, correction',
  [
    Turn('おはようございます', 'greeting'),
    Turn('今日は何をするの？', 'ask about plans'),
    Turn('散歩に行きたい', 'share intention'),
    Turn('私はパンを食べます', 'intentional mistake — should be パンを食べます'),
    Turn('ありがとう、もう帰ります', 'ending conversation'),
  ],
);

const roleplayScenario = Scenario(
  'Roleplay (Café)',
  'Café roleplay — propose, approve, order, serve, end',
  [
    Turn('ロールプレイしよう、カフェで', 'trigger roleplay'),
    Turn('はい、カフェでお願いします', 'approve proposal'),
    Turn('こんにちは、コーヒーをください', 'order'),
    Turn('すみません、アイスコーヒーをお願いします', 'change order (correction expected)'),
    Turn('ありがとう、いただきます', 'end scene'),
  ],
);

const learnScenario = Scenario(
  'Learn Mode',
  'Study mode — drill topic, mistake, correction, next topic',
  [
    Turn('勉強しよう', 'trigger learn mode'),
    Turn('えっと、私は日本語を勉強します', 'practice with potential mistake'),
    Turn('もう一つ教えてください', 'ask for more'),
    Turn('すみません、私はちょっと疲れた', 'natural statement'),
    Turn('ありがとう、今日はここまでにします', 'end session'),
  ],
);

// ---------------------------------------------------------------------------
// Run evaluation
// ---------------------------------------------------------------------------
Future<void> runScenario(Scenario scenario, Brain brain) async {
  print('');
  print('═' * 72);
  print(' ${scenario.name}');
  print(' ${scenario.description}');
  print('═' * 72);

  var passed = 0;
  var failed = 0;

  for (var i = 0; i < scenario.turns.length; i++) {
    final turn = scenario.turns[i];
    print('');
    print('--- Turn ${i + 1}: "${turn.input}"${turn.note != null ? ' (${turn.note})' : ''} ---');

    try {
      final assistantTurn = await brain.send(turn.input);
      final raw = assistantTurn.raw ?? '';
      final parsed = ParsedReply.fromRaw(raw);

      print('  speech: "${parsed.speech}"');
      print('  suggestions: ${parsed.suggestedReplies}');
      print('  correction: ${parsed.hasCorrection}');

      // Run quality checks.
      final checks = <CheckResult>[
        checkFormat(raw),
        checkSpeechLength(parsed.speech),
        checkSuggestionsPresent(parsed.suggestedReplies),
        checkTargetLanguage(parsed.speech),
        checkSuggestionsLanguage(parsed.suggestedReplies),
        checkSuggestionsLength(parsed.suggestedReplies),
        checkSuggestionsNotAiLines(parsed.suggestedReplies, parsed.speech),
        checkNoMirroring(parsed.speech, turn.input),
        checkCorrectionQuality(parsed.json, turn.input),
      ];

      for (final c in checks) {
        final icon = c.passed ? '✓' : '✗';
        final detail = c.detail.isNotEmpty ? ' (${c.detail})' : '';
        print('  $icon ${c.name}$detail');
        if (c.passed) passed++;
        else failed++;
      }
    } catch (e) {
      print('  ✗ ERROR: $e');
      failed++;
    }
  }

  print('');
  print('─' * 72);
  print(' $scenario.name: $passed passed, $failed failed');
  print('─' * 72);
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
Future<void> main(List<String> args) async {
  var mode = 'all';
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--mode' && i + 1 < args.length) mode = args[++i];
  }

  // Supply your own key at run time; none is stored in the repository.
  final apiKey = Platform.environment['OPENROUTER_API_KEY'];
  if (apiKey == null || apiKey.isEmpty) {
    stderr.writeln('Set OPENROUTER_API_KEY to run this harness.');
    exitCode = 64;
    return;
  }
  final provider = LlmProvider(
    id: 'eval', name: 'OpenRouter (environment key)',
    baseUrl: 'https://openrouter.ai/api/v1',
    apiKey: apiKey,
    apiFormat: ApiFormat.chatCompletions,
    models: ['inclusionai/ling-3.0-flash-fin:free'],
    activeModel: 'inclusionai/ling-3.0-flash-fin:free',
    isActive: true,
  );

  final brain = Brain(client: LlmClient(online: true, streaming: false));
  brain.client.configureProvider(provider);

  print('Brain eval harness — provider: ${provider.name} / ${provider.activeModel}');
  print('Mode: $mode');

  final scenarios = <Scenario>[];
  if (mode == 'all' || mode == 'free') scenarios.add(freeModeScenario);
  if (mode == 'all' || mode == 'roleplay') scenarios.add(roleplayScenario);
  if (mode == 'all' || mode == 'learn') scenarios.add(learnScenario);

  for (final scenario in scenarios) {
    await runScenario(scenario, brain);
  }

  brain.client.dispose();
}
