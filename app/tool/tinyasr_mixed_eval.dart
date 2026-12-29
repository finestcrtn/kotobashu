// Mixed-language STT evaluation over TTS-generated audio.
//
// Usage (from app/):
//   KOTOBA_TINYASR_LIB=/path/libkotoba_tinyasr.so \
//   KOTOBA_TINYASR_MODELS=/path/to/models \
//   KOTOBA_TTS_MODELS=~/.local/share/com.kotoba.kotoba/models/tts \
//   dart run tool/tinyasr_mixed_eval.dart
//
// Generates 4 single-language lines for ja, ru and en with our own TTS
// (explicit `lang` so there is no accent/guess), then combines lines in pairs
// with exact silence pauses (0..1200 ms). Each clip is decoded through the
// app's exact TinyAsrNative path using only the pair's two languages.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:kotoba/src/core/speech/speech_worker.dart';
import 'package:kotoba/src/core/speech/wav.dart';
import 'package:kotoba/src/core/stt/tinyasr_native.dart';

const _outDir = '/tmp/opencode/tinyasr_mixed_eval';

const _lines = <String, List<String>>{
  'ja': [
    'コーヒーをおねがいします',
    'きょうはいい天気ですね',
    '駅はどこですか',
    '私は日本語を勉強しています',
  ],
  'ru': [
    'Привет, как дела?',
    'Я хочу выучить английский язык.',
    'Где находится вокзал?',
    'Сегодня хорошая погода.',
  ],
  'en': [
    'Hello, how are you?',
    'I would like to practice Japanese today.',
    'Where is the train station?',
    'The weather is nice today.',
  ],
};

const _pausesMs = [0, 25, 50, 75, 100, 150, 200, 250, 300, 400, 500, 700, 1000, 1200];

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
  return 1.0 - levenshtein(r.runes.toList(), h.runes.toList()) / maxLen;
}

Float32List decodeWavToFloat(Uint8List bytes) {
  final bd = ByteData.sublistView(bytes);
  var pos = 12;
  var sampleRate = 24000;
  var channels = 1;
  var dataStart = 44;
  var dataLen = bytes.length - 44;
  while (pos + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(pos, pos + 4));
    final size = bd.getUint32(pos + 4, Endian.little);
    if (id == 'fmt ') {
      channels = bd.getUint16(pos + 10, Endian.little);
      sampleRate = bd.getUint32(pos + 12, Endian.little);
    } else if (id == 'data') {
      dataStart = pos + 8;
      dataLen = size;
      break;
    }
    pos += 8 + size + (size & 1);
  }
  final end = (dataStart + dataLen).clamp(0, bytes.length);
  final frames = (end - dataStart) ~/ (2 * channels);
  final mono = Float32List(frames);
  for (var i = 0; i < frames; i++) {
    var sum = 0.0;
    for (var c = 0; c < channels; c++) {
      sum += bd.getInt16(dataStart + (i * channels + c) * 2, Endian.little) /
          32768.0;
    }
    mono[i] = sum / channels;
  }
  return resample(mono, sampleRate, 16000);
}

Float32List resample(Float32List input, int from, int to) {
  if (from == to || input.isEmpty) return input;
  final outLen = (input.length * to / from).round();
  final out = Float32List(outLen);
  final ratio = from / to;
  for (var i = 0; i < outLen; i++) {
    final src = i * ratio;
    final i0 = src.floor();
    final i1 = math.min(i0 + 1, input.length - 1);
    final t = src - i0;
    out[i] = input[i0] * (1 - t) + input[i1] * t;
  }
  return out;
}

/// Trims leading/trailing quiet audio while keeping 60 ms of context.
Float32List trimSilence(Float32List x, {double threshold = 0.008}) {
  final win = 320; // 20 ms at 16 kHz
  int? first;
  int? last;
  for (var i = 0; i + win <= x.length; i += win) {
    var sum = 0.0;
    for (var j = 0; j < win; j++) {
      sum += x[i + j] * x[i + j];
    }
    if (math.sqrt(sum / win) > threshold) {
      first ??= i;
      last = i + win;
    }
  }
  if (first == null || last == null) return x;
  final start = math.max(0, first - 960); // 60 ms
  final end = math.min(x.length, last + 960);
  return Float32List.sublistView(x, start, end);
}

Float32List silence(int ms) => Float32List((16000 * ms / 1000).round());

Float32List concat(List<Float32List> parts) {
  var total = 0;
  for (final p in parts) {
    total += p.length;
  }
  final out = Float32List(total);
  var at = 0;
  for (final p in parts) {
    out.setAll(at, p);
    at += p.length;
  }
  return out;
}

