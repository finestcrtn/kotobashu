// Reproduce the onboarding STT download exactly, into a throwaway folder.
import 'dart:io';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/download_mode.dart';
import 'package:kotoba/src/core/models/resource_manifest.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';

Future<void> main() async {
  DownloadMode.override = true;
  final tmp = Directory.systemTemp.createTempSync('kotoba_sttprobe');
  final paths = AppPaths(
    dataRoot: '${tmp.path}/data',
    modelsRoot: '${tmp.path}/models',
    cacheRoot: '${tmp.path}/cache',
  );
  final m = ResourceManifest(paths: paths, chatModel: LocalModelCatalog.gemmaE4B);
  for (final item in m.items()) {
    if (item.id != 'stt') continue;
    stdout.writeln('item ${item.id}: ${item.artifacts.map((a) => a.path).toList()}');
    stdout.writeln('localArtifacts: ${item.localArtifacts(paths).map((a) => a.path).toList()}');
    final dl = item.downloaderFor(paths);
    for (final a in item.remaining(paths)) {
      stdout.writeln('downloading ${a.path} from ${a.repo}...');
      stdout.writeln('  url: ${a.url}');
      try {
        final p = await dl.download(a, onProgress: (pr) {
          if (pr.received % 100000 < 1000) {
            stdout.writeln('   ${pr.received}/${pr.total}');
          }
        });
        stdout.writeln('  DONE -> $p  size=${File(p).lengthSync()}');
      } catch (e) {
        stdout.writeln('  FAILED: $e');
      }
    }
  }
  tmp.deleteSync(recursive: true);
}
