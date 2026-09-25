// Eval harness for Kotoba STT (Whisper).
//
// Usage:
//   dart run tool/stt_eval.dart --engine whisper
//
// Reads test/fixtures/stt_corpus/manifest.jsonl (10 self-recorded clips),
// runs each clip through the selected engine, and compares the transcript to
// the prepared reference text. Mixed RU/EN/JP clips use character similarity
// (cross-script safe); clip 0010 intentionally contains a learner error the
// STT must NOT correct.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// ---------------------------------------------------------------------------
// Paths (dev defaults — override with --whisper-binary / --whisper-model)
// ---------------------------------------------------------------------------
const _whisperBinary =
    '/home/finestcrtn/.local/share/kotoba-llama/whisper.cpp/build/bin/whisper-cli';
const _whisperModel =
    '/home/finestcrtn/.local/share/kotoba-models/ggml-small-q5_1.bin';

// ---------------------------------------------------------------------------
// Corpus types
// ---------------------------------------------------------------------------
class Clip {
  final String id;
  final String wav;
  final String lang;
  final String text;
  final String target;
  final String native_;
  final String? extra;
  final String? note;

  Clip({
    required this.id,
    required this.wav,
    required this.lang,
    required this.text,
    required this.target,
    required this.native_,
    this.extra,
    this.note,
  });

  factory Clip.fromJson(Map<String, dynamic> json) => Clip(
        id: json['id'] as String,
        wav: json['wav'] as String,
        lang: json['lang'] as String,
        text: json['text'] as String,
        target: json['target'] as String,
        native_: json['native'] as String,
        extra: json['extra'] as String?,
        note: json['note'] as String?,
      );
}

// ---------------------------------------------------------------------------
// Eval engine abstraction
// ---------------------------------------------------------------------------
abstract class EvalSttEngine {
  String get name;
  Future<void> load();
  Future<String> transcribe(String wavPath);
  Future<void> release();
}

// ---------------------------------------------------------------------------
// Whisper engine (subprocess) with configurable params
// ---------------------------------------------------------------------------
class WhisperConfig {
  final int beamSize;
  final int bestOf;
  final double temperature;
  final double tempInc;
  final int maxLen;
  final bool noFallback;
  final String language;
  final String prompt;
  final int threads;

  const WhisperConfig({
    this.beamSize = 5,
    this.bestOf = 5,
    this.temperature = 0.0,
    this.tempInc = 0.2,
    this.maxLen = 0,
    this.noFallback = false,
    this.language = 'auto',
    this.prompt = '',
    this.threads = 4,
  });

  String get label => 'bs=$beamSize bo=$bestOf t=$temperature '
      '${noFallback ? "nf" : "tf"} l=$language '
      '${maxLen > 0 ? "ml=$maxLen" : ""} '
      '${prompt.isNotEmpty ? "prompt" : ""}';

  List<String> toArgs(String model, String wavPath) {
    final args = [
      '-m', model,
      '-f', wavPath,
      '-l', language,
      '-nt',
      '-bs', beamSize.toString(),
      '-bo', bestOf.toString(),
      '-t', threads.toString(),
    ];
    if (temperature > 0) {
      args.addAll(['-tp', temperature.toString()]);
      args.addAll(['-tpi', tempInc.toString()]);
    }
    if (noFallback) args.add('-nf');
    if (maxLen > 0) args.addAll(['-ml', maxLen.toString()]);
    if (prompt.isNotEmpty) args.addAll(['--prompt', prompt]);
    return args;
  }
}

class WhisperEvalEngine implements EvalSttEngine {
  WhisperEvalEngine({
    required this.binary,
    required this.model,
    this.config = const WhisperConfig(),
  });

  final String binary;
  final String model;
  final WhisperConfig config;

  @override
  String get name => 'whisper';

  @override
  Future<void> load() async {}

  @override
  Future<void> release() async {}

