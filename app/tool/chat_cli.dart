// Headless conversation driver — makes the app testable WITHOUT the GUI.
//
// Talks to the SAME pipeline the app uses (LocalLlmService llama-server →
// Brain.send() with the master.md system prompt → parse/sanitize), over
// MULTIPLE turns with prior context flowing through — exactly like pressing the
// speak button in the real app, but from a terminal. Prints for each turn the
// raw LLM reply (so "suggested_reply" is visible), the exact TTS input, the
// suggestion(s), and a PASS/FAIL verdict. Ends with summary stats.
//
// Built-in user-like scripts (context + follow-ups, like a real conversation):
//   casual   — idle small talk (greeting → bored → movies → follow-up)
//   practice — trying out new phrases / asking how to say things
//
// Roleplay-mode E2E (headless):
//   --rp                          run the full manual-roleplay flow
//   --rp-reply "yes, go"          user's reply after the intro (default approve)
//   --rp-reply "let's do an airport, you're the pilot"  → suggestion path
//   --rp-scenario 3               which scenario index to start from (default 0)
//   --rp-follow "text"            second real turn (default: a Japanese line)
//
// Usage:
//   dart run tool/chat_cli.dart
//   dart run tool/chat_cli.dart --script practice
//   dart run tool/chat_cli.dart --msg "what's up" --n 2
//   dart run tool/chat_cli.dart --model gemma-4-e4b
//
// --model takes a catalogue id (gemma-4-e4b | gemma-4-e2b | lfm2.5-1.2b),
// not a path, so this tool and the app always agree on what a model is.
// KOTOBA_MODEL does the same thing for a shell session.
//   dart run tool/chat_cli.dart --refs /path/to/references   (master.md dir)
//   dart run tool/chat_cli.dart --rp --rp-reply "yes, go"
import 'dart:io';

import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_mode.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_tools.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';
import 'package:kotoba/src/core/brain/suggest_reply.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

/// Same dev shortcut as chat_page.dart: the already-downloaded GGUF.
/// Which model to run: `--model <id>` if given, else `KOTOBA_MODEL`, else the
/// catalogue default. An unknown id is an error, not a silent fallback — this
/// tool exists to measure prompts, and quietly running a different model than
/// asked for would make every measurement a lie.
String? _pickModelId(List<String> args) {
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--model' && i + 1 < args.length) return args[i + 1];
  }
  final env = Platform.environment['KOTOBA_MODEL'];
  if (env != null && env.trim().isNotEmpty) return env.trim();
  return LocalModelCatalog.fallback.id;
}

/// Absolute path of the selected model, or null when it is not on disk.
String? _resolveModel(String? id) {
  final known = LocalModelCatalog.byId(id);
  if (known == null && id != null) {
    print('Unknown model id "$id". Known: '
        '${LocalModelCatalog.all.map((m) => m.id).join(', ')}');
    exit(2);
  }
  return LocalModelCatalog.locate(LocalModelCatalog.resolveId(id));
}

/// Realistic, user-like conversation scripts. Each turn is a new user message;
/// Brain keeps the full history (same as the app's session).
const _scripts = <String, List<String>>{
  'casual': [
    "what's up",
    "not much, just bored. what about you?",
    "I watched Inception yesterday, have you seen it?",
    "the ending is wild. do you think his top was still spinning?",
    "haha fair enough. any fun facts you know?",
  ],
  'practice': [
    "hi! I want to practice speaking with you",
    "how would I say \"I'm hungry\" naturally?",
    "what's a polite way to decline an invitation?",
    "and how do I ask someone what they do for a living?",
  ],
  // Regression script: the exact multi-turn roleplay that used to degenerate
  // into the model repeating its own first line ("Let's pick a fun roleplay…")
  // instead of starting the skit. Catches lost-context / repetition bugs.
  'roleplay': [
    "let's roleplay a skit in Japanese. real life like conversation. in your "
        "next reply you MUST do the following one by one in ENGLISH:1. You must "
        "pick a random real life like roleplay scenario.2. You must introduce "
        "the scenario and assign roles: you say what role you will play and "
        "what role I will play.  3. You must ask if this is good for me or I "
        "want another scenario.all of these 3 steps MUST be executed, never "
        "skip any of it. If I aprove the scenario in my next reply - you start "
        "the roleplay by saying the first line acting the role in JAPANESE.  "
        "if I do not aprove in my next reply I will suggest my own topic and "
        "you start the roleplay by saying the first line of that scenario  in "
        "JAPANESE. you always must act your role when roleplay started. the "
        "roleplay skit istelf MUST be in Japanese fully. the skit preparation "
        "is in English.",
    'ok, start',
    'yes, I approve. now begin the skit',
    'begin!',
  ],
};

