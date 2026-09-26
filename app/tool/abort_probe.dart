// ─ Does aborting a request actually free the server slot? ───────────────────
// The kill-switch plan hinges on this. llama-server runs one slot (-np 1), so
// an abandoned tool call is a latency tax on the next request. Aborting the
// client side only helps if the SERVER notices the disconnect and releases the
// slot — if it keeps generating to the end, abort is a client-side illusion.
//
// This measures both, on the real server the app uses:
//   A. long call left running   → time until a short call is served
//   B. long call aborted at 1.5s → time until a short call is served
//
//   dart run tool/abort_probe.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const _devModelPath =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';
const _model = 'gemma-4-E4B-it-QUASAR-Q4_0';
const _longMsg = '私は毎日学校を行きます. 今日は寒いだった';

/// Fires a chat completion and returns the request handle so the caller can
/// [abort] it mid-flight. Mirrors LlmClient's dart:io path exactly.
Future<HttpClientRequest> _post(
  HttpClient http,
  String baseUrl,
  List<Map<String, String>> messages, {
  double temp = 0.2,
  int? maxTokens,
}) async {
  final body = {
    'model': _model,
    'messages': messages,
    'stream': false,
    'temperature': temp,
    if (maxTokens != null) 'max_tokens': maxTokens,
  };
  final req = await http.postUrl(Uri.parse('$baseUrl/chat/completions'));
  req.headers.set('Content-Type', 'application/json');
  req.add(utf8.encode(jsonEncode(body)));
  unawaited(req.close().then((r) => r.transform(utf8.decoder).join()).catchError(
      (Object _) => ''));
  return req;
}

Future<int> _timeServe(
  HttpClient http,
  String baseUrl,
  List<Map<String, String>> messages, {
  int? maxTokens,
}) async {
  final sw = Stopwatch()..start();
  final body = {
    'model': _model,
    'messages': messages,
    'stream': false,
    'temperature': 0.4,
    if (maxTokens != null) 'max_tokens': maxTokens,
  };
  final req = await http.postUrl(Uri.parse('$baseUrl/chat/completions'));
  req.headers.set('Content-Type', 'application/json');
  req.add(utf8.encode(jsonEncode(body)));
  final resp = await req.close();
  await resp.transform(utf8.decoder).join();
  return sw.elapsedMilliseconds;
}

Future<void> scenario(
  String label,
  String baseUrl,
  HttpClient http,
  bool abort,
) async {
  // The "abandoned tool call": the real correction call, ~13s of work.
  final long = _post(
    http,
    baseUrl,
    [
      {
        'role': 'system',
        'content': correctPrompt.replaceAll('{msg}', _longMsg)
      },
      {'role': 'user', 'content': _longMsg},
    ],
  );
  // Let it get going, then either abandon it or kill it.
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  if (abort) {
    long.then((r) => r.abort()).catchError((Object _) {});
  }
  // The user's next message (short reply) — how long until it is served?
  final waited = await _timeServe(
    http,
    baseUrl,
    [
      {'role': 'system', 'content': masterPrompt},
      {'role': 'user', 'content': 'こんにちは。'},
    ],
    maxTokens: 24,
  );
  print('$label → next call served after ${waited}ms');
  // Drain whatever is left so the next scenario starts clean.
  await Future<void>.delayed(const Duration(seconds: 1));
}

void main() async {
  final local = LocalLlmService();
  final baseUrl = await local.start(
    modelPath: _devModelPath,
    gpuLayers: 99,
    contextSize: 4096,
    threads: 12,
  );
  print('LOCAL SERVER: $baseUrl');
  final http = HttpClient();
  try {
    print('\n(1.5s after the long call starts, the next call is sent)\n');
    await scenario('A. left running (no abort) ', baseUrl, http, false);
    await scenario('B. aborted at 1.5s          ', baseUrl, http, true);
    await scenario('A. left running (no abort) ', baseUrl, http, false);
    await scenario('B. aborted at 1.5s          ', baseUrl, http, true);
  } finally {
    http.close();
    await local.stop();
  }
  print('\nDONE-ABORT-PROBE');
  exit(0);
}
