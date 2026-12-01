// Dev harness — runs the app's exact STT pipeline (VAD split -> 2-language
// acoustic LID -> forced decode) over the clips made by stt_eval_gen.dart,
// sweeping a configurable grid of whisper knobs. Results are written as TSV
// with the expected text beside the transcript so they can be read by a human;
// this tool deliberately does NOT auto-score anything.
//
// Usage (from app/):
//   KOTOBA_WHISPER_FFI_LIB=<bundle>/lib/libwhisper_flutter.so \
//   LD_LIBRARY_PATH=<bundle>/engines/whisper-bin:$LD_LIBRARY_PATH \
//   STT_SWEEP_SETTINGS=/tmp/stt_eval/settings.json \
//   STT_SWEEP_CLIPS=ru_single1,ja_single2 \
//   flutter test tool/stt_eval_sweep.dart --concurrency=1
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/stt/desktop_lid.dart';

const model = '/home/finestcrtn/.local/share/com.kotoba.kotoba/models/stt/ggml-base-q5_1.bin';
const cli = '/home/finestcrtn/Documents/speak proj/app/build/linux/x64/release/bundle/engines/whisper-bin/whisper-cli';
const vad = '/home/finestcrtn/Documents/speak proj/app/build/linux/x64/release/bundle/engines/whisper-bin/whisper-vad-speech-segments';
const silero = '/home/finestcrtn/.local/share/com.kotoba.kotoba/models/stt/silero_vad.onnx';
const root = '/tmp/stt_eval';

class Setting {
  final int beam, bestOf, acFloor, threads;
  final double temp;
  final int maxCtx; // -1 = whisper default; 0+ passed as -mc
  Setting(this.beam, this.temp, this.bestOf, this.acFloor, this.threads,
      [this.maxCtx = -1]);
  String get id =>
      'b$beam-t${temp.toStringAsFixed(2)}-bo$bestOf-ac$acFloor${maxCtx >= 0 ? '-mc$maxCtx' : ''}';
}

Float32List pcm16(File f) {
  final b = f.readAsBytesSync();
  // ffmpeg inserts a LIST/INFO chunk before `data`, so the samples do not
  // always start at byte 44. Find the real data chunk.
  var start = 44;
  for (var i = 0; i + 8 < b.length; i++) {
    if (b[i] == 0x64 && b[i + 1] == 0x61 && b[i + 2] == 0x74 && b[i + 3] == 0x61) {
      start = i + 8;
      break;
    }
  }
  final n = b.length > start ? (b.length - start) ~/ 2 : 0;
  final out = Float32List(n);
  final bd = ByteData.sublistView(b);
  for (var i = 0; i < n; i++) out[i] = bd.getInt16(start + i * 2, Endian.little) / 32768.0;
  return out;
}

int acFor(int samples, int floor) {
  final frames = (samples / 160).ceil() + 16;
  return ((frames / 32).ceil() * 32).clamp(floor, 1500);
}

Future<List<({int start, int end})>> segments(File wav) async {
  final r = await Process.run(vad, [
    '-vm', silero, '-f', wav.path, '-vt', '0.5', '-vsd', '200', '-vspd', '250', '-np',
  ], stdoutEncoding: utf8, stderrEncoding: utf8);
  if (r.exitCode != 0) return [];
  final raw = <({int start, int end})>[];
  for (final m in RegExp(r'Speech segment \d+: start = ([\d.]+), end = ([\d.]+)', multiLine: true).allMatches(r.stdout as String)) {
    final s = (double.parse(m.group(1)!) * 10).round();
    final e = (double.parse(m.group(2)!) * 10).round();
    if (e > s) raw.add((start: s, end: e));
  }
  if (raw.length <= 1) return [];
  return raw.map((x) => (
    start: (x.start - 100) < 0 ? 0 : x.start - 100,
    end: x.end + 100,
  )).toList();
}

Future<String> cut(File src, int startMs, int endMs, String out) async {
  final r = await Process.run('ffmpeg', [
    '-y', '-v', 'error', '-i', src.path,
    '-ss', (startMs / 1000).toStringAsFixed(3),
    '-to', (endMs / 1000).toStringAsFixed(3), out,
  ]);
  return r.exitCode == 0 && File(out).existsSync() ? out : '';
}