String _home() => Platform.environment['HOME'] ?? '';

void _usage() {
  stderr.writeln('Usage: dart run tool/chat_cli.dart '
      '[--script casual|practice|roleplay] [--msg "text"] [--n turns] '
      '[--model path.gguf] [--refs dir] '
      '[--rp] [--rp-reply "text"] [--rp-scenario N] [--rp-follow "text"]');
  exit(2);
}

/// Lower-folds text (case + punctuation stripped) so near-verbatim repeats of
/// an earlier line are detectable regardless of added filler words.
String _fold(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

bool _repeatsEarlier(String candidate, List<String> earlier) {
  final nc = _fold(candidate);
  if (nc.length < 10) return false;
  for (final prev in earlier) {
    final np = _fold(prev);
    if (np.length < 10) continue;
    if (nc == np) return true;
    if (nc.contains(np) && np.length >= 15) return true;
    if (np.contains(nc) && nc.length >= 15) return true;
  }
  return false;
}

bool _speechIsClean(String s) {
  if (s.trim().isEmpty) return false;
  if (s.contains('{') || s.contains('}')) return false;
  if (s.contains('"')) return false;
  if (s.contains(r'\')) return false;
  if (s.contains('reply')) return false;
  if (s.contains('<speech>') || s.contains('<json>')) return false;
  return true;
}

/// Full manual-roleplay E2E, headless: intro (no LLM) → user reply → hidden
/// tool calls → roleplay initiator as the REAL first user message → follow-up
/// turn proving context flows. Deterministic via a single-scenario pool.
Future<int> _runRoleplayE2E(
  LlmClient client,
  Brain brain,
  String refsDir,
  String rpReply,
  int rpScenarioIndex,
  String rpFollow,
  String suggestSys,
) async {
  final pool = await loadScenarios(refsDir);
  if (pool.isEmpty) {
    stdout.writeln('NO SCENARIOS: references/scenarios.jsonl missing in $refsDir');
    return 2;
  }
  final controller = RoleplayModeController(
    tools: RoleplayTools(client),
    scenarios: () async => [pool[rpScenarioIndex % pool.length]],
  );

  final intro = await controller.startRoleplay();
  stdout.writeln('━━━ ROLEPLAY E2E ━━━');
  stdout.writeln('  INTRO (no LLM)   : «$intro»');

  final choice = await controller.handleReply(rpReply);
  stdout.writeln('  USER REPLY       : «$rpReply»');
  stdout.writeln('  DECISION         : ${choice.usedSuggested ? 'SUGGESTED (tool #2 extracted user values)' : 'APPROVED (picked scenario)'}');
  stdout.writeln('  SCENARIO         : setting=«${choice.scenario.setting}» '
      'llm_role=«${choice.scenario.llmRole}» user_role=«${choice.scenario.userRole}»');
  stdout.writeln('  INITIATOR (real  : «${choice.initiator}»');
  stdout.writeln('   first user msg) : (goes through master prompt as user turn)');

  var cleanCount = 0;
  final turns = [choice.initiator, rpFollow];
  for (var t = 0; t < turns.length; t++) {
    final turn = await brain.send(turns[t]);
    final clean = _speechIsClean(turn.speakText);
    if (clean) cleanCount++;
    // Phase 9: chips come from the hidden flip tool (LLM-B), never from the
    // reply itself — same as production chat_page.
    final chip = await suggestNextReply(
      client: client,
      history: brain.messages,
      temperature: 0.4,
      systemPrompt: suggestSys,
    );
    stdout.writeln();
    stdout.writeln('━━━ ROLEPLAY TURN #${t + 1} ━━━');
    stdout.writeln('  USER     : «${turns[t]}»');
    stdout.writeln('  RAW      : ${turn.raw}');
    stdout.writeln('  SPEECH   : «${turn.speakText}»');
    stdout.writeln('  SUGGESTED: ${chip == null ? [] : [chip]}   (flip tool LLM-B)');
    stdout.writeln('  VERDICT  : ${clean ? 'PASS ✓' : 'FAIL ✗ (JSON/markup leaked into speech or empty)'}');
  }
  stdout.writeln();
  stdout.writeln('E2E RESULT: clean=$cleanCount/${turns.length} '
      '(both real turns must be clean wire + roleplay should start in Japanese)');
  return cleanCount == turns.length ? 0 : 1;
}

Future<void> main(List<String> args) async {
  var script = 'casual';
  String? msg; // overrides the script entirely (reused each turn if --n > 1)
  var turns = 0; // 0 = the whole script / one shot of --msg
  // Resolution goes through the same catalogue the app uses, so this tool can
  // exercise any of the three models and a broken selector fails HERE rather
  // than silently defaulting. `--model <id>` or KOTOBA_MODEL picks one.
  var modelPath = _resolveModel(_pickModelId(args));
  if (modelPath == null) {
    print('No local model available. Tried:');
    for (final m in LocalModelCatalog.all) {
      print('  ${m.id.padRight(14)} ${m.fileName}'
          '${LocalModelCatalog.locate(m) == null ? '   (not on disk)' : ''}');
    }
    print('  in: ${LocalModelCatalog.searchedPaths().join(', ')}');
    exit(2);
  }
  print('model: $modelPath');
  String? refsDir;
  var rpMode = false;
  var rpReply = 'yes, go';
  var rpScenario = 0;
  var rpFollow = 'はい、いいですね。続けてください。';
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--script':
        if (i + 1 >= args.length || !_scripts.containsKey(args[i + 1])) _usage();
        script = args[++i];
      case '--msg':
        if (i + 1 >= args.length) _usage();
        msg = args[++i];
      case '--n':
        if (i + 1 >= args.length) _usage();
        turns = int.tryParse(args[++i]) ?? 0;
      // `--model` is consumed by _pickModelId before this loop: it selects a
      // catalogue id, which then has to be resolved to a path. Handling it here
      // as well would let a raw path bypass the catalogue, and would reassign
      // modelPath after its null check.
      case '--refs':
        if (i + 1 >= args.length) _usage();
        refsDir = args[++i];
      case '--rp':
        rpMode = true;
      case '--rp-reply':
        if (i + 1 >= args.length) _usage();
        rpReply = args[++i];
      case '--rp-scenario':
        if (i + 1 >= args.length) _usage();
        rpScenario = int.tryParse(args[++i]) ?? 0;
      case '--rp-follow':
        if (i + 1 >= args.length) _usage();
        rpFollow = args[++i];
    }
  }

  if (!File(modelPath).existsSync()) {
    stderr.writeln('model not found: $modelPath');
    exit(2);
  }

  final scriptMsgs = msg != null ? [msg] : _scripts[script]!;
  final turnsToRun = msg != null && turns > 0
      ? turns
      : (turns > 0 ? turns.clamp(1, scriptMsgs.length) : scriptMsgs.length);

  final refs = refsDir ??
      (_home().isNotEmpty
          ? '${_home()}/.local/share/com.kotoba.kotoba/references'
          : '');
  final masterFile = File('$refs/master.md');
  final prompt = masterFile.existsSync()
      ? await masterFile.readAsString()
      : masterPrompt;
  stdout.writeln('MASTER PROMPT: ${prompt.length}c from ${masterFile.path}');
  final suggestFile = File('$refs/suggest.md');
  final suggestSys = suggestFile.existsSync()
      ? await suggestFile.readAsString()
      : suggestPrompt;
  stdout.writeln('SUGGEST PROMPT: ${suggestSys.length}c from ${suggestFile.path}');
  stdout.writeln('SCRIPT: ${msg != null ? '"$msg" ×$turnsToRun' : '$script (${scriptMsgs.length} turns)'}');
  stdout.writeln();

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
  final brain = Brain(
    client: client,
    systemPrompt: prompt.trim().isEmpty ? masterPrompt : prompt,
  );

  if (rpMode) {
    final code = await _runRoleplayE2E(
        client, brain, refs, rpReply, rpScenario, rpFollow, suggestSys);
    await local.stop();
    exit(code);
  }

  var allPass = true;
  var cleanCount = 0;
  var suggestionCount = 0;
  var repeatLoopTurns = 0;
  var guardCorrected = 0;
  final suggestedByModel = <bool>[];
  final pastSpeeches = <String>[];
  try {
    for (var t = 1; t <= turnsToRun; t++) {
      // User message comes from the script (or the --msg override).
      final userMsg = msg ??
          scriptMsgs[t - 1 < scriptMsgs.length ? t - 1 : scriptMsgs.length - 1];

      final turn = await brain.send(userMsg);
      final clean = _speechIsClean(turn.speakText);
      final repeated = _repeatsEarlier(turn.speakText, pastSpeeches);
      pastSpeeches.add(turn.speakText);
      if (repeated) repeatLoopTurns++;
      if (turn.repeatedThenCorrected) guardCorrected++;
      // Phase 9: the chip comes from the hidden flip tool (LLM-B), never from
      // the reply. Null = tool failed/unusable → pool fallback in production.
      final chip = await suggestNextReply(
        client: client,
        history: brain.messages,
        temperature: 0.4,
        systemPrompt: suggestSys,
      );
      final sugs = chip == null ? <String>[] : [chip];
      final modelSugg = sugs.isNotEmpty;
      suggestedByModel.add(modelSugg);
      if (sugs.isNotEmpty) suggestionCount++;

      allPass = allPass && clean;
      if (clean) cleanCount++;

      stdout.writeln('━━━ TURN #$t ━━━');
      stdout.writeln('  USER     : «$userMsg»');
      stdout.writeln('  RAW      : ${turn.raw}');
      stdout.writeln('  SPEECH   : «${turn.speakText}»   (exactly what TTS receives)');
      stdout.writeln(
          '  SUGGESTED: $sugs   ${modelSugg ? '(flip tool LLM-B)' : '(tool failed — pool fallback in app)'}');
      final issues = <String>[];
      if (!clean) issues.add('JSON/markup leaked into speech');
      if (sugs.isEmpty) issues.add('no suggestion (flip tool failed)');
      final flags = <String>[
        if (repeated) 'REPEATS EARLIER LINE',
        if (turn.repeatedThenCorrected) 'guard-retried',
      ];
      stdout.writeln(
          '  VERDICT  : ${issues.isEmpty ? 'PASS ✓' : 'FAIL ✗ ${issues.join('; ')}'}'
          '${flags.isEmpty ? '' : '  [${flags.join(', ')}]'}');
      stdout.writeln();
    }
  } catch (e) {
    stdout.writeln('ERROR: $e');
    allPass = false;
  } finally {
    await local.stop();
  }

  final modelSuggCount = suggestedByModel.where((b) => b).length;
  stdout.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
  stdout.writeln('SUMMARY: turns=$turnsToRun');
  stdout.writeln('  clean speech      : $cleanCount/$turnsToRun '
      '(${turnsToRun == 0 ? 0 : (100 * cleanCount / turnsToRun).round()}%)');
  stdout.writeln('  suggestion shown  : $suggestionCount/$turnsToRun '
      '(${turnsToRun == 0 ? 0 : (100 * suggestionCount / turnsToRun).round()}%)');
  stdout.writeln('  suggestion from   : $modelSuggCount/$turnsToRun (rest = '
      'guaranteed fallback)');
  stdout.writeln('  repeat-loop turns : $repeatLoopTurns '
      '(replied with an earlier line — context/loop bug signal)');
  stdout.writeln('  guard corrections : $guardCorrected '
      '(repetitions re-generated with anti-repeat nudge)');
  stdout.writeln(allPass ? 'RESULT: ALL PASS ✓' : 'RESULT: FAILURES ✗');
  // A roleplay/chat script passes only if the wire stayed clean AND the model
  // never degenerated into repeating its own earlier line.
  final loopOk = repeatLoopTurns == 0;
  stdout.writeln(loopOk ? 'NO REPEAT LOOPS ✓' : 'REPEAT LOOPS DETECTED ✗');
  exit(allPass && loopOk ? 0 : 1);
}