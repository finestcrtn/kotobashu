// ─ Correction-latency probe — measurement only, changes nothing ─────────────
// Answers, with numbers from the REAL local model: why does LLM-D feel slower
// than LLM-A, does the 0.2 temperature cost anything, and would the same
// temperature / a max_tokens cap / true parallelism help?
//
// Method: raw HTTP to the same llama-server the app uses (same spawn args as
// correct_qc), stopwatch per call, token counts from the server `usage` block.
// max_tokens=1 probes isolate prefill (+queue); full calls give decode rate.
// Temperature variants are scored with the REAL parseCorrectionJson so a
// "faster" setting that breaks JSON validity is caught, not celebrated.
//
//   dart run tool/correct_perf.dart
import 'dart:convert';
import 'dart:io';

import 'package:kotoba/src/core/brain/correct_reply.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const _devModelPath =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';
const _model = 'gemma-4-E4B-it-QUASAR-Q4_0';

// LLM-A-shaped request: master prompt + one short exchange, chat default 0.4.
List<Map<String, String>> _aMessages() => [
      {'role': 'system', 'content': masterPrompt},
      {'role': 'user', 'content': '昨日映画館に行きました。とても楽しかったです。'},
    ];

// LLM-D-shaped request for [probe], at [temp].
List<Map<String, String>> _dMessages(String probe) => [
      {
        'role': 'system',
        'content': correctPrompt.replaceAll('{msg}', probe)
      },
      {'role': 'user', 'content': probe},
    ];

/// Raw POST, returns wall ms + content + server token counts (0s if absent).
Future<({int ms, String content, int promptTok, int genTok})> _post(
  HttpClient http,
  String baseUrl,
  List<Map<String, String>> messages,
  double temp, {
  int? maxTokens,
}) async {
  final body = {
    'model': _model,
    'messages': messages,
    'stream': false,
    'temperature': temp,
    if (maxTokens != null) 'max_tokens': maxTokens,
  };
  final sw = Stopwatch()..start();
  final req = await http.postUrl(Uri.parse('$baseUrl/chat/completions'));
  req.headers.set('Content-Type', 'application/json');
  req.add(utf8.encode(jsonEncode(body)));
  final resp = await req.close();
  final text = await resp.transform(utf8.decoder).join();
  sw.stop();
  if (resp.statusCode != 200) {
    throw StateError('HTTP ${resp.statusCode}: ${text.substring(
      0,
      text.length > 200 ? 200 : text.length,
    )}');
  }
  final json = jsonDecode(text) as Map<String, dynamic>;
  final content =
      (json['choices'] as List)[0]['message']['content'] as String? ?? '';
  final usage = json['usage'] as Map<String, dynamic>?;
  return (
    ms: sw.elapsedMilliseconds,
    content: content,
    promptTok: (usage?['prompt_tokens'] as num?)?.toInt() ?? 0,
    genTok: (usage?['completion_tokens'] as num?)?.toInt() ?? 0,
  );
}

