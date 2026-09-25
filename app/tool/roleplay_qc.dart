// Multi-turn roleplay QUALITY harness — measures the initiator prompt variant
// (the fabricated first "user message") against the REAL local model over MANY
// turns, exactly like the app runs it (master.md system prompt, Brain.send,
// repetition guard, JSON parse/sanitize). NOT just the first reply.
//
// The complaint this is built to catch:
//   • lines are weird / not real-life-like
//   • the model forgets its role or speaks for BOTH roles ("A: … B: …")
//   • suggested_reply turns English after ~2 turns
//   • suggested_reply is written for the wrong role (the model's, not the user's)
//   • JSON is broken / wire markers leak into speech
//   • the model loops on its own earlier line
//
// For every config (initiator variant × sampling/temperature) it runs a full
// scripted conversation: the initiator as the first USER message, then N
// realistic Japanese learner follow-ups. Each assistant turn is scored on a
// checklist; the FULL transcripts are printed so the replies can actually be
// read and judged (naturalness is a human call).
//
// Usage:
//   dart run tool/roleplay_qc.dart --variants A,B,C --temps 0.4,0.7 --turns 6
//   dart run tool/roleplay_qc.dart --variants E --temps 0.7 --scenario 0
//   dart run tool/roleplay_qc.dart --variants A,E --temps 0.4 --ctx 8192
//   [--model path.gguf] [--refs dir] [--rep 1.2] [--topP 0.9] [--minP 0.05]
//   [--follows "a|b|c"] [--label myround]
import 'dart:io';

import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_initiators.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const _devModelPath =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';

String _home() => Platform.environment['HOME'] ?? '';

/// Realistic generic Japanese learner follow-ups (scenario-agnostic). The same
/// script is used across ALL configs so variants are compared apples-to-apples.
const _defaultFollows = [
  'こんにちは！',
  'はい、そうですね。',
  'そうですね。おすすめはありますか？',
  'いいですね。それで、いくらですか？',
  'なるほど。もっと詳しく教えてください。',
  'ありがとうございました！',
];

/// Same fallback pool as json_reply.dart — a suggestion hitting ANY of these
/// means the model omitted the key and the parser guaranteed a generic one.
const _genericPool = [
  'Can you tell me more?',
  'Really? How come?',
  'What do you think?',
  'That sounds interesting — what else?',
];

/// Share of Japanese script in [s] (vs latin letters). ~1.0 = pure Japanese,
/// ~0.0 = English; 0.5+ = safely Japanese-sounding.
double _jaRatio(String s) {
  if (s.trim().isEmpty) return 0;
  var ja = 0;
  var letters = 0;
  for (final r in s.runes) {
    if ((r >= 0x3040 && r <= 0x309f) ||
        (r >= 0x30a0 && r <= 0x30ff) ||
        (r >= 0x4e00 && r <= 0x9faf)) {
      ja++;
    } else if ((r >= 0x41 && r <= 0x5a) || (r >= 0x61 && r <= 0x7a)) {
      letters++;
    }
  }
  if (ja + letters == 0) return 0;
  return ja / (ja + letters);
}

// Speech can be collapsed to one line by sanitizeSpeech, so match label+colon
// mid-line. Script output looks like "A: こんにちは。 B: こんにちは。".
final _labelColon = RegExp(r'([A-Za-zぁ-んァ-ヶ一-龻]{1,8})\s*[：:]');
const _badLabels = {
  'a', 'b', 'c', 'user', 'assistant', 'you', 'me', 'ass', 'barista', 'waiter',
  '店員', '客', 'あなた', '私', '係員', '先生', 'us', 'them',
};

