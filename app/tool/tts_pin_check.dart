// Live check that the TTS artifacts are fetchable at the pinned commit, using
// the app's own downloader — not curl.
//
//   dart run tool/tts_pin_check.dart
//
// This is the step that decides whether the bundle can drop 139 MB. It proves
// the whole chain at once: pin → URL → Range resume → SHA-256 → atomic rename.
// A wrong commit hash or a wrong digest fails here, on this machine, instead of
// on a user's machine after they have already waited for a download.
import 'dart:io';

import 'package:kotoba/src/core/models/tts_model_catalog.dart';
import 'package:kotoba/src/core/models/model_downloader.dart';

Future<void> main(List<String> args) async {
  print('');
  final dir = Directory.systemTemp.createTempSync('kotoba_ttscheck');
  final only = _arg(args, '--only');

  final dl = ModelDownloader(destinationDir: dir);
  final artifacts =
      TtsModelCatalog.all.where((a) => only == null || a.path.contains(only));

  var bad = 0;
  for (final a in artifacts) {
    // A HEAD first: no bytes moved, and it proves the pin resolves at all.
    final head = await _head(a);
    print('  ${a.path.padRight(34)} HEAD $head');

    final t = DateTime.now();
    final path = await dl.download(a);
    final bytes = File(path).lengthSync();
    final digest = await sha256OfFile(File(path));
    final ok = digest == a.sha256 && bytes == a.sizeBytes;
    if (!ok) bad++;
    print('  ${''.padRight(34)} ${ok ? 'ok' : 'MISMATCH'}  '
        '${bytes} bytes in ${DateTime.now().difference(t).inMilliseconds} ms');
    if (!ok) {
      print('  ${''.padRight(34)} expected ${a.sizeBytes} / ${a.sha256}');
      print('  ${''.padRight(34)} got      $bytes / $digest');
    }
  }

  dir.deleteSync(recursive: true);
  print('\n  ${TtsModelCatalog.all.length} artifacts, $bad bad');
  print('  total ${formatBytes(TtsModelCatalog.totalBytes)}');
  print(bad == 0 ? '  === all good ===' : '  === FAILED ===');
  if (bad != 0) exit(1);
}

String? _arg(List<String> a, String n) {
  final i = a.indexOf(n);
  return (i >= 0 && i + 1 < a.length) ? a[i + 1] : null;
}

Future<String> _head(ModelArtifact a) async {
  final c = HttpClient()..userAgent = 'kotoba/1.0';
  try {
    final req = await c.headUrl(Uri.parse(a.url));
    final res = await req.close();
    final code = res.statusCode;
    final len = res.headers.value(HttpHeaders.contentLengthHeader) ??
        res.headers.value('x-linked-size') ??
        '?';
    await res.listen(null).cancel();
    return '$code len=$len';
  } catch (e) {
    return 'error: $e';
  } finally {
    c.close(force: true);
  }
}