  @override
  Future<String> transcribe(String wavPath) async {
    final args = config.toArgs(model, wavPath);
    final r = await Process.run(
      binary, args,
      stdoutEncoding: utf8, stderrEncoding: utf8,
    );
    if (r.exitCode != 0) return '';
    return (r.stdout as String).trim();
  }
}

// ---------------------------------------------------------------------------
// Script check — detect if transcript matches expected language script
// ---------------------------------------------------------------------------
bool _hasKana(String s) => s.runes.any((r) => r >= 0x3040 && r <= 0x30FF || r == 0x30FC);
bool _hasKanji(String s) => s.runes.any((r) => r >= 0x4E00 && r <= 0x9FFF);
bool _hasCyrillic(String s) => s.runes.any((r) => r >= 0x0400 && r <= 0x04FF);
bool _hasLatin(String s) => s.runes.any((r) => (r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A));

/// Returns true if the transcript's script is consistent with [expectedLang].
/// For 'mixed', returns true if at least 2 scripts are present.
bool _scriptOk(String text, String expectedLang) {
  if (text.trim().isEmpty) return false;
  final jp = _hasKana(text) || _hasKanji(text);
  final ru = _hasCyrillic(text);
  final en = _hasLatin(text);
  switch (expectedLang) {
    case 'ja': return jp && !ru;
    case 'en': return en && !jp && !ru;
    case 'ru': return ru && !jp;
    case 'mixed': return ((jp ? 1 : 0) + (ru ? 1 : 0) + (en ? 1 : 0)) >= 2;
    default: return true;
  }
}

/// Force-whisper: re-run with a specific language.
Future<String> _whisperForced(String binary, String model, String wavPath, String lang, {WhisperConfig? base}) async {
  final cfg = WhisperConfig(
    beamSize: base?.beamSize ?? 5,
    bestOf: base?.bestOf ?? 5,
    temperature: base?.temperature ?? 0.0,
    noFallback: base?.noFallback ?? false,
    maxLen: base?.maxLen ?? 0,
    language: lang,
    threads: base?.threads ?? 4,
  );
  final engine = WhisperEvalEngine(binary: binary, model: model, config: cfg);
  return engine.transcribe(wavPath);
}

// ---------------------------------------------------------------------------
// Similarity metric
// ---------------------------------------------------------------------------
String normalize(String s) {
  // NFKC + lowercase + strip whitespace/punctuation (Unicode-aware).
  final normalized = s.toLowerCase().replaceAll(
    RegExp(r'[\s\p{P}\p{S}]', unicode: true),
    '',
  );
  return normalized;
}

int levenshtein(List<int> a, List<int> b) {
  final m = a.length, n = b.length;
  if (m == 0) return n;
  if (n == 0) return m;
  final prev = List<int>.filled(n + 1, 0);
  final curr = List<int>.filled(n + 1, 0);
  for (var j = 0; j <= n; j++) prev[j] = j;
  for (var i = 1; i <= m; i++) {
    curr[0] = i;
    for (var j = 1; j <= n; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      curr[j] = [
        prev[j] + 1,
        curr[j - 1] + 1,
        prev[j - 1] + cost,
      ].reduce((x, y) => x < y ? x : y);
    }
    for (var j = 0; j <= n; j++) prev[j] = curr[j];
  }
  return prev[n];
}

double similarity(String ref, String hyp) {
  final r = normalize(ref);
  final h = normalize(hyp);
  final d = levenshtein(r.runes.toList(), h.runes.toList());
  final maxLen = r.runes.length > h.runes.length ? r.runes.length : h.runes.length;
  return 1.0 - d / (maxLen == 0 ? 1 : maxLen);
}

// ---------------------------------------------------------------------------
// Param sweep configs
// ---------------------------------------------------------------------------
class SweepConfig {
  final String label;
  final double temperature;
  final double topP;
  final int maxNewTokens;
  final int maxTotalLen;
  final String hotwords;

