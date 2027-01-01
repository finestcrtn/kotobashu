// A live end-to-end check of the downloader against real Hugging Face.
//
// Run by hand, never in the suite — it touches the network and pulls real bytes:
//
//   dart run tool/download_check.dart
//   dart run tool/download_check.dart --full        # also fetches a 5 GB GGUF
//
// What the suite cannot tell us, and this can: that the pinned commit URLs
// actually resolve, that a real Range request really does come back 206, that
// the `RateLimit` header is really present, and that the SHA-256 we pinned in
// the catalogue matches what the CDN serves. A pin that is subtly wrong fails
// only against the network.
import 'dart:io';

import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/model_downloader.dart';

Future<void> main(List<String> args) async {
  print('');
  final full = args.contains('--full');
  final only = _arg(args, '--model');

  final dir = Directory.systemTemp.createTempSync('kotoba_dlcheck');
  final dl = ModelDownloader(destinationDir: dir, onProgress: (_) {});

  print('=== 1. pinned catalogue entries ===');
  for (final m in LocalModelCatalog.all) {
    final a = m.artifact;
    print('  ${m.id.padRight(14)} ${m.sizeLabel.padRight(8)} '
        '${a == null ? 'NO SOURCE (gated / unverified)' : '${a.repo}@${a.commit.substring(0, 8)}'}');
    if (a != null) {
      print('  ${''.padRight(14)} ${''.padRight(8)} sha256 ${a.sha256.substring(0, 24)}…');
    }
  }

  print('\n=== 2. HEAD each pinned URL ===');
  for (final m in LocalModelCatalog.all) {
    final a = m.artifact;
    if (a == null) continue;
    print('  ${m.id.padRight(14)} ${await _head(a.url)}');
  }

  print('\n=== 3. a real resumable download of the smallest artifact ===');
  final small = LocalModelCatalog.qwenSmall.artifact!;

  // A real partial, then a real resume — this is the case the suite mocks and
  // this machine cannot otherwise demonstrate.
  final part = File('${dir.path}/${small.path}.part');
  await part.parent.create(recursive: true);
  await part.writeAsBytes(await _firstBytes(small, 400000), flush: true);
  final seeded = part.lengthSync();
  print('  seeded a ${seeded} B partial for ${small.path}');

  final reports = <DownloadProgress>[];
  final sw = Stopwatch()..start();
  final dl2 = ModelDownloader(
    destinationDir: dir,
    onProgress: reports.add,
  );
  final path = await dl2.download(small);

  print('  resumed from ${seeded} B in '
      '${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)}s');
  final resumed = reports.where((r) => r.resumed).length;
  print('  progress reports flagged as resumed: $resumed of ${reports.length}');
  print('  final size ${File(path).lengthSync()} '
      '(expected ${small.sizeBytes})');
  print('  hash verified: ${await sha256OfFile(File(path)) == small.sha256}');
  print('  a 206 really came back: ${resumed > 0}');

  if (full) {
    print('\n=== 4. the big one (5 GB, opt-in) ===');
    final big = LocalModelCatalog.gemmaE4B.artifact!;
    final sw2 = Stopwatch()..start();
    var last = 0;
    final dl3 = ModelDownloader(
      destinationDir: dir,
      onProgress: (p) {
        if ((p.fraction * 100).floor() >= last + 10) {
          last = (p.fraction * 100).floor();
          print('  ${last}%  '
              '${(p.bytesPerSecond / 1e6).toStringAsFixed(1)} MB/s  '
              'eta ${p.eta?.inSeconds ?? -1}s');
        }
      },
    );
    final bigPath = await dl3.download(big);
    print('  ${bigPath} in ${(sw2.elapsedMilliseconds / 1000).toStringAsFixed(0)}s');
  }

  dir.deleteSync(recursive: true);
  print('\n=== done ===');
}

String? _arg(List<String> a, String n) {
  final i = a.indexOf(n);
  return (i >= 0 && i + 1 < a.length) ? a[i + 1] : null;
}

/// HEAD a pinned URL and report the status plus the `RateLimit` budget, which
/// is what proves HF's documented per-IP limits are really being advertised.
Future<String> _head(String url) async {
  final c = HttpClient()..userAgent = 'kotoba/1.0';
  try {
    final req = await c.headUrl(Uri.parse(url));
    final res = await req.close();
    // `HttpHeaders` has no constant for HF's `RateLimit`, so it is literal.
    final rl = res.headers.value('ratelimit') ?? '';
    final ranges = res.headers.value(HttpHeaders.acceptRangesHeader) ?? '';
    await res.listen(null).cancel();
    return '${res.statusCode}  ranges=$ranges  $rl';
  } catch (e) {
    return 'error: $e';
  } finally {
    c.close(force: true);
  }
}

Future<List<int>> _firstBytes(ModelArtifact a, int n) async {
  final c = HttpClient()..userAgent = 'kotoba/1.0';
  try {
    final r = await c.getUrl(Uri.parse(a.url));
    final res = await r.close();
    final out = <int>[];
    await for (final chunk in res) {
      out.addAll(chunk);
      if (out.length >= n) break;
    }
    return out.length > n ? out.sublist(0, n) : out;
  } finally {
    c.close(force: true);
  }
}
