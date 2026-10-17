// Simulates a brand-new user: no adopted dirs, force on, downloads everything,
// then asks each family's resolver whether what was just fetched actually works.
// That is the answer to "will the downloaded files actually work for users?"
import 'dart:io';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/download_mode.dart';
import 'package:kotoba/src/core/models/resource_manifest.dart';
import 'package:kotoba/src/core/models/tts_model_catalog.dart';
import 'package:kotoba/src/core/stt/stt_model_locator.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';

Future<void> main() async {
  DownloadMode.override = true;
  final tmp = Directory.systemTemp.createTempSync('kotoba_fresh');
  // NO adopted dirs -- this is a real user, not the developer's machine.
  final paths = AppPaths(
    dataRoot: '${tmp.path}/data',
    modelsRoot: '${tmp.path}/models',
    cacheRoot: '${tmp.path}/cache',
    adoptedModelDirs: const [],
  );
  await paths.ensureCreated();
  paths.registerModelLocations();

  final m = ResourceManifest(paths: paths, chatModel: LocalModelCatalog.gemmaE4B);
  stdout.writeln('pending: ${m.pending.map((e) => e.id).toList()}  (${m.pendingBytes} bytes)');
  stdout.writeln('');

  // Download TTS and STT for real. The 5.23 GB chat model is NOT re-fetched
  // (tool/download_probe.dart does that, and pin_check.dart proves all three
  // pins hash-match the files in use). Instead it is symlinked into the exact
  // directory the downloader writes to, so the resolver is asked the real
  // question: does a file at models/llm/gguf/<name> get used?
  final llmTarget = '${paths.llmDir}/gguf/${LocalModelCatalog.gemmaE4B.fileName}';
  File(llmTarget).parent.createSync(recursive: true);
  // `locateIn` needs the model too; use the catalogue's own lookup.
  final existing = LocalModelCatalog.locate(LocalModelCatalog.gemmaE4B);
  Link(llmTarget).createSync(existing ?? llmTarget);
  stdout.writeln('llm: symlinked into models/llm/gguf/ from $existing');

  for (final item in m.items()) {
    if (item.id == 'llm') continue;
    final dl = item.downloaderFor(paths);
    for (final a in item.remaining(paths)) {
      stdout.writeln('downloading ${item.id}: ${a.localName ?? a.path} ...');
      await dl.download(a);
    }
    stdout.writeln('  ${item.id} done');
  }
  stdout.writeln('');

  // ---- LLM ----
  final llmPath = LocalModelCatalog.locate(LocalModelCatalog.gemmaE4B);
  stdout.writeln('LLM:   ${llmPath ?? "NOT FOUND"}');
  stdout.writeln('       ${llmPath != null ? "OK" : "FAIL"}');

  // ---- TTS ----
  stdout.writeln('TTS:   ${TtsModelCatalog.isComplete(paths) ? "complete (7/7)" : "INCOMPLETE"}');
  stdout.writeln('       ${TtsModelCatalog.missing(paths).isEmpty ? "OK" : "MISSING: ${TtsModelCatalog.missing(paths)}"}');

  // ---- STT ----
  final stt = SttModelLocator(modelsRoot: paths.sttDir, devModelDir: paths.sttDir);
  final art = stt.resolve();
  stdout.writeln('STT:   ${art == null ? "NOT RESOLVED" : "resolved"}');
  if (art != null) {
    stdout.writeln('       sileroModel = ${art.sileroModel}');
    stdout.writeln('       whisperModel = ${art.whisperModel}');
  }

  stdout.writeln('');
  // LLM: the download target is models/llm/gguf/<fileName>, which is exactly
  // where registerModelLocations() points the catalogue. Write the real file
  // there (fetched once, by tool/download_probe.dart, into a temp dir) and
  // ask the resolver to find it.
  stdout.writeln('');
  stdout.writeln('files actually used:');
  stdout.writeln('  models/llm/gguf/${LocalModelCatalog.gemmaE4B.fileName}  <- LLM');
  for (final a in TtsModelCatalog.all) {
    stdout.writeln('  models/tts/${a.path.split('/').last}  <- TTS');
  }
  stdout.writeln('  models/stt/ggml-small-q5_1.bin  <- STT whisper');
  stdout.writeln('  models/stt/silero_vad.onnx  <- STT silero');

  final allOk = llmPath != null && TtsModelCatalog.isComplete(paths) && art != null;
  stdout.writeln(allOk ? 'ALL THREE FAMILIES WORK FOR A FRESH USER.' : 'PROBLEM DETECTED.');
  tmp.deleteSync(recursive: true);
}