  const SweepConfig({
    required this.label,
    this.temperature = 1e-6,
    this.topP = 0.8,
    this.maxNewTokens = 128,
    this.maxTotalLen = 512,
    this.hotwords = '',
  });
}

// ---------------------------------------------------------------------------
// Whisper pipeline: VAD split → per-segment transcribe → join
// ---------------------------------------------------------------------------
Future<String> _whisperWithVadSplit(
  String binary, String model, String wavPath, {
  int silenceMs = 500,
  int padMs = 100,
  String language = 'auto',
  WhisperConfig? baseConfig,
}) async {
  final vadBin = '/home/finestcrtn/.local/share/kotoba-llama/whisper.cpp/build/bin/whisper-vad-speech-segments';
  final sileroModel = '/home/finestcrtn/.local/share/kotoba-models/ggml-silero-v6.2.0.bin';

  // Check audio duration — skip VAD for very short clips.
  final dur = await _audioDurationMs(wavPath);
  if (dur < 3000) {
    return _whisperForced(binary, model, wavPath, language, base: baseConfig);
  }

  // Run VAD to get speech segments.
  if (!File(vadBin).existsSync() || !File(sileroModel).existsSync()) {
    return _whisperForced(binary, model, wavPath, language, base: baseConfig);
  }

  final vadResult = await Process.run(vadBin, [
    '-vm', sileroModel, '-f', wavPath,
    '-vt', '0.5', '-vsd', silenceMs.toString(), '-vspd', '250', '-np',
  ], stdoutEncoding: utf8, stderrEncoding: utf8);
  if (vadResult.exitCode != 0) {
    return _whisperForced(binary, model, wavPath, language, base: baseConfig);
  }

  final segments = _parseVadSegments(vadResult.stdout as String);
  if (segments.length <= 1) {
    // Single segment — transcribe whole clip.
    return _whisperForced(binary, model, wavPath, language, base: baseConfig);
  }

  // Cut each segment and transcribe independently.
  final dir = await Directory.systemTemp.createTemp('kotoba_vad');
  final parts = <String>[];
  try {
    for (var i = 0; i < segments.length; i++) {
      final segFile = '${dir.path}/seg$i.wav';
      final start = (segments[i].start - padMs) < 0 ? 0 : segments[i].start - padMs;
      final end = segments[i].end + padMs;
      final cut = await Process.run('ffmpeg', [
        '-y', '-i', wavPath,
        '-ss', (start / 1000).toStringAsFixed(3),
        '-to', (end / 1000).toStringAsFixed(3),
        segFile,
      ]);
      if (cut.exitCode != 0 || !File(segFile).existsSync()) continue;
      final text = await _whisperForced(binary, model, segFile, language, base: baseConfig);
      if (text.isNotEmpty) parts.add(text);
    }
  } finally {
    try { await dir.delete(recursive: true); } catch (_) {}
  }
  return parts.isEmpty ? '' : parts.join(' ');
}

List<({int start, int end})> _parseVadSegments(String output) {
  final segs = <({int start, int end})>[];
  for (final m in RegExp(
    r'Speech segment \d+: start = ([\d.]+), end = ([\d.]+)', multiLine: true,
  ).allMatches(output)) {
    final s = (double.parse(m.group(1)!) * 10).round();
    final e = (double.parse(m.group(2)!) * 10).round();
    if (e > s) segs.add((start: s, end: e));
  }
  return segs;
}

Future<int> _audioDurationMs(String wavPath) async {
  final r = await Process.run('ffprobe', [
    '-v', 'error', '-show_entries', 'format=duration',
    '-of', 'csv=p=0', wavPath,
  ]);
  final secs = double.tryParse((r.stdout as String).trim()) ?? 0;
  return (secs * 1000).round();
}

