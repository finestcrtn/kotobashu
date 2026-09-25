// Headless prompt-measurement for the two hidden roleplay tool calls.
//
// Boots the local model (same pipeline as chat_cli) and runs EVERY prompt
// variant over labeled user messages with KNOWN ground-truth answers, then
// prints per-variant accuracy so the best prompt can be wired into
// lib/src/core/brain/roleplay/tool_prompts.dart (approvalToolPrompt /
// createSettingToolPrompt).
//
// Usage:
//   dart run tool/roleplay_eval.dart
//   dart run tool/roleplay_eval.dart --approve B --setting C   # subset only
//   dart run tool/roleplay_eval.dart --model /path/to/model.gguf
import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_tools.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';
import 'package:kotoba/src/core/brain/roleplay/tool_prompts.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

/// Same dev shortcut as chat_cli.dart: the already-downloaded GGUF.
const _devModelPath =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';

const _toolTemp = 0.2;

// ── Labeled approval set: does the message approve the proposed scenario? ──
const _approvals = <(String, bool)>[
  ('yes', true),
  ('ok', true),
  ('go', true),
  ('good', true),
  ('sure', true),
  ("yes, let's do it", true),
  ("ok let's go", true),
  ("sounds good, let's start", true),
  ('go ahead', true),
  ('yes I like it!', true),
  ('perfect', true),
  ("let's go", true),
  ('sure, start', true),
  ('yes please', true),
  ("great, let's begin", true),
  ('OK!', true),
  ('いいよ', true),
  ('I approve', true),
  ('cafe', false),
  ('airport', false),
  ("let's do an airport instead", false),
  ('how about a train station', false),
  ("let's roleplay a divorcing couple", false),
  ('what about a pharmacy?', false),
  ('I want to do a doctor visit', false),
  ("let's pretend we're on a plane", false),
  ('how about astronauts in space?', false),
  ('a bank heist would be fun', false),
  ("let's do a bookstore, you're the clerk", false),
  ('we could do a business meeting', false),
  ("let's go to a museum", false),
  ('take a taxi scene', false),
  ('hotel', false),
  ("let's do a sushi restaurant", false),
];

// ── Labeled create-setting set: expected tokens per key (any works). ──
class _Expect {
  const _Expect(this.message, this.setting, this.llmRole, this.userRole);

  final String message;
  final List<String> setting; // acceptable tokens (normalized contains)
  final List<String> llmRole;
  final List<String> userRole;
}

/// Fixed "proposed scenario" injected into approval variant D — the answer's
/// ground truth is independent of what was proposed, so one probe suffices.
const _probeScenario = RpScenario(
  setting: 'taxi',
  llmRole: 'taxi driver',
  userRole: 'passenger',
  settingDescription: 'a passenger gets into the taxi',
);

const _settings = <_Expect>[
  _Expect(
      "let's do a cafe, you're the barista and I'm the customer",
      ['cafe'], ['barista'], ['customer']),
  _Expect(
      'let\'s roleplay at the airport, you are the pilot and I am the passenger',
      ['airport'], ['pilot'], ['passenger']),
  _Expect(
      "let's do a hospital, you'll be the doctor and I'm the patient",
      ['hospital'], ['doctor'], ['patient']),
  _Expect(
      "we're on a train, you're the conductor and I'm a passenger",
      ['train'], ['conductor'], ['passenger']),
  _Expect(
      "let's do a police station, you are the officer and I'm the witness",
      ['police'], ['officer'], ['witness']),
  // Role inference cases (the model must invent the app role / complete roles):
  _Expect(
      "let's pretend we're in a restaurant and I'm ordering",
      ['restaurant'], ['waiter', 'staff', 'chef'], ['customer', 'guest', 'diner']),
  _Expect(
      'how about a job interview, you ask me the questions',
      ['job interview', 'interview'], [
        'interviewer', 'manager', 'boss', 'recruiter'
      ], ['candidate', 'interviewee']),
  _Expect(
      "let's do a bakery, I'm the customer",
      ['bakery'], ['baker', 'seller', 'shopkeeper', 'clerk'], ['customer']),
  _Expect(
      'a taxi, you drive and I\'m the passenger',
      ['taxi', 'cab'], ['driver', 'chauffeur'], ['passenger']),
];