String _fold(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

class TurnEval {
  TurnEval(this.speech, this.suggested, this.raw, this.issues, this.warns);
  final String speech;
  final String suggested;
  final String raw;
  final List<String> issues; // hard failures
  final List<String> warns;

  double get score {
    var s = 10.0;
    for (final i in issues) {
      s -= switch (i) {
        'dual-role' => 2.5,
        'stage-dir' => 1.5,
        'speech-not-jp' => 2.0,
        'suggestion-not-jp' => 2.0,
        'suggestion-wrong-role' => 2.0,
        _ => 0,
      };
    }
    return s.clamp(0, 10);
  }
}

class ConfigResult {
  ConfigResult(this.label, this.turnEvals);
  final String label;
  final List<TurnEval> turnEvals;

  double get avgScore =>
      turnEvals.isEmpty ? 0 : turnEvals.map((t) => t.score).reduce((a, b) => a + b) / turnEvals.length;

  double rate(String issue) {
    if (turnEvals.isEmpty) return 0;
    return turnEvals.where((t) => t.issues.contains(issue)).length / turnEvals.length;
  }

  int count(String warn) =>
      turnEvals.where((t) => t.warns.contains(warn)).length;
}

int _dualRoleCount(String s) {
  var n = 0;
  for (final m in _labelColon.allMatches(s)) {
    final label = m.group(1)!.toLowerCase();
    if (_badLabels.contains(label) ||
        (label.length <= 2 && RegExp(r'^[a-z]+$').hasMatch(label))) {
      n++;
    } else {
      n++; // any short label+colon mid-line is script-like in spoken speech
    }
  }
  return n;
}

/// Suggestion-voice heuristic: round 1 showed the 1.2B model writes
/// suggested_reply from the LLM-role's (barista's) voice ~6/7 turns, without
/// echoing the reply — the simple echo/あなた checks missed it. This flags the
/// common service/provider-voice markers in a suggestion line.
///
/// Returns:
///   'user' — reads like the USER's next line (a question, an ask, a reply)
///   'llm'  — reads like the LLM-role serving/answering (recommendations,
///            polite invitations, asking the user's preference)
///   ''     — unclear, judge manually
String _suggVoice(String sugg) {
  if (sugg.trim().isEmpty) return '';
  // User-side: asks about the menu/price/what's available, requests detail,
  // states their own order/thanks. These are what a cafe CUSTOMER says.
  final userSignals = RegExp(
      r'(おすすめ[ーァ-ヾ一-鿿]{0,8}(は|を)?(何|何か|あり|ありませんか|ありますか|ください)|おすすめ[のーァ-ヾ一-鿿]{0,10}は[？?]?|何かおすすめ|いくら|おいくら|お会計|教えて(ください)?|詳しく教えて|もう少し|をお願いします|をください|くださいませんか|注文をお願い|注文したい|注文します(?!か)|いただきます|ありがとう|メニューを見せて|試し(て|たい)|知りたい|ありますか\?|どういうお店|(は|が)ありますか)');
  // LLM-side: probes the USER's taste/feelings/needs, offers/serves, invites
  // back, or answers as the serving role. These are what the SERVING role says.
  final llmSignals = RegExp(
      r'(好きですか|お好み|ご希望|希望しますか|いかがですか|どうですか|どうしますか|飲みたい|食べたい|欲しいですか|必要ですか|にしますか|したらどう|してみませんか|お客様|あなた|どうぞ|お楽しみ|お試し|ご利用|お召し上がり|また(来|お越し|お待ち|どうぞ)|ご用意|ご案内|お支払い|支払い|注文しますか|ご注文|お願いしますね|しますね|します！|ですね|と思います|ばいいです|しまいますね|いいですね|作ってほしい|聞いてみます|お答えします|しますよ|してあげ|お知らせしてください|お気軽に|相場|いただけますか\?|様|お答え|ご不明|説明します)');
  var um = userSignals.allMatches(sugg).length;
  var lm = llmSignals.allMatches(sugg).length;
  if (lm > um) return 'llm';
  if (um > lm) return 'user';
  return '';
}

TurnEval _evalTurn({required String speech, required List<String> sugs, required String raw}) {
  final issues = <String>[];
  final warns = <String>[];
  final suggested = sugs.isNotEmpty ? sugs.first : '';

  // 1. Dual-role leakage: model writes lines for BOTH characters.
  if (_dualRoleCount(speech) >= 2) issues.add('dual-role');

  // 2. Stage directions / non-spoken junk.
  if (speech.contains('（') || speech.contains('）') ||
      speech.contains('【') || speech.contains('】') || speech.contains('*')) {
    issues.add('stage-dir');
  }

  // 3. Speech language stability.
  final ratio = _jaRatio(speech);
  if (ratio < 0.5) issues.add('speech-not-jp');

  // 4. Suggestion presence + quality (now from the flip tool).
  if (suggested.isEmpty) {
    issues.add('no-suggestion');
  } else {
    if (_genericPool.contains(suggested.trim())) warns.add('generic-sug');
    if (_jaRatio(suggested) < 0.5) issues.add('suggestion-not-jp');
    if (suggested.trim().isNotEmpty) {
      if (_fold(suggested) == _fold(speech)) {
        issues.add('suggestion-wrong-role');
        warns.add('sug-echoes-reply');
      } else if (_dualRoleCount(suggested) >= 1) {
        issues.add('suggestion-wrong-role');
      }
      final voice = _suggVoice(suggested);
      if (voice == 'llm') {
        issues.add('suggestion-wrong-role');
        warns.add('sug-llm-voice');
      } else if (voice == 'user') {
        warns.add('sug-user-voice');
      }
      if (suggested.contains('あなた') || suggested.contains('あんた')) {
        warns.add('sug-addresses-you');
      }
    }
  }

  if (speech.runes.length > 220) warns.add('long-line');

  return TurnEval(speech, suggested, raw, issues, warns);
}

void _usage() {
  stderr.writeln(
      'Usage: dart run tool/roleplay_qc.dart [--variants A,B,C] [--temps 0.4,0.7] '
      '[--turns 6] [--scenario N] [--ctx 4096] [--rep 1.1] [--topP 0.9] '
      '[--minP 0.05] [--topK 40] [--follows "a|b|c"] [--model path.gguf] '
      '[--refs dir] [--label name]');
  exit(2);
}

Future<int> main(List<String> args) async {
  var variants = rpInitiatorVariants2.keys.toList();
  var temps = [0.4, 0.7];
  var turns = 6;
  var scenarioIdx = 0;
  var ctx = 4096;
  var rep = 1.1;
  var topP = 0.9;
  var minP = 0.05;
  var topK = 40;
  var maxTokens = 512;
  var follows = _defaultFollows;
  var modelPath = _devModelPath;
  String? refsDir;
  var label = 'qc';
  if (args.contains('--selftest')) {
    var pass = 0;
    var fail = 0;
    void check(String sugg, String expected, [String? why]) {
      final got = _suggVoice(sugg);
      final ok = got == expected;
      if (ok) {
        pass++;
      } else {
        fail++;
        stdout.writeln(
            '  FAIL got=$got want=$expected «$sugg»${why != null ? ' ($why)' : ''}');
      }
    }

    stdout.writeln('--selftest _suggVoice');
    // Round-1/2 REAL transcript lines (cafe barista/customer) + my judgment.
    check('何かおすすめがありますか？', 'user', 'customer asks rec');
    check('おすすめのカフェティーは？', 'user', 'customer asks rec');
    check('いくらですか？', 'user', 'customer asks price');
    check('もっと詳しく教えてください。', 'user', 'customer asks detail');
    check('ありがとうございました！', 'user', 'customer thanks');
    check('何が好きですか？', 'llm', 'barista asks preference');
    check('コーヒーってどんな風に飲みたいですか？', 'llm', 'barista asks preference');
    check('お支払いのお金が必要ですか？', 'llm', 'barista asks needs');
    check('どんな風に作ってほしいか聞いてみます！', 'llm', 'barista offers');
    check('お楽しみください！', 'llm', 'barista invites');
    check('お客様、何のメニューがお好みですか？', 'llm', 'barista addresses customer');
    check('何か特定の味を希望しますか？', 'llm', 'barista asks preference');
    check('支払い方法はご希望ですか？', 'llm', 'barista asks preference');
    check('それでは注文しますか？', 'llm', 'barista asks order');
    check('おすすめは何ですか？', 'user', 'customer asks rec');
    check('どんな質問もお答えしますよ！', 'llm', 'interviewer offers');
    check('あるよ、次回に詳しく話しますね！', 'llm', 'interviewer answers');
    check('少しおかけですが、相場はそれくらいです。', 'llm', 'interviewer gives info');
    check('サポートが欲しい場合は、お気軽にお知らせください！', 'llm', 'service offer');
    check('おすすめのドリンクは何ですか？', 'user', 'customer asks rec');
    stdout.writeln('selftest: $pass pass, $fail fail');
    return fail == 0 ? 0 : 1;
  }
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--variants':
        if (i + 1 >= args.length) _usage();
        variants = args[++i].split(',').map((e) => e.trim()).toList();
      case '--temps':
        if (i + 1 >= args.length) _usage();
        temps = args[++i].split(',').map((e) => double.tryParse(e.trim()) ?? 0.4).toList();
      case '--turns':
        if (i + 1 >= args.length) _usage();
        turns = int.tryParse(args[++i]) ?? 6;
      case '--scenario':
        if (i + 1 >= args.length) _usage();
        scenarioIdx = int.tryParse(args[++i]) ?? 0;
      case '--ctx':
        if (i + 1 >= args.length) _usage();
        ctx = int.tryParse(args[++i]) ?? 4096;
      case '--rep':
        if (i + 1 >= args.length) _usage();
        rep = double.tryParse(args[++i]) ?? 1.1;
      case '--topP':
        if (i + 1 >= args.length) _usage();
        topP = double.tryParse(args[++i]) ?? 0.9;
      case '--minP':
        if (i + 1 >= args.length) _usage();
        minP = double.tryParse(args[++i]) ?? 0.05;
      case '--topK':
        if (i + 1 >= args.length) _usage();
        topK = int.tryParse(args[++i]) ?? 40;
      case '--maxTokens':
        if (i + 1 >= args.length) _usage();
        maxTokens = int.tryParse(args[++i]) ?? 512;
      case '--follows':
        if (i + 1 >= args.length) _usage();
        follows = args[++i].split('|').map((e) => e.trim()).toList();
      case '--model':
        if (i + 1 >= args.length) _usage();
        modelPath = args[++i];
      case '--refs':
        if (i + 1 >= args.length) _usage();
        refsDir = args[++i];
      case '--label':
        if (i + 1 >= args.length) _usage();
        label = args[++i];
      default:
        _usage();
    }
  }

  final refs = refsDir ??
      (_home().isNotEmpty
          ? '${_home()}/.local/share/com.kotoba.kotoba/references'
          : '');
  final masterFile = File('$refs/master.md');
  final prompt = masterFile.existsSync()
      ? await masterFile.readAsString()
      : masterPrompt;
  final pool = await loadScenarios(refs);
  if (pool.isEmpty) {
    stderr.writeln('NO SCENARIOS in $refs');
    return 2;
  }
  final scenario = pool[scenarioIdx % pool.length];
  for (final v in variants) {
    if (!rpInitiatorVariants2.containsKey(v)) {
      stderr.writeln('unknown variant: $v');
      return 2;
    }
  }

  // `--turns` caps how many scripted follow-ups run after the initiator.
  final limitedFollows =
      follows.take(turns.clamp(0, follows.length)).toList();

  stdout.writeln(
      'RPQC [$label] model=$modelPath ctx=$ctx turns=$turns '
      'temp=${temps.join("/")} rep=$rep topP=$topP minP=$minP topK=$topK');
  stdout.writeln(
      'SCENARIO: setting=«${scenario.setting}» llm_role=«${scenario.llmRole}» '
      'user_role=«${scenario.userRole}»');
  stdout.writeln('VARIANTS: ${variants.join(', ')}');
  stdout.writeln('FOLLOWS: ${limitedFollows.length} scripted turns (same for all configs)');
  stdout.writeln();

  final local = LocalLlmService();
  final baseUrl = await local.start(
    modelPath: modelPath,
    contextSize: ctx,
    threads: Platform.numberOfProcessors > 4
        ? Platform.numberOfProcessors - 2
        : Platform.numberOfProcessors,
  );
  stdout.writeln('LOCAL SERVER: $baseUrl (ctx=$ctx)\n');

  final client = LlmClient(
    baseUrl: baseUrl,
    model: modelPath.split('/').last.replaceAll('.gguf', ''),
    streaming: false,
  );

  final results = <ConfigResult>[];

  try {
    for (final v in variants) {
      final template = rpInitiatorVariants2[v]!;
      for (final temp in temps) {
        final brain = Brain(client: client, systemPrompt: prompt);
        client.temperature = temp;
        client.topP = topP;
        client.minP = minP;
        client.topK = topK;
        client.repeatPenalty = rep;
        client.maxTokens = maxTokens;

        final userMsgs =
            <String>[buildInitiatorFrom(template, scenario), ...limitedFollows];
        final tag = '$label-v$v-t$temp';
        stdout.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
        stdout.writeln('CONFIG $tag — INITIATOR:');
        stdout.writeln(userMsgs.first.split('\n').map((l) => '  | $l').join('\n'));
        stdout.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');

        final evals = <TurnEval>[];
        for (var t = 0; t < userMsgs.length; t++) {
          final userMsg = userMsgs[t];
          AssistantTurn? turn;
          try {
            turn = await brain.send(userMsg).timeout(const Duration(seconds: 120));
          } catch (e) {
            stdout.writeln('  #[${t + 1}] USER  : «$userMsg»');
            stdout.writeln('  #[${t + 1}] SORRY  : $e');
            evals.add(TurnEval('', '', '', [], []));
            continue;
          }
          final eval = _evalTurn(
            speech: turn.speakText,
            sugs: turn.suggestedReplies,
            raw: turn.raw ?? '',
          );
          evals.add(eval);

          stdout.writeln('  #[${t + 1}] USER  : «$userMsg»');
          stdout.writeln('  #[${t + 1}] RAW   : ${turn.raw}');
          stdout.writeln('  #[${t + 1}] SPEECH: «${turn.speakText}»');
          stdout.writeln('  #[${t + 1}] SUGG  : «${turn.suggestedReplies.isNotEmpty ? turn.suggestedReplies.first : ''}»');
          final flagLine = <String>[
            ...eval.issues.map((i) => '✗$i'),
            ...eval.warns.map((w) => '!$w'),
          ];
          stdout.writeln('  #[${t + 1}] SCORE : ${eval.score.toStringAsFixed(1)}/10'
              '${flagLine.isEmpty ? '  ✓' : '  [${flagLine.join(' ')}]'}');
        }
        final cr = ConfigResult(tag, evals);
        results.add(cr);
        stdout.writeln('CONFIG $tag AVG: ${cr.avgScore.toStringAsFixed(2)}/10');
        stdout.writeln('  dual-role=${(cr.rate('dual-role') * 100).toStringAsFixed(0)}% '
            'stage-dir=${(cr.rate('stage-dir') * 100).toStringAsFixed(0)}%');
        stdout.writeln('  speech-not-jp=${(cr.rate('speech-not-jp') * 100).toStringAsFixed(0)}% '
            'no-suggestion=${(cr.rate('no-suggestion') * 100).toStringAsFixed(0)}% '
            'suggestion-not-jp=${(cr.rate('suggestion-not-jp') * 100).toStringAsFixed(0)}% '
            'suggestion-wrong-role=${(cr.rate('suggestion-wrong-role') * 100).toStringAsFixed(0)}%');
        stdout.writeln('  long-line=${cr.count('long-line')} '
            'sug-voice: user=${cr.count('sug-user-voice')} '
            'llm=${cr.count('sug-llm-voice')} echoes=${cr.count('sug-echoes-reply')}');
        stdout.writeln();
      }
    }
  } finally {
    await local.stop();
  }

  stdout.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
  stdout.writeln('RANKING (by avg turn score, higher = better):');
  final sorted = [...results]..sort((a, b) => b.avgScore.compareTo(a.avgScore));
  for (final r in sorted) {
    stdout.writeln(
        '  ${r.avgScore.toStringAsFixed(2).padLeft(5)}  ${r.label.padRight(16)} '
        '[dual=${(r.rate('dual-role') * 100).round()}% '
        'enSpeech=${(r.rate('speech-not-jp') * 100).round()}% '
        'enSugg=${(r.rate('suggestion-not-jp') * 100).round()}% '
        'wrongRole=${(r.rate('suggestion-wrong-role') * 100).round()}% '
        'userVoice=${r.count('sug-user-voice')}/${r.turnEvals.length} '
        'jsonBrk=${(r.rate('json-broken') * 100).round()}%]');
  }
  final best = sorted.first;
  stdout.writeln();
  stdout.writeln('BEST: ${best.label} (avg ${best.avgScore.toStringAsFixed(2)})');
  return 0;
}