// ---------------------------------------------------------------------------
// Whisper param sweep
// ---------------------------------------------------------------------------
Future<void> _runWhisperSweep(String binary, List<Clip> clips, String corpusRoot) async {
  const smallModel = '/home/finestcrtn/.local/share/kotoba-models/ggml-small-q5_1.bin';
  if (!File(smallModel).existsSync()) {
    stderr.writeln('ERROR: small model not found'); return;
  }

  stdout.writeln('═' * 72);
  stdout.writeln(' Whisper Small — Systematic Improvement Sweep');
  stdout.writeln('═' * 72);

  final allRows = <_SweepRow>[];

  // Helper: evaluate a pipeline function across all clips.
  Future<List<_Result>> evalPipeline(String label, Future<String> Function(Clip) fn) async {
    final results = <_Result>[];
    for (final clip in clips) {
      final wavPath = '$corpusRoot/${clip.wav}';
      if (!File(wavPath).existsSync()) continue;
      final hyp = await fn(clip);
      final sim = similarity(clip.text, hyp);
      final lidOk = _lidOk(clip.lang, hyp);
      results.add(_Result(clip, hyp, sim, lidOk));
    }
    final row = _SweepRow(SweepConfig(label: label), _meanSim(results), 0, _mixedAvg(results), results);
    allRows.add(row);
    _printConfigResult('wh', label, results);
    return results;
  }

  // Helper: run whisper with custom args on a wav file.
  Future<String> _whisperArgs(String wavPath, List<String> extra) async {
    final args = ['-m', smallModel, '-f', wavPath, '-l', 'auto', '-nt', ...extra];
    final r = await Process.run(binary, args, stdoutEncoding: utf8, stderrEncoding: utf8);
    return r.exitCode == 0 ? (r.stdout as String).trim() : '';
  }

  // Helper: VAD 200ms split with custom whisper args per segment.
  Future<String> _vad200Custom(List<String> Function(String segWav) whisperArgsFn, String wavPath) async {
    final dur = await _audioDurationMs(wavPath);
    if (dur < 3000) return _whisperArgs(wavPath, whisperArgsFn(wavPath));
    final vadBin = '/home/finestcrtn/.local/share/kotoba-llama/whisper.cpp/build/bin/whisper-vad-speech-segments';
    final sileroModel = '/home/finestcrtn/.local/share/kotoba-models/ggml-silero-v6.2.0.bin';
    final vadResult = await Process.run(vadBin, [
      '-vm', sileroModel, '-f', wavPath, '-vt', '0.5', '-vsd', '200', '-vspd', '250', '-np',
    ], stdoutEncoding: utf8, stderrEncoding: utf8);
    final segments = _parseVadSegments(vadResult.stdout as String);
    if (segments.length <= 1) return _whisperArgs(wavPath, whisperArgsFn(wavPath));
    final dir = await Directory.systemTemp.createTemp('kotoba_vad');
    final parts = <String>[];
    try {
      for (var i = 0; i < segments.length; i++) {
        final segFile = '${dir.path}/seg$i.wav';
        final start = (segments[i].start - 100) < 0 ? 0 : segments[i].start - 100;
        final end = segments[i].end + 100;
        await Process.run('ffmpeg', ['-y', '-i', wavPath,
          '-ss', (start / 1000).toStringAsFixed(3), '-to', (end / 1000).toStringAsFixed(3), segFile]);
        if (!File(segFile).existsSync()) continue;
        final text = await _whisperArgs(segFile, whisperArgsFn(segFile));
        if (text.isNotEmpty) parts.add(text);
      }
    } finally {
      try { await dir.delete(recursive: true); } catch (_) {}
    }
    return parts.isEmpty ? '' : parts.join(' ');
  }

  // ══════════════════════════════════════════════════════════════════
  //  CORE: VAD 200ms + params on non-VAD clips
  //  When VAD splits → use VAD-split whisper (no params needed, already optimal)
  //  When VAD fails (single segment) → use whisper WITH params (try to improve)
  //  Total = VAD clips (fixed) + non-VAD clips (param-improved)
  // ══════════════════════════════════════════════════════════════════

  // First: identify which clips VAD 200ms splits vs doesn't.
  final vadBin = '/home/finestcrtn/.local/share/kotoba-llama/whisper.cpp/build/bin/whisper-vad-speech-segments';
  final sileroModel = '/home/finestcrtn/.local/share/kotoba-models/ggml-silero-v6.2.0.bin';
  final clipVadStatus = <String, bool>{}; // true = VAD splits this clip
  for (final clip in clips) {
    final wavPath = '$corpusRoot/${clip.wav}';
    final dur = await _audioDurationMs(wavPath);
    if (dur < 3000) { clipVadStatus[clip.id] = false; continue; }
    final r = await Process.run(vadBin, [
      '-vm', sileroModel, '-f', wavPath, '-vt', '0.5', '-vsd', '200', '-vspd', '250', '-np',
    ], stdoutEncoding: utf8, stderrEncoding: utf8);
    final segs = _parseVadSegments(r.stdout as String);
    clipVadStatus[clip.id] = segs.length > 1;
  }
  final vadYes = clips.where((c) => clipVadStatus[c.id] == true).length;
  final vadNo = clips.where((c) => clipVadStatus[c.id] != true).length;
  stdout.writeln('VAD splits: $vadYes clips | No split: $vadNo clips');
  stdout.writeln('');

  // Eval: VAD clips use VAD-split, non-VAD clips use params.
  Future<List<_Result>> evalSmart(String label, List<String> Function(String wavPath) paramFn) async {
    final results = <_Result>[];
    for (final clip in clips) {
      final wavPath = '$corpusRoot/${clip.wav}';
      if (!File(wavPath).existsSync()) continue;
      String hyp;
      if (clipVadStatus[clip.id] == true) {
        // VAD splits → use VAD-split whisper (always bs=5,bo=5)
        hyp = await _vad200Custom((_) => ['-bs', '5', '-bo', '5'], wavPath);
      } else {
        // No VAD split → use whisper WITH custom params
        hyp = await _whisperArgs(wavPath, paramFn(wavPath));
      }
      final sim = similarity(clip.text, hyp);
      final lidOk = _lidOk(clip.lang, hyp);
      results.add(_Result(clip, hyp, sim, lidOk));
    }
    final row = _SweepRow(SweepConfig(label: label), _meanSim(results), 0, _mixedAvg(results), results);
    allRows.add(row);
    _printConfigResult('smart', label, results);
    return results;
  }

  // ══════════════════════════════════════════════════════════════════
  //  BASELINE: VAD200 only (no params on non-VAD clips)
  // ══════════════════════════════════════════════════════════════════
  await evalSmart('V200-only', (_) => ['-bs', '5', '-bo', '5']);

  // ══════════════════════════════════════════════════════════════════
  //  SWEEP: each param ON non-VAD clips (VAD clips stay unchanged)
  // ══════════════════════════════════════════════════════════════════
  // Entropy threshold — lower = more conservative decoder
  for (final et in ['0.5', '1.0', '1.5', '2.0', '2.4', '3.0']) {
    await evalSmart('et=$et', (_) => ['-bs', '5', '-bo', '5', '-et', et]);
  }
  // Suppress non-speech tokens
  await evalSmart('sns', (_) => ['-bs', '5', '-bo', '5', '-sns']);
  // Split on word
  await evalSmart('sow', (_) => ['-bs', '5', '-bo', '5', '-sow']);
  // Carry prompt
  await evalSmart('carry', (_) => ['-bs', '5', '-bo', '5', '--prompt', 'Japanese English', '--carry-initial-prompt']);
  // Beam size on non-VAD clips
  for (final bs in [1, 3, 7, 10]) {
    await evalSmart('bs=$bs', (_) => ['-bs', '$bs', '-bo', '5']);
  }
  // Best-of on non-VAD clips
  for (final bo in [1, 3, 7, 10]) {
    await evalSmart('bo=$bo', (_) => ['-bs', '5', '-bo', '$bo']);
  }
  // Combined: et + sns
  await evalSmart('et1.5+sns', (_) => ['-bs', '5', '-bo', '5', '-et', '1.5', '-sns']);
  // Combined: et + carry
  await evalSmart('et1.5+carry', (_) => ['-bs', '5', '-bo', '5', '-et', '1.5', '--prompt', 'Japanese English', '--carry-initial-prompt']);
  // Combined: all good params
  await evalSmart('ALL', (_) => ['-bs', '5', '-bo', '5', '-et', '1.5', '-sns', '--prompt', 'Japanese English', '--carry-initial-prompt']);

  // ── FINAL SORTED RESULTS ──
  allRows.sort((a, b) => b.meanSim.compareTo(a.meanSim));
  stdout.writeln('');
  stdout.writeln('═' * 72);
  stdout.writeln(' ALL RESULTS — sorted by mean similarity');
  stdout.writeln('═' * 72);
  for (var i = 0; i < allRows.length; i++) {
    final r = allRows[i];
    final rank = (i + 1).toString().padLeft(2);
    stdout.writeln('#$rank ${r.cfg.label.padRight(30)} '
        'mean=${r.meanSim.toStringAsFixed(3)} mixed=${r.mixedAvg.toStringAsFixed(3)}');
  }

  // Per-clip for best
  final top = allRows.first;
  stdout.writeln('');
  stdout.writeln('─' * 72);
  stdout.writeln(' BEST: ${top.cfg.label}');
  stdout.writeln('─' * 72);
  for (final r in top.results) {
    final lidStr = r.hyp.isEmpty ? ' - ' : (r.lidOk ? ' ✓ ' : ' ✗ ');
    stdout.writeln('${r.clip.id.padRight(5)} ${r.clip.lang.padRight(6)} '
        '${r.sim.toStringAsFixed(3).padLeft(6)} $lidStr '
        '${r.clip.text} → ${r.hyp.isEmpty ? "(missing)" : r.hyp}');
  }
}

