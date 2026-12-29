// Eval harness for Kotoba STT (TinyASR).
//
// Usage (from app/):
//   KOTOBA_TINYASR_LIB=/path/to/libkotoba_tinyasr.so \
//   KOTOBA_TINYASR_MODELS=/path/to/models \
//   dart run tool/stt_eval.dart
//
// Reads test/fixtures/stt_corpus/manifest.jsonl (10 self-recorded clips),
// runs each clip through TinyAsrNative with the clip's language pair, and
// compares the transcript to the prepared reference text. Mixed RU/EN/JP clips
// use character similarity (cross-script safe); clip 0010 intentionally
// contains a learner error the STT must NOT correct.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:kotoba/src/core/stt/tinyasr_native.dart';

class Clip {
  final String id;
  final String wav;
  final String lang;
  final String text;
  final String target;
  final String native_;
  final String? note;

  Clip({
    required this.id,
    required this.wav,
    required this.lang,
    required this.text,
    required this.target,
    required this.native_,
    this.note,
  });

  factory Clip.fromJson(Map<String, dynamic> json) => Clip(
        id: json['id'] as String,
        wav: json['wav'] as String,
        lang: json['lang'] as String,
        text: json['text'] as String,
        target: json['target'] as String,
        native_: json['native'] as String,
        note: json['note'] as String?,
      );
}

String normalize(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '');

int levenshtein(List<int> a, List<int> b) {
  final m = a.length, n = b.length;
  if (m == 0) return n;
  if (n == 0) return m;
  final prev = List<int>.filled(n + 1, 0);
  final curr = List<int>.filled(n + 1, 0);
  for (var j = 0; j <= n; j++) {
    prev[j] = j;
  }
  for (var i = 1; i <= m; i++) {
    curr[0] = i;
    for (var j = 1; j <= n; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      final del = prev[j] + 1;
      final ins = curr[j - 1] + 1;
      final sub = prev[j - 1] + cost;
      curr[j] = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
    }
    for (var j = 0; j <= n; j++) {
      prev[j] = curr[j];
    }
  }
  return prev[n];
}

double similarity(String ref, String hyp) {
  final r = normalize(ref);
  final h = normalize(hyp);
  final maxLen = r.runes.length > h.runes.length
      ? r.runes.length
      : h.runes.length;
  if (maxLen == 0) return 1.0;
  final d = levenshtein(r.runes.toList(), h.runes.toList());
  return 1.0 - d / maxLen;
}

Float32List readWav16kMono(String path) {
  final b = File(path).readAsBytesSync();
  // Locate the `data` chunk (ffmpeg inserts LIST/INFO chunks before it).
  var pos = 12;
  var dataStart = 44;
  var dataLen = b.length - 44;
  while (pos + 8 <= b.length) {
    final id = String.fromCharCodes(b.sublist(pos, pos + 4));
    final bd = ByteData.sublistView(b);
    final size = bd.getUint32(pos + 4, Endian.little);
    if (id == 'data') {
      dataStart = pos + 8;
      dataLen = size;
      break;
    }
    pos += 8 + size + (size & 1);
  }
  if (dataStart >= b.length) return Float32List(0);
  final end = (dataStart + dataLen).clamp(0, b.length);
  final n = (end - dataStart) ~/ 2;
  final out = Float32List(n);
  final bd = ByteData.sublistView(b);
  for (var i = 0; i < n; i++) {
    out[i] = bd.getInt16(dataStart + i * 2, Endian.little) / 32768.0;
  }
  return out;
}

void main(List<String> args) {
  final env = Platform.environment;
  final lib = env['KOTOBA_TINYASR_LIB'];
  final models = env['KOTOBA_TINYASR_MODELS'];
  if (lib == null || models == null) {
    stderr.writeln(
        'Set KOTOBA_TINYASR_LIB (libkotoba_tinyasr.so) and KOTOBA_TINYASR_MODELS.');
    exit(2);
  }
  final corpusDir = Directory('test/fixtures/stt_corpus');
  final manifest = File('${corpusDir.path}/manifest.jsonl')
      .readAsLinesSync()
      .where((l) => l.trim().isNotEmpty)
      .map((l) => Clip.fromJson(jsonDecode(l) as Map<String, dynamic>))
      .toList();

  final native = TinyAsrNative(
    libraryPath: lib,
    modelsDir: models,
    threads: int.tryParse(env['KOTOBA_TINYASR_THREADS'] ?? '') ?? 2,
  );
  native.load();

  final sw = Stopwatch()..start();
  final rows = <List<String>>[];
  var totalSim = 0.0;
  var lidOk = 0;
  final latencies = <int>[];

  for (final c in manifest) {
    native.updateLanguagePair(native: c.native_, target: c.target);
    final pcm = readWav16kMono('${corpusDir.path}/${c.wav}');
    final t = Stopwatch()..start();
    final r = native.decode(pcm);
    t.stop();
    latencies.add(t.elapsedMilliseconds);
    final sim = similarity(c.text, r.text);
    totalSim += sim;
    final expectedLang = c.lang;
    final langMatch = expectedLang == 'mixed'
        ? r.lang == c.target || r.lang == c.native_
        : r.lang == expectedLang;
    if (langMatch) lidOk++;

    stdout.writeln('Clip ${c.id} [${c.lang}] "${c.note ?? ''}"');
    stdout.writeln('  ref: "${c.text}"');
    stdout.writeln('  hyp: "${r.text}"');
    stdout.writeln('  similarity=${sim.toStringAsFixed(3)} '
        'lang=${r.lang} lidOk=$langMatch '
        'speech=${r.speechSec.toStringAsFixed(2)}s '
        'scores=${r.scores.entries.map((e) => '${e.key}=${e.value.toStringAsFixed(3)}').join(' ')} '
        'fallback=${r.usedFallback} retry=${r.usedSessionRetry} '
        '${t.elapsedMilliseconds}ms');
    stdout.writeln('');
    rows.add([
      c.id,
      c.lang,
      sim.toStringAsFixed(3),
      langMatch ? 'yes' : 'no',
      r.text,
    ]);
  }
  native.dispose();
  sw.stop();
  latencies.sort();
  final p50 = latencies.isEmpty ? 0 : latencies[latencies.length ~/ 2];
  final p95 = latencies.isEmpty
      ? 0
      : latencies[((latencies.length * 95) / 100).floor().clamp(0, latencies.length - 1)];

  stdout.writeln('=' * 72);
  stdout.writeln(' Aggregate (${sw.elapsedMilliseconds}ms total)');
  stdout.writeln(' mean similarity: ${(totalSim / manifest.length).toStringAsFixed(3)}');
  stdout.writeln(' LID accuracy:    ${(100 * lidOk / manifest.length).toStringAsFixed(1)}%');
  stdout.writeln(' latency:         p50=${p50}ms p95=${p95}ms');
  stdout.writeln('');
  for (final r in rows) {
    stdout.writeln('${r[0]}  ${r[1].padRight(6)} ${r[2].padLeft(5)}  ${r[3].padRight(3)}  ${r[4]}');
  }
}