String _fold(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

bool _matches(String value, List<String> tokens) {
  final v = _fold(value);
  if (v.isEmpty) return false;
  for (final t in tokens) {
    final n = _fold(t);
    if (v.contains(n) || n.contains(v)) return true;
  }
  return false;
}

Future<String> _raw(LlmClient client, String prompt, String message) async {
  final saved = client.temperature;
  client.temperature = _toolTemp;
  try {
    return (await client.chatCompletion(
      messages: [
        {'role': 'system', 'content': prompt},
        {'role': 'user', 'content': message},
      ],
      stream: false,
    )).trim();
  } finally {
    client.temperature = saved;
  }
}

void _usage() {
  stderr.writeln(
      'Usage: dart run tool/roleplay_eval.dart [--approve A,B,C,D] '
      '[--setting A,B,C,D] [--model path.gguf]');
  exit(2);
}

Future<void> main(List<String> args) async {
  List<String> approveOnly = const [];
  List<String> settingOnly = const [];
  var modelPath = _devModelPath;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--approve':
        if (i + 1 >= args.length) _usage();
        approveOnly = args[++i].split(',').map((s) => s.trim()).toList();
      case '--setting':
        if (i + 1 >= args.length) _usage();
        settingOnly = args[++i].split(',').map((s) => s.trim()).toList();
      case '--model':
        if (i + 1 >= args.length) _usage();
        modelPath = args[++i];
      default:
        _usage();
    }
  }
  for (final name in approveOnly) {
    if (!approvalPromptVariants.containsKey(name)) _usage();
  }
  for (final name in settingOnly) {
    if (!createSettingPromptVariants.containsKey(name)) _usage();
  }

  if (!File(modelPath).existsSync()) {
    stderr.writeln('model not found: $modelPath');
    exit(2);
  }

  final local = LocalLlmService();
  final baseUrl = await local.start(
    modelPath: modelPath,
    contextSize: 4096,
    threads: Platform.numberOfProcessors > 4
        ? Platform.numberOfProcessors - 2
        : Platform.numberOfProcessors,
  );
  stdout.writeln('LOCAL SERVER: $baseUrl\n');

  final client = LlmClient(
    baseUrl: baseUrl,
    model: modelPath.split('/').last.replaceAll('.gguf', ''),
    streaming: false,
  );

  final approveVariants = approveOnly.isNotEmpty
      ? {for (final n in approveOnly) n: approvalPromptVariants[n]!}
      : approvalPromptVariants;
  final settingVariants = settingOnly.isNotEmpty
      ? {for (final n in settingOnly) n: createSettingPromptVariants[n]!}
      : createSettingPromptVariants;

  // ── Approval eval ──
  stdout.writeln('════════ APPROVAL CLASSIFICATION ════════');
  String? bestApprove;
  var bestApproveScore = -1;
  final approveResults = <String, int>{};
  for (final entry in approveVariants.entries) {
    final name = entry.key;
    final prompt = entry.value;
    var correct = 0;
    var unparsed = 0;
    final misses = <String>[];
    for (final (msg, expected) in _approvals) {
      final filled = prompt
          .replaceAll('{setting}', _probeScenario.setting)
          .replaceAll('{llm_role}', _probeScenario.llmRole)
          .replaceAll('{user_role}', _probeScenario.userRole)
          .replaceAll('{message}', msg);
      final raw = await _raw(client, filled, msg);
      final got = RoleplayTools.parseApprovalVerdict(raw);
      if (got == expected) {
        correct++;
      } else {
        unparsed += got == null ? 1 : 0;
        misses.add('«$msg» expected=$expected got=$got raw=«$raw»');
      }
      stdout.writeln(
          '  APPROVE[$name] «$msg» → $got (expected $expected)');
    }
    final score = correct - unparsed; // common-sense tiebreak: prefer parsable
    approveResults[name] = correct;
    stdout.writeln('  ── APPROVE[$name]: $correct/${_approvals.length} '
        '(${100 * correct ~/ _approvals.length}%) unparsed=$unparsed');
    for (final m in misses) {
      stdout.writeln('       ✗ $m');
    }
    if (score > bestApproveScore) {
      bestApproveScore = score;
      bestApprove = name;
    }
  }

  // ── Create-setting eval ──
  stdout.writeln();
  stdout.writeln('════════ CREATE-SETTING EXTRACTION ════════');
  String? bestSetting;
  var bestSettingKeys = -1;
  final settingResults = <String, int>{};
  for (final entry in settingVariants.entries) {
    final name = entry.key;
    final prompt = entry.value;
    var keyHits = 0;
    var totalKeys = _settings.length * 4;
    var nullExtractions = 0;
    final misses = <String>[];
    for (final expect in _settings) {
      final raw = await _raw(client, prompt, expect.message);
      final sc = RoleplayTools.parseScenarioJson(raw);
      if (sc == null) {
        nullExtractions++;
        misses.add('«${expect.message}» → NULL raw=«$raw»');
        continue;
      }
      final okSetting = _matches(sc.setting, expect.setting);
      final okLlm = _matches(sc.llmRole, expect.llmRole);
      final okUser = _matches(sc.userRole, expect.userRole);
      final okDesc = sc.settingDescription.trim().isNotEmpty;
      if (okSetting) keyHits++;
      if (okLlm) keyHits++;
      if (okUser) keyHits++;
      if (okDesc) keyHits++;
      final parts = <String>[
        if (!okSetting) 'setting=«${sc.setting}»',
        if (!okLlm) 'llm_role=«${sc.llmRole}»',
        if (!okUser) 'user_role=«${sc.userRole}»',
        if (!okDesc) 'desc empty',
      ];
      stdout.writeln(
          '  SETTING[$name] «${expect.message}» → ${sc.setting}|${sc.llmRole}|${sc.userRole}|${sc.settingDescription}');
      if (parts.isNotEmpty) {
        misses.add('«${expect.message}» ${parts.join(' ')} raw=«$raw»');
      }
    }
    final score = keyHits - nullExtractions * 2;
    settingResults[name] = keyHits;
    stdout.writeln('  ── SETTING[$name]: $keyHits/$totalKeys keys '
        '(${100 * keyHits ~/ totalKeys}%) nulls=$nullExtractions');
    for (final m in misses) {
      stdout.writeln('       ✗ $m');
    }
    if (score > bestSettingKeys) {
      bestSettingKeys = score;
      bestSetting = name;
    }
  }

  await local.stop();

  stdout.writeln();
  stdout.writeln('════════ SUMMARY ════════');
  for (final e in approveResults.entries) {
    stdout.writeln('  APPROVE ${e.key}: ${e.value}/${_approvals.length}');
  }
  stdout.writeln('  BEST APPROVE VARIANT: $bestApprove → set approvalToolPrompt');
  for (final e in settingResults.entries) {
    stdout.writeln('  SETTING ${e.key}: ${e.value}/${_settings.length * 4} keys');
  }
  stdout.writeln(
      '  BEST SETTING VARIANT: $bestSetting → set createSettingToolPrompt');
}