Future<String> _vadSplitMultiPass(String binary, String model, String wavPath, int silenceMs) async {
  final vadBin = '/home/finestcrtn/.local/share/kotoba-llama/whisper.cpp/build/bin/whisper-vad-speech-segments';
  final sileroModel = '/home/finestcrtn/.local/share/kotoba-models/ggml-silero-v6.2.0.bin';
  final vadResult = await Process.run(vadBin, [
    '-vm', sileroModel, '-f', wavPath,
    '-vt', '0.5', '-vsd', silenceMs.toString(), '-vspd', '250', '-np',
  ], stdoutEncoding: utf8, stderrEncoding: utf8);
  final segments = _parseVadSegments(vadResult.stdout as String);
  if (segments.length <= 1) {
    final auto = await _whisperForced(binary, model, wavPath, 'auto');
    final fJa = await _whisperForced(binary, model, wavPath, 'ja');
    final fEn = await _whisperForced(binary, model, wavPath, 'en');
    final a = similarity('', auto), j = similarity('', fJa), e = similarity('', fEn);
    if (a >= j && a >= e) return auto; if (j > a && j >= e) return fJa; return fEn;
  }
  final dir = await Directory.systemTemp.createTemp('kotoba_vad');
  final parts = <String>[];
  try {
    for (var i = 0; i < segments.length; i++) {
      final segFile = '${dir.path}/seg$i.wav';
      final start = (segments[i].start - 100) < 0 ? 0 : segments[i].start - 100;
      final end = segments[i].end + 100;
      await Process.run('ffmpeg', ['-y', '-i', wavPath,
        '-ss', (start / 1000).toStringAsFixed(3), '-to', (end / 1000).toStringAsFixed(3), segFile]);
      if (!File(segFile).existsSync()) continue;
      final auto = await _whisperForced(binary, model, segFile, 'auto');
      final fJa = await _whisperForced(binary, model, segFile, 'ja');
      final fEn = await _whisperForced(binary, model, segFile, 'en');
      final a = similarity('', auto), j = similarity('', fJa), e = similarity('', fEn);
      String best;
      if (a >= j && a >= e) best = auto; else if (j > a && j >= e) best = fJa; else best = fEn;
      if (best.isNotEmpty) parts.add(best);
    }
  } finally {
    try { await dir.delete(recursive: true); } catch (_) {}
  }
  return parts.isEmpty ? '' : parts.join(' ');
}