Future<String> runWhisper(String wavPath, String lang, Setting s) async {
  final args = [
    '-m', model, '-f', wavPath, '-l', lang, '-nt',
    '-t', s.threads.toString(),
    '-ac', acFor(pcm16(File(wavPath)).length, s.acFloor).toString(),
    '-bs', s.beam.toString(), '-bo', s.bestOf.toString(),
    '-tp', s.temp.toString(), '-nf',
  ];
  if (s.maxCtx >= 0) args.addAll(['-mc', s.maxCtx.toString()]);
  final r = await Process.run(cli, args, stdoutEncoding: utf8, stderrEncoding: utf8);
  if (r.exitCode != 0) return '<EXIT ${r.exitCode}>';
  return (r.stdout as String).trim();
}

void main() {
  test('stt sweep', () async {
    final settingsPath = Platform.environment['STT_SWEEP_SETTINGS'] ?? '$root/settings.json';
    final filt = Platform.environment['STT_SWEEP_FILTER'] ?? '';
    final data = jsonDecode(File(settingsPath).readAsStringSync()) as List<dynamic>;
    final settings = data.map((x) => Setting(
      x['beam'] as int, (x['temp'] as num).toDouble(),
      x['bestOf'] as int, x['acFloor'] as int, x['threads'] as int,
      x['maxCtx'] as int? ?? -1,
    )).toList();
    final only = Platform.environment['STT_SWEEP_CLIPS'];
    final idSet = only == null || only.isEmpty ? <String>{} : only.split(',').toSet();
    final clips = (jsonDecode(File('$root/manifest.json').readAsStringSync()) as List<dynamic>)
        .map((x) => x as Map<String, dynamic>).toList()
        .where((c) => (filt.isEmpty || (c['id'] as String).contains(filt)) &&
            (idSet.isEmpty || idSet.contains(c['id'] as String)))
        .toList();

    final scorer = await DesktopLanguageScorer.open(model: model);
    final report = <String>[];
    for (final s in settings) {
      for (final c in clips) {
        final id = c['id'] as String;
        final pair = (c['pair'] as String).split('-');
        final native = pair[0], target = pair[1];
        final wav = File('$root/audio/$id.wav');
        final dur = wav.lengthSync() / 32000;
        final segs = dur >= 3.0 ? await segments(wav) : <({int start, int end})>[];
        final tmp = Directory.systemTemp.createTempSync('stt_sweep');
        final outputs = <String>[];
        final lidAll = <String>[];
        try {
          final sources = segs.isEmpty
              ? [wav.path]
              : (await Future.wait(segs.asMap().entries.map((e) =>
                  cut(wav, e.value.start, e.value.end, '${tmp.path}/s${e.key}.wav'))))
                  .where((x) => x.isNotEmpty).toList();
          for (final src in sources) {
            final s16 = pcm16(File(src));
            final scores = await scorer.scores(s16, threads: s.threads, audioContext: acFor(s16.length, s.acFloor));
            final n = scores[native] ?? 0.0, t = scores[target] ?? 0.0;
            final lang = t > n ? target : native;
            lidAll.add('$native:${n.toStringAsFixed(3)}/$target:${t.toStringAsFixed(3)}->$lang');
            outputs.add(await runWhisper(src, lang, s));
          }
        } finally {
          tmp.deleteSync(recursive: true);
        }
        final out = outputs.join(' | ');
        final line = '${s.id}\t$id\t${c['expected']}\t$out\t${segs.length}seg\t${lidAll.join(",")}';
        report.add(line);
        stdout.writeln(line);
      }
    }
    final outName = filt.isEmpty ? 'report_all.tsv' : 'report_${filt}.tsv';
    File('$root/$outName').writeAsStringSync(report.join('\n'));
    stdout.writeln('WROTE $root/$outName (${report.length} rows)');
  }, timeout: const Timeout(Duration(hours: 3)));
}