Future<Map<String, Float32List>> loadOrSynthesizeSingles() async {
  final dir = Directory('$_outDir/singles')..createSync(recursive: true);
  final ttsDir = Platform.environment['KOTOBA_TTS_MODELS'] ??
      '${Platform.environment['HOME']}/.local/share/com.kotoba.kotoba/models/tts';
  final out = <String, Float32List>{};
  final missing = <String>[];
  for (final lang in _lines.keys) {
    for (var i = 0; i < _lines[lang]!.length; i++) {
      final key = '${lang}_$i';
      final f = File('${dir.path}/$key.f32');
      if (f.existsSync()) {
        final bytes = f.readAsBytesSync();
        out[key] = Float32List.sublistView(
            bytes.buffer.asFloat32List(bytes.offsetInBytes, bytes.lengthInBytes ~/ 4));
      } else {
        missing.add(key);
      }
    }
  }
  if (missing.isNotEmpty) {
    stdout.writeln('Synthesizing ${missing.length} TTS lines from $ttsDir ...');
    final worker = SpeechWorker();
    await worker.start(modelDir: ttsDir);
    for (final key in missing) {
      final parts = key.split('_');
      final lang = parts[0];
      final idx = int.parse(parts[1]);
      final text = _lines[lang]![idx];
      final r = await worker.synthesize(text, sid: 0, speed: 0.9, lang: lang);
      final pcm = trimSilence(decodeWavToFloat(r.wavData));
      final bytes = pcm.buffer.asUint8List(pcm.offsetInBytes, pcm.lengthInBytes);
      File('${dir.path}/$key.f32').writeAsBytesSync(bytes);
      out[key] = pcm;
      stdout.writeln('  $key "$text" ${(pcm.length / 16000).toStringAsFixed(2)}s');
    }
    await worker.stop();
  }
  return out;
}

void writeWav16k(String path, Float32List pcm) {
  File(path).writeAsBytesSync(encodeWav(pcm, 16000));
}