String _detectWhisperLang(String hyp, Clip clip) {
  // Simple heuristic: check which script dominates.
  final hasJp = _hasKana(hyp) || _hasKanji(hyp);
  final hasRu = _hasCyrillic(hyp);
  final hasEn = _hasLatin(hyp);
  final count = (hasJp ? 1 : 0) + (hasRu ? 1 : 0) + (hasEn ? 1 : 0);
  if (count >= 2) return 'mixed';
  if (hasJp) return 'ja';
  if (hasRu) return 'ru';
  if (hasEn) return 'en';
  return 'unknown';
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
Future<void> main(List<String> args) async {
  var engine = 'whisper';
  var sweep = false;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--engine':
        engine = args[++i];
      case '--sweep':
        sweep = true;
      case '--help':
        stdout.writeln('Usage: dart run tool/stt_eval.dart '
            '[--engine whisper] [--sweep]');
        exit(0);
    }
  }

  // Resolve --whisper-binary / --whisper-model if provided.
  var whisperBin = _whisperBinary;
  var whisperMdl = _whisperModel;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--whisper-binary') {
      whisperBin = args[++i];
    }
    if (args[i] == '--whisper-model') {
      whisperMdl = args[++i];
    }
  }

  // Load manifest.
  final corpusRoot = 'test/fixtures/stt_corpus';
  final manifestFile = File('$corpusRoot/manifest.jsonl');
  if (!manifestFile.existsSync()) {
    stderr.writeln('ERROR: manifest not found at ${manifestFile.path}');
    exit(2);
  }
  final clips = manifestFile
      .readAsLinesSync()
      .where((l) => l.trim().isNotEmpty)
      .map((l) => Clip.fromJson(jsonDecode(l) as Map<String, dynamic>))
      .toList();

  if (sweep && engine == 'whisper') {
    await _runWhisperSweep(whisperBin, clips, corpusRoot);
  } else {
    final EvalSttEngine stt;
    switch (engine) {
      case 'whisper':
        stt = WhisperEvalEngine(binary: whisperBin, model: whisperMdl);
      default:
        stderr.writeln('ERROR: unknown engine "$engine"');
        exit(2);
    }
    await _runSingle(stt, clips, corpusRoot);
  }
}

