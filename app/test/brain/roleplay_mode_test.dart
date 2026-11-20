// Roleplay-mode unit tests: scenario pool (seed/list/loading), intro +
// initiator templates, the two strict tool parsers, and the controller state
// machine (approve / suggest / fallback) with scripted model answers.
//
// These run WITHOUT a GUI or a real LLM: the scripted client plays back canned
// raw replies, so the hidden-tool wiring (0 context, no master prompt, temp
// saved/restored) is verified deterministically.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_mode.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_tools.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';

/// Fake LLM client: plays back scripted raw replies in order (last one repeats),
/// and records every request's messages so "0-context hidden call" is testable.
class _ScriptedClient extends LlmClient {
  _ScriptedClient(this.replies)
    : super(baseUrl: 'http://fake', streaming: false);
  final List<String> replies;
  int calls = 0;
  final List<List<Map<String, dynamic>>> sentMessages = [];

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    sentMessages.add(messages);
    final i = calls < replies.length ? calls : replies.length - 1;
    calls++;
    return replies[i];
  }
}

const _cafe = RpScenario(
  setting: 'cafe',
  llmRole: 'barista',
  userRole: 'customer',
  settingDescription: 'a customer just walked in',
);

void main() {
  group('scenario pool', () {
    test('seed list parses to exactly 50 valid scenarios', () {
      final lines = scenarioSeedJsonl
          .trim()
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      expect(lines.length, 50);
      for (final line in lines) {
        final json = RegExp(r'\{.*').firstMatch(line)!.group(0)!;
        final sc = _parseLine(json);
        expect(sc, isNotNull, reason: 'invalid line: $line');
      }
    });

    test('loadScenarios seeds the file on first run and re-reads it', () async {
      final dir = await Directory.systemTemp.createTemp('rp_scenarios');
      addTearDown(() => dir.delete(recursive: true));
      final pool = await loadScenarios(dir.path);
      expect(pool.length, 50);
      // File now exists on disk (editable live).
      final file = File('${dir.path}/scenarios.jsonl');
      expect(file.existsSync(), isTrue);
      // Editing a line is picked up on the next load.
      final edited = await file.readAsLines()
        ..removeLast();
      await file.writeAsString('${edited.join('\n')}\n');
      final after = await loadScenarios(dir.path);
      expect(after.length, 49);
    });

    test('pickRandom returns a member of the pool', () {
      final pool = [_cafe, _cafe, _cafe];
      expect(pickRandom(pool, _SeededRandom(1)), _cafe);
    });

    test('intro template is exact', () {
      // Display-only text. Reworded to drop the "cool," opener and the
      // lowercased second sentence; the scenario values, the two roles and the
      // "approve or pick another setting" invitation are all still there, so the
      // roleplay that follows is unchanged.
      expect(
        buildIntro(_cafe),
        "Let's role-play in a cafe. I'm the barista, you're the customer. "
        'Does that work, or would you rather choose a different setting?',
      );
    });

    test('initiator is speech-only framing, with no JSON field order', () {
      // The active template changed from L (JSON field-order anchor) to M in
      // Phase 9: suggestions come from the separate LLM-B call, so the
      // initiator only governs the model's own speech. Assert the invariants,
      // not a byte-exact paragraph that a wording tweak would invalidate.
      final s = buildInitiator(_cafe);
      expect(s, contains("let's roleplay in japanese. setting: cafe."));
      expect(s, contains('you are the barista, I am the customer.'));
      expect(s, contains('Reply ONLY as the barista'));
      expect(s, contains('You never speak for me.'));
      expect(s, isNot(contains('suggested_reply')));
      expect(s, isNot(contains('In your JSON output')));
    });
  });

  group('approval parser', () {
    test('yes/no/ok/sure verdicts', () {
      expect(RoleplayTools.parseApprovalVerdict('yes'), true);
      expect(RoleplayTools.parseApprovalVerdict('Yes!'), true);
      expect(RoleplayTools.parseApprovalVerdict('no'), false);
      expect(RoleplayTools.parseApprovalVerdict('No.'), false);
      expect(RoleplayTools.parseApprovalVerdict('ok'), true);
      expect(RoleplayTools.parseApprovalVerdict('sure'), true);
      expect(RoleplayTools.parseApprovalVerdict('maybe'), null);
      expect(RoleplayTools.parseApprovalVerdict(''), null);
    });

    test('suggestion-signal guard: full eval set 34/34 (no false flags)', () {
      // Every ground-truth approval must carry NO suggestion signal; every
      // ground-truth suggestion must carry at least one.
      const approvals = [
        'yes',
        'ok',
        'go',
        'good',
        'sure',
        "yes, let's do it",
        "ok let's go",
        "sounds good, let's start",
        'go ahead',
        'yes I like it!',
        'perfect',
        "let's go",
        'sure, start',
        'yes please',
        "great, let's begin",
        'OK!',
        'いいよ',
        'I approve',
      ];
      const suggestions = [
        'cafe',
        'airport',
        "let's do an airport instead",
        'how about a train station',
        "let's roleplay a divorcing couple",
        'what about a pharmacy?',
        'I want to do a doctor visit',
        "let's pretend we're on a plane",
        'how about astronauts in space?',
        'a bank heist would be fun',
        "let's do a bookstore, you're the clerk",
        'we could do a business meeting',
        "let's go to a museum",
        'take a taxi scene',
        'hotel',
        "let's do a sushi restaurant",
      ];
      for (final a in approvals) {
        expect(
          RoleplayTools.classifySuggestionSignal(a),
          isFalse,
          reason: 'approval flagged as suggestion: «$a»',
        );
      }
      for (final s in suggestions) {
        expect(
          RoleplayTools.classifySuggestionSignal(s),
          isTrue,
          reason: 'suggestion not flagged: «$s»',
        );
      }
    });
  });

  group('scenario JSON parser', () {
    test('parses a clean JSON object', () {
      final sc = RoleplayTools.parseScenarioJson(
        '{"setting": "bakery", "llm_role": "baker", "user_role": '
        '"customer", "setting_description": "a customer wants bread"}',
      );
      expect(sc!.setting, 'bakery');
      expect(sc.llmRole, 'baker');
      expect(sc.userRole, 'customer');
      expect(sc.settingDescription, 'a customer wants bread');
    });

    test('tolerates markdown fences and trailing text', () {
      final sc = RoleplayTools.parseScenarioJson(
        '```json\n{"setting": "airport", "llm_role": "agent", '
        '"user_role": "passenger", "setting_description": "check-in"}\n```',
      );
      expect(sc!.setting, 'airport');
    });

    test(
      'rejects single-quoted / unquoted-key garbage (double-quote only)',
      () {
        final sc = RoleplayTools.parseScenarioJson(
          "here's your json: setting: 'cafe', llm_role: \"barista\", "
          'user_role:"customer", setting_description: "a customer walks in"',
        );
        expect(sc, isNull);
      },
    );

    test('missing description is synthesized; missing setting is null', () {
      final sc = RoleplayTools.parseScenarioJson(
        '{"setting": "taxi", "llm_role": "driver", "user_role": '
        '"passenger"}',
      );
      expect(sc!.settingDescription, 'a passenger arrives at a taxi');
      expect(
        RoleplayTools.parseScenarioJson('{"llm_role": "x", "user_role": "y"}'),
        isNull,
      );
    });
  });

  group('controller', () {
    Future<List<RpScenario>> pool() async => const [_cafe];

    test(
      'startRoleplay picks + intro, awaitingChoice until handleReply',
      () async {
        final tools = RoleplayTools(_ScriptedClient(['yes']));
        final c = RoleplayModeController(tools: tools, scenarios: pool);
        expect(c.awaitingChoice, isFalse);
        final intro = await c.startRoleplay();
        expect(intro, buildIntro(_cafe));
        expect(c.awaitingChoice, isTrue);
        expect(c.pending!.setting, 'cafe');
        await c.handleReply('yes');
        expect(c.awaitingChoice, isFalse);
      },
    );

    test('approve path: starts with the PICKED scenario', () async {
      final client = _ScriptedClient(['yes']);
      final c = RoleplayModeController(
        tools: RoleplayTools(client),
        scenarios: pool,
      );
      await c.startRoleplay();
      final choice = await c.handleReply('yes, go');
      expect(choice.usedSuggested, isFalse);
      expect(choice.scenario.setting, 'cafe');
      expect(choice.initiator, buildInitiator(_cafe));
      // Exactly ONE hidden call, zero-context system prompt, no master prompt.
      expect(client.calls, 1);
      final msgs = client.sentMessages.single;
      expect(msgs.length, 2);
      expect(msgs[0]['role'], 'system');
      expect(msgs[1]['role'], 'user');
      expect(msgs[1]['content'], 'yes, go');
      expect(msgs[0]['content'], isNot(contains('Kotobashu')));
    });

    test('suggest path: tool #2 extracts the user scenario', () async {
      final client = _ScriptedClient([
        'no',
        '{"setting": "airport", "llm_role": "pilot", '
            '"user_role": "passenger", "setting_description": "takeoff"}',
      ]);
      final c = RoleplayModeController(
        tools: RoleplayTools(client),
        scenarios: pool,
      );
      await c.startRoleplay();
      final choice = await c.handleReply(
        "let's do an airport, you're the pilot",
      );
      expect(choice.usedSuggested, isTrue);
      expect(choice.scenario.setting, 'airport');
      expect(choice.initiator, contains('setting: airport'));
      expect(choice.initiator, contains('you are the pilot'));
      expect(client.calls, 2); // classify + extract
    });

    test('classify unparseable + extract fails → fallback to picked', () async {
      final client = _ScriptedClient(['maybe', 'garbage output']);
      final c = RoleplayModeController(
        tools: RoleplayTools(client),
        scenarios: pool,
      );
      await c.startRoleplay();
      final choice = await c.handleReply('not sure about that');
      expect(choice.usedSuggested, isFalse);
      expect(choice.scenario.setting, 'cafe'); // picked fallback
    });

    test('handleReply before startRoleplay throws', () async {
      final c = RoleplayModeController(
        tools: RoleplayTools(_ScriptedClient(['yes'])),
        scenarios: pool,
      );
      expect(() => c.handleReply('yes'), throwsStateError);
    });

    test('cancel drops the pending pick', () async {
      final c = RoleplayModeController(
        tools: RoleplayTools(_ScriptedClient(['yes'])),
        scenarios: pool,
      );
      await c.startRoleplay();
      c.cancel();
      expect(c.awaitingChoice, isFalse);
      expect(c.pending, isNull);
    });
  });
}

RpScenario? _parseLine(String line) {
  try {
    return RpScenario.tryParse(jsonDecode(line));
  } catch (_) {
    return null;
  }
}

class _SeededRandom implements Random {
  _SeededRandom(this._seed);
  int _seed;
  @override
  bool nextBool() => nextInt(2) == 0;
  @override
  double nextDouble() => nextInt(1 << 30) / (1 << 30);
  @override
  int nextInt(int max) {
    _seed = (_seed * 1103515245 + 12345) & 0x7fffffff;
    return _seed % max;
  }
}
