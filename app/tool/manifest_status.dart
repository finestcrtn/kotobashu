// Prints what onboarding would actually do, per family, on this machine.
import 'dart:io';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/download_mode.dart';
import 'package:kotoba/src/core/models/resource_manifest.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';

Future<void> main() async {
  // `appPathsSystemDefault` needs Flutter bindings; this runs under `dart run`.
  final home = Platform.environment['HOME']!;
  final paths = AppPaths.fromProvider(
    supportDir: '$home/.local/share/com.kotoba.kotoba',
    localAppData: '$home/.local/share/com.kotoba.kotoba',
    cacheDir: '$home/.cache',
    adoptedDirs: adoptedModelDirsFromEnvironment(),
  );
  if (Platform.environment['KOTOBA_FORCE_DOWNLOAD'] == '1') {
    DownloadMode.override = true;
    stdout.writeln('mode: ${DownloadMode.describe()}');
  }
  final m = ResourceManifest(paths: paths, chatModel: LocalModelCatalog.gemmaE4B);
  stdout.writeln('items: ${m.items().map((e) => e.id).toList()}');
  stdout.writeln('chatModel: ${m.chatModel.id} artifact=${m.chatModel.artifact != null} bytes=${m.chatModel.sizeBytes}');
  for (final i in m.items()) {
    final present = i.isPresent(paths);
    final remaining = i.remaining(paths);
    final total = i.bytes;
    final remBytes = remaining.fold<int>(0, (a, x) => a + x.sizeBytes);
    stdout.writeln('${i.id.padRight(4)} ${i.label.padRight(12)} '
        'total=${(total / 1e6).toStringAsFixed(0)}MB  '
        'artifacts=${i.artifacts.length}  remaining=${remaining.length}'
        '(${(remBytes / 1e6).toStringAsFixed(0)}MB)  '
        'present=$present  '
        '${present ? "READY" : "MISSING"}');
    for (final a in remaining) {
      stdout.writeln('      -> ${a.repo}/${a.path}');
    }
  }
  stdout.writeln('');
  stdout.writeln('pending ids: ${m.pending.map((e) => e.id).toList()}');
  stdout.writeln('pendingBytes: ${m.pendingBytes}');
}