Future<void> _runSingle(EvalSttEngine stt, List<Clip> clips, String corpusRoot) async {
  stdout.writeln('═' * 72);
  stdout.writeln(' Kotoba STT Eval — engine: ${stt.name}');
  stdout.writeln(' ${clips.length} clips');
  stdout.writeln('═' * 72);

  await stt.load();
  final results = <_Result>[];
  for (final clip in clips) {
    final wavPath = '$corpusRoot/${clip.wav}';
    if (!File(wavPath).existsSync()) {
      results.add(_Result(clip, '', 0, false));
      continue;
    }
    stdout.writeln('Clip ${clip.id} [${clip.lang}] "${clip.note ?? ""}"');
    stdout.writeln('  ref: "${clip.text}"');
    final hyp = await stt.transcribe(wavPath);
    stdout.writeln('  hyp: "$hyp"');
    final sim = similarity(clip.text, hyp);
    final lidOk = _lidOk(clip.lang, hyp);
    stdout.writeln('  similarity=${sim.toStringAsFixed(3)} lidOk=$lidOk');
    results.add(_Result(clip, hyp, sim, lidOk));
    stdout.writeln('');
  }
  await stt.release();

  final present = results.where((r) => r.hyp.isNotEmpty || File('$corpusRoot/${r.clip.wav}').existsSync()).toList();
  if (present.isEmpty) { stdout.writeln('No clips evaluated.'); return; }
  final meanSim = present.map((r) => r.sim).reduce((a, b) => a + b) / present.length;
  final lidAcc = present.where((r) => r.lidOk).length / present.length;

  stdout.writeln('═' * 72);
  stdout.writeln(' Aggregate');
  stdout.writeln('═' * 72);
  stdout.writeln(' mean similarity: ${meanSim.toStringAsFixed(3)}');
  stdout.writeln(' LID accuracy:    ${(lidAcc * 100).toStringAsFixed(1)}%');
  stdout.writeln('');
  stdout.writeln('${"ID".padRight(5)} ${"lang".padRight(6)} ${"sim".padRight(6)} LID  reference / hypothesis');
  for (final r in results) {
    final simStr = r.hyp.isEmpty ? '  N/A' : r.sim.toStringAsFixed(3).padLeft(6);
    final lidStr = r.hyp.isEmpty ? ' - ' : (r.lidOk ? ' ✓ ' : ' ✗ ');
    stdout.writeln('${r.clip.id.padRight(5)} ${r.clip.lang.padRight(6)} $simStr $lidStr '
        '${r.clip.text} → ${r.hyp.isEmpty ? "(missing)" : r.hyp}');
  }
}