Future<void> main() async {
  final lib = Platform.environment['KOTOBA_TINYASR_LIB'];
  final models = Platform.environment['KOTOBA_TINYASR_MODELS'];
  if (lib == null || models == null) {
    stderr.writeln('Set KOTOBA_TINYASR_LIB and KOTOBA_TINYASR_MODELS.');
    exit(2);
  }
  Directory(_outDir).createSync(recursive: true);
  Directory('$_outDir/wav').createSync(recursive: true);

  final singles = await loadOrSynthesizeSingles();
  final engine = TinyAsrNative(
    libraryPath: lib,
    modelsDir: models,
    threads: 2,
  );
  engine.load();

  final results = <Map<String, dynamic>>[];
  final lead = silence(300);
  final tail = silence(300);

  // 1. Single-language clips (4 per language = 12).
  var singleSim = 0.0;
  var singleLid = 0;
  var singleCount = 0;
  for (final lang in _lines.keys) {
    for (var i = 0; i < 4; i++) {
      final key = '${lang}_$i';
      final ref = _lines[lang]![i];
      final pcm = concat([lead, singles[key]!, tail]);
      writeWav16k('$_outDir/wav/single_$key.wav', pcm);
      final pairOther = lang == 'ru' ? 'en' : (lang == 'en' ? 'ru' : 'en');
      final target = lang;
      engine.updateLanguagePair(native: pairOther, target: target);
      final r = engine.decode(pcm);
      final sim = similarity(ref, r.text);
      final lidOk = r.lang == lang;
      singleSim += sim;
      if (lidOk) singleLid++;
      singleCount++;
      results.add({
        'kind': 'single',
        'id': key,
        'langs': [pairOther, target],
        'pauseMs': null,
        'expectedText': ref,
        'hyp': r.text,
        'similarity': sim,
        'lid': r.lang,
        'lidOk': lidOk,
        'chunks': [for (final c in r.chunks) c.toJson()],
        'elapsedMs': null,
      });
    }
  }
  stdout.writeln('\n=== SINGLES ===');
  stdout.writeln('mean sim ${(singleSim / singleCount).toStringAsFixed(3)}  '
      'LID ${singleLid}/$singleCount');

  // 2. Combined pairs with varying pauses.
  final dirs = [
    ['ru', 'en'],
    ['en', 'ru'],
    ['ru', 'ja'],
    ['ja', 'ru'],
    ['en', 'ja'],
    ['ja', 'en'],
  ];
  // App-like pair selection: native/target (order only changes fallback default,
  // both are always the only two candidates).
  final byPause = <int, List<double>>{};
  final byDir = <String, List<double>>{};
  var totalCombined = 0;
  var okCombined = 0;
  final failures = <Map<String, dynamic>>[];

  for (final d in dirs) {
    final langA = d[0];
    final langB = d[1];
    // Both active language pair candidates are langA and langB.
    final pairOrder = [langA, langB];
    for (var i = 0; i < 4; i++) {
      final ia = i;
      final ib = (i + 1) % 4;
      final keyA = '${langA}_$ia';
      final keyB = '${langB}_$ib';
      final refA = _lines[langA]![ia];
      final refB = _lines[langB]![ib];
      final ref = '$refA $refB';
      for (final pause in _pausesMs) {
        final pcm = concat(
            [lead, singles[keyA]!, silence(pause), singles[keyB]!, tail]);
        final id = '${langA}${langB}_${ia}_${ib}_p$pause';
        writeWav16k('$_outDir/wav/$id.wav', pcm);
        // Like the app: the two active languages are native/target. Put target
        // as langB (the second part) for half and langA for the other half by
        // alternating i parity so fallback behaviour is exercised both ways.
        final native = i.isEven ? pairOrder[0] : pairOrder[1];
        final target = i.isEven ? pairOrder[1] : pairOrder[0];
        engine.updateLanguagePair(native: native, target: target);
        final sw = Stopwatch()..start();
        final r = engine.decode(pcm);
        sw.stop();
        final sim = similarity(ref, r.text);
        if (pause > 0) {
          totalCombined++;
          if (sim >= 0.8) okCombined++;
          byPause.putIfAbsent(pause, () => []).add(sim);
          byDir.putIfAbsent('$langA-$langB', () => []).add(sim);
        }
        final rec = <String, dynamic>{
          'kind': 'combined',
          'id': id,
          'langs': [native, target],
          'dir': '$langA-$langB',
          'pauseMs': pause,
          'refA': refA,
          'refB': refB,
          'expectedText': ref,
          'hyp': r.text,
          'similarity': sim,
          'lid': r.lang,
          'chunks': [for (final c in r.chunks) c.toJson()],
          'elapsedMs': sw.elapsedMilliseconds,
        };
        results.add(rec);
        if (pause > 0 && sim < 0.8) failures.add(rec);
        // ignore: avoid_print
        if (Platform.environment['KOTOBA_MIXED_VERBOSE'] == '1') {
          stdout.writeln('$id sim=${sim.toStringAsFixed(2)} pause=$pause '
              '«${r.text}»');
        }
      }
    }
  }

  File('$_outDir/results.json')
      .writeAsStringSync(const JsonEncoder.withIndent(' ').convert(results));

  stdout.writeln('\n=== COMBINED SUMMARY ($okCombined/$totalCombined sim>=0.8) ===');
  final pausesSorted = byPause.keys.toList()..sort();
  for (final p in pausesSorted) {
    final xs = byPause[p]!;
    final mean = xs.reduce((a, b) => a + b) / xs.length;
    final ok = xs.where((v) => v >= 0.8).length;
    stdout.writeln('pause ${p.toString().padLeft(4)}ms: '
        'mean=${mean.toStringAsFixed(3)} ok=$ok/${xs.length}');
  }
  stdout.writeln('');
  for (final k in byDir.keys) {
    final xs = byDir[k]!;
    final mean = xs.reduce((a, b) => a + b) / xs.length;
    final ok = xs.where((v) => v >= 0.8).length;
    stdout.writeln('$k: mean=${mean.toStringAsFixed(3)} ok=$ok/${xs.length}');
  }
  stdout.writeln('\n=== FAILURES (${failures.length}) ===');
  for (final f in failures.take(40)) {
    stdout.writeln(
        '${f['id']} sim=${(f['similarity'] as double).toStringAsFixed(2)} '
        'pair=${(f['langs'] as List).join('/')} pause=${f['pauseMs']}');
    stdout.writeln('  ref: ${f['expectedText']}');
    stdout.writeln('  hyp: ${f['hyp']}');
    for (final c in f['chunks'] as List) {
      final cs = (c['scores'] as Map).entries
          .map((e) => '${e.key}=${(e.value as num).toStringAsFixed(3)}')
          .join(' ');
      stdout.writeln('  chunk [${(c['start'] as int) / 16000}-'
          '${(c['end'] as int) / 16000}s] lang=${c['lang']} $cs '
          'conf=${c['confident']} fb=${c['usedFallback']} «${c['text']}»');
    }
  }
  engine.dispose();
}