void main() async {
  const dProbe = '私は毎日学校を行きます. 今日は寒いだった';
  // (probe, expectMistakes, minExplanations) for the temperature-quality check.
  const quality = [
    ('私は毎日学校を行きます. 今日は寒いだった', true, 2),
    ('寿司を好きです。', true, 1),
    ('私は学生です。', false, 0),
    ('昨日 cinema に行きました。', true, 1),
  ];

  final dump = File('/tmp/opencode/correct_perf_out.txt')
    ..createSync(recursive: true);
  final out = dump.openWrite()..writeln('CORRECT PERF — raw measurements');

  final local = LocalLlmService();
  final baseUrl = await local.start(
    modelPath: _devModelPath,
    gpuLayers: 99,
    contextSize: 4096,
    threads: 12,
  );
  stdout.writeln('LOCAL SERVER: $baseUrl\n');
  final http = HttpClient();

  Future<void> run(
    String label,
    List<Map<String, String>> Function() msgs,
    double temp, {
    int? maxTokens,
    int reps = 3,
    bool score = false,
    bool expectMistakes = false,
    int minExp = 0,
    String probe = '',
  }) async {
    var msSum = 0;
    var genSum = 0;
    var promptTok = 0;
    var ok = 0;
    var verdictOk = 0;
    String sample = '';
    for (var i = 0; i < reps; i++) {
      final r = await _post(http, baseUrl, msgs(), temp,
          maxTokens: maxTokens);
      msSum += r.ms;
      genSum += r.genTok;
      promptTok = r.promptTok;
      sample = r.content;
      if (score) {
        final p = parseCorrectionJson(r.content.trim());
        if (p != null) {
          ok++;
          if (p.hasMistakes == expectMistakes &&
              p.explanations.length >= minExp) {
            verdictOk++;
          }
        }
        out.writeln('[$label rep$i] ${r.ms}ms gen=${r.genTok} '
            'content=«${r.content.replaceAll('\n', ' ⏎ ')}»');
      }
    }
    final n = reps;
    final gen = genSum / n;
    final perTok = gen > 0 ? (msSum / n) / gen : 0;
    stdout.writeln(
      '${label.padRight(22)} '
      'avg=${(msSum / n).toStringAsFixed(0).padLeft(5)}ms '
      'promptTok=$promptTok genTok=${gen.toStringAsFixed(0).padLeft(4)} '
      '~${perTok.toStringAsFixed(0).padLeft(3)}ms/tok'
      '${score ? '  valid=$ok/$n verdict=$verdictOk/$n' : ''}',
    );
    out.writeln('[$label] avgMs=${msSum / n} promptTok=$promptTok '
        'avgGen=$gen sampleChars=${sample.length}');
    if (probe.isNotEmpty) {
      out.writeln('[$label] sample=«${sample.replaceAll('\n', ' ⏎ ')}»');
    }
  }

  try {
    // Warmup (discarded): cold server + cold GPU clocks lie on rep 0.
    stdout.writeln('warmup…');
    await _post(http, baseUrl, _aMessages(), 0.4);
    stdout.writeln('');

    // 1. Head-to-head: same conditions the app creates (A @0.4, D @0.2).
    await run('A-full', _aMessages, 0.4);
    await run('D-full', () => _dMessages(dProbe), 0.2, probe: dProbe);

    // 2. Prefill isolation: max_tokens=1 ≈ queue + prompt processing.
    await run('A-prefill', _aMessages, 0.4, maxTokens: 1, reps: 2);
    await run('D-prefill', () => _dMessages(dProbe), 0.2,
        maxTokens: 1, reps: 2);

    // 3. Temperature on D: same temp as chat (0.4) and hot (1.0). Scored.
    for (final q in quality) {
      await run('D-t0.4 ${(q.$1.length > 12 ? '${q.$1.substring(0, 12)}…' : q.$1)}',
          () => _dMessages(q.$1), 0.4,
          reps: 2, score: true, expectMistakes: q.$2, minExp: q.$3);
    }
    for (final q in quality) {
      await run('D-t1.0 ${(q.$1.length > 12 ? '${q.$1.substring(0, 12)}…' : q.$1)}',
          () => _dMessages(q.$1), 1.0,
          reps: 2, score: true, expectMistakes: q.$2, minExp: q.$3);
    }
    // Baseline: D @0.2 on the same probes, for a fair quality comparison.
    for (final q in quality) {
      await run('D-t0.2 ${(q.$1.length > 12 ? '${q.$1.substring(0, 12)}…' : q.$1)}',
          () => _dMessages(q.$1), 0.2,
          reps: 2, score: true, expectMistakes: q.$2, minExp: q.$3);
    }

    // 4. Cap check: is max_tokens=256 behavior-neutral for real verdicts?
    await run('D-cap256', () => _dMessages(dProbe), 0.2,
        maxTokens: 256, reps: 2, score: true,
        expectMistakes: true, minExp: 2, probe: dProbe);
  } finally {
    await out.flush();
    await out.close();
    http.close();
    await local.stop();
  }
  stdout.writeln('\nRaw measurements written to /tmp/opencode/correct_perf_out.txt');
  stdout.writeln('DONE-PERF');
  exit(0);
}