void _printConfigResult(String tag, String label, List<_Result> results) {
  final sims = results.map((r) => r.sim).toList();
  final meanSim = sims.isEmpty ? 0.0 : sims.reduce((a, b) => a + b) / sims.length;
  final lidAcc = results.where((r) => r.lidOk).length /
      (results.isEmpty ? 1 : results.length);
  final mixedAvg = _mixedAvg(results);
  stdout.writeln('[$tag] ${label.padRight(42)} mean=${meanSim.toStringAsFixed(3)} '
      'lid=${(lidAcc * 100).toStringAsFixed(0)}% mixed=${mixedAvg.toStringAsFixed(3)}');
}

double _meanSim(List<_Result> r) =>
    r.isEmpty ? 0.0 : r.map((x) => x.sim).reduce((a, b) => a + b) / r.length;

double _mixedAvg(List<_Result> results) {
  final mixed = results.where((r) => r.clip.lang == 'mixed').map((r) => r.sim).toList();
  return mixed.isEmpty ? 0.0 : mixed.reduce((a, b) => a + b) / mixed.length;
}

class _SweepRow {
  final SweepConfig cfg;
  final double meanSim;
  final double lidAcc;
  final double mixedAvg;
  final List<_Result> results;
  _SweepRow(this.cfg, this.meanSim, this.lidAcc, this.mixedAvg, this.results);
}

bool _lidOk(String expectedLang, String hyp) {
  if (hyp.isEmpty) return false;
  final hasJp = hyp.runes.any((r) =>
      (r >= 0x3040 && r <= 0x30FF) || (r >= 0x4E00 && r <= 0x9FFF));
  final hasRu = hyp.runes.any((r) => r >= 0x0400 && r <= 0x04FF);
  final hasEn = hyp.runes.any((r) =>
      (r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A));

  switch (expectedLang) {
    case 'ja':
      return hasJp;
    case 'en':
      return hasEn;
    case 'ru':
      return hasRu;
    case 'mixed':
      // At least two of the expected scripts present.
      final expected = <bool>[
        hasJp,
        hasRu,
        hasEn,
      ];
      return expected.where((e) => e).length >= 2;
    default:
      return false;
  }
}

class _Result {
  final Clip clip;
  final String hyp;
  final double sim;
  final bool lidOk;
  _Result(this.clip, this.hyp, this.sim, this.lidOk);
}
