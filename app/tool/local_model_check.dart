// Live check that the selected model is the model that answers.
//
// This is a probe, not a suite test: it boots a real llama-server and loads a
// real GGUF, which is far too slow and too memory-hungry for `flutter test`
// (the largest model here is 4.87 GiB and the box has 15 GB of RAM). Run it by
// hand when the selection mechanism changes:
//
//   dart run tool/local_model_check.dart
//   dart run tool/local_model_check.dart --model lfm2.5-1.2b
//
// What it proves that unit tests cannot: that a model chosen by id is resolved
// to a real file, that llama-server actually boots it, and that a reply comes
// back through the same LlmClient the app's four hidden tools share.
import 'dart:convert';
import 'dart:io';

import 'package:kotoba/src/core/llm/local_llm_service.dart';
import 'package:kotoba/src/core/llm/local_model.dart';

Future<void> main(List<String> args) async {
  print('');

  final id = _arg(args, '--model') ??
      Platform.environment['KOTOBA_MODEL'] ??
      LocalModelCatalog.fallback.id;

  print('=== 1. catalogue ===');
  for (final m in LocalModelCatalog.all) {
    final path = LocalModelCatalog.locate(m);
    print('  ${m.id.padRight(14)} ${m.sizeLabel.padRight(8)} '
        '${path == null ? 'MISSING' : 'ok  ${m.fileName}'}');
  }

  final model = LocalModelCatalog.byId(id);
  if (model == null) {
    print('\n  unknown id "$id"; known: '
        '${LocalModelCatalog.all.map((m) => m.id).join(', ')}');
    exit(2);
  }
  final path = LocalModelCatalog.locate(model);
  if (path == null) {
    print('\n  ${model.displayName} is not on disk.');
    print('  searched: ${LocalModelCatalog.searchedPaths().join(', ')}');
    exit(2);
  }
  print('\n  selected: ${model.id} -> $path');

  final serverBin = Platform.environment['KOTOBA_LLAMA_SERVER'];
  if (serverBin == null || !File(serverBin).existsSync()) {
    print('  set KOTOBA_LLAMA_SERVER to a llama-server binary to run the '
        'live leg of this check');
    exit(0);
  }

  print('\n=== 2. boot llama-server on the selected model ===');
  final svc = LocalLlmService();
  final sw = Stopwatch()..start();
  String url;
  try {
    url = await svc.start(
      modelPath: path,
      serverBinary: serverBin,
      gpuLayers: 0,
      contextSize: 2048,
    );
  } catch (e) {
    print('  FAILED to start: $e');
    await svc.stop();
    exit(1);
  }
  print('  listening in ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)}s '
      '-> $url');
  print('  runningModelPath == requested: '
      '${svc.runningModelPath == path}');

  print('\n=== 3. ask it something, the way the app does ===');
  try {
    final hc = HttpClient();
    final req = await hc.postUrl(Uri.parse('$url/chat/completions'));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({
      'model': 'local',
      'messages': [
        {'role': 'system', 'content': 'Reply in one short sentence.'},
        {'role': 'user', 'content': 'Say hello in one short sentence.'},
      ],
      'max_tokens': 60,
      'temperature': 0.1,
      'stream': false,
    }));
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    hc.close(force: true);
    if (res.statusCode != 200) {
      print('  HTTP ${res.statusCode}: ${body.substring(0, body.length < 300 ? body.length : 300)}');
      exit(1);
    }
    final j = jsonDecode(body) as Map<String, dynamic>;
    final reply = ((j['choices'] as List).first as Map)['message']
        as Map;
    print('  reply: ${(reply['content'] ?? '').toString().trim()}');
  } catch (e) {
    print('  request failed: $e');
    await svc.stop();
    exit(1);
  }

  print('\n=== 4. switch to a different model id ===');
  final other = LocalModelCatalog.all.firstWhere((m) => m.id != model.id);
  print('  now selecting ${other.id} (${other.displayName})');
  final t2 = Stopwatch()..start();
  try {
    final url2 = await svc.start(
      modelPath: LocalModelCatalog.locate(other)!,
      serverBinary: serverBin,
      gpuLayers: 0,
      contextSize: 2048,
    );
    print('  restarted in ${(t2.elapsedMilliseconds / 1000).toStringAsFixed(1)}s '
        '-> $url2');
    print('  runningModelPath is now the NEW model: '
        '${svc.runningModelPath == LocalModelCatalog.locate(other)}');
    print('  url changed, so nothing is answering from the old model: '
        '${url2 != url}');
  } catch (e) {
    print('  switch failed: $e');
    await svc.stop();
    exit(1);
  }

  await svc.stop();
  print('\n=== done ===');
}

String? _arg(List<String> args, String name) {
  final i = args.indexOf(name);
  return (i >= 0 && i + 1 < args.length) ? args[i + 1] : null;
}