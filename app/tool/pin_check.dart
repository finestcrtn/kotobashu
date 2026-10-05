// Verifies that every model pin in the app still describes reality, in two ways.
//
//   dart run tool/pin_check.dart                 # pins resolve on the Hub
//   dart run tool/pin_check.dart --against-local # pins match the files on disk
//
// The second is the stronger claim and the one that matters: it proves the
// catalogue describes the bytes the app has actually been talking to, not merely
// that a URL 200s. It reads every GGUF in `~/.local/share/kotoba-models`, which
// is gigabytes of I/O — far too slow for `flutter test`, and exactly right once
// before a release.
//
// Neither mode downloads a model body: the Hub check is HEAD-only, and the local
// check hashes files that already exist.
import 'dart:io';

import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/model_downloader.dart';
import 'package:kotoba/src/core/models/tts_model_catalog.dart';

Future<void> main(List<String> args) async {
  print('');
  final againstLocal = args.contains('--against-local');
  var bad = 0;

  print('=== 1. chat models ===');
  for (final m in LocalModelCatalog.all) {
    final a = m.artifact;
    if (a == null) {
      print('  ${m.id.padRight(14)} NO SOURCE');
      bad++;
      continue;
    }
    final line = await _check(a);
    if (!line.ok) bad++;
    print('  ${m.id.padRight(14)} $line');
  }

  print('\n=== 2. TTS models ===');
  for (final a in TtsModelCatalog.all) {
    final line = await _check(a);
    if (!line.ok) bad++;
    print('  ${a.path.padRight(34)} $line');
  }

  if (againstLocal) {
    print('\n=== 3. pins vs the files this machine actually uses ===');
    for (final m in LocalModelCatalog.all) {
      final path = LocalModelCatalog.locate(m);
      if (path == null) {
        print('  ${m.id.padRight(14)} not on disk — skipped');
        continue;
      }
      final t = DateTime.now();
      final digest = await sha256OfFile(File(path));
      final ok = digest == m.artifact!.sha256;
      if (!ok) bad++;
      print('  ${m.id.padRight(14)} ${ok ? 'ok' : 'MISMATCH'}  '
          '${File(path).lengthSync()} bytes in '
          '${(DateTime.now().difference(t).inSeconds)}s');
      if (!ok) {
        print('  ${''.padRight(14)} pin   ${m.artifact!.sha256}');
        print('  ${''.padRight(14)} disk  $digest');
      }
    }
  }

  print('\n  $bad problem(s)');
  print(bad == 0 ? '  === all pins good ===' : '  === FIX BEFORE SHIPPING ===');
  if (bad != 0) exit(1);
}

Future<_Line> _check(ModelArtifact a) async {
  final c = HttpClient()..userAgent = 'kotoba/1.0';
  try {
    final res = await (await c.headUrl(Uri.parse(a.url))).close();
    final code = res.statusCode;
    final len = int.tryParse(
        res.headers.value(HttpHeaders.contentLengthHeader) ??
            res.headers.value('x-linked-size') ??
            '') ??
        -1;
    final ranges = res.headers.value(HttpHeaders.acceptRangesHeader);
    await res.listen(null).cancel();
    if (code != 200) return _Line('HTTP $code', false);
    // A size mismatch means the pin points at a different build than intended —
    // which is how a silently-different quantisation gets shipped.
    if (len >= 0 && len != a.sizeBytes) {
      return _Line('SIZE MISMATCH head=$len pin=${a.sizeBytes}', false);
    }
    return _Line('ok  ${a.sizeBytes} B  ranges=$ranges', true);
  } catch (e) {
    return _Line('error: $e', false);
  } finally {
    c.close(force: true);
  }
}

class _Line {
  const _Line(this.text, this.ok);
  final String text;
  final bool ok;
  @override
  String toString() => text;
}
