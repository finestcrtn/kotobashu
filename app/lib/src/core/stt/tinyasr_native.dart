// TinyASR native runtime: model pool, pair-restricted LID and decoding.
//
// Owns every native pointer. Never called from the UI isolate — [TinyAsrEngine]
// forwards through [TinyAsrWorker] so a 200–800 ms decode cannot jank a frame.
//
// Memory rule: at most TWO `.tzf` packs are resident at once, one for each
// language of the active pair (a shared pack counts once). tinylid + Silero VAD
// are loaded once and stay resident for the session.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../models/tinyasr_manifest.dart';
import 'stt_result.dart';
import 'tinyasr_ffi.dart';

/// Minimum amount of VAD-detected speech worth decoding.
const double kTinyAsrMinSpeechSec = 0.25;

/// Below this, acoustic LID is unreliable and the pair fallback rule applies.
const double kTinyAsrShortUtteranceSec = 0.75;

/// Restricted scores closer than this are treated as a tie.
const double kTinyAsrNearTieMargin = 0.05;

typedef _SpeechRange = ({
  int start,
  int end,
  double ns,
  double ts,
  bool confident,
  String winner,
});

class TinyAsrChunkInfo {
  const TinyAsrChunkInfo({
    required this.startSample,
    required this.endSample,
    required this.lang,
    required this.text,
    required this.scores,
    required this.margin,
    required this.confident,
    required this.usedFallback,
    required this.usedSessionRetry,
  });

  final int startSample;
  final int endSample;
  final String lang;
  final String text;
  final Map<String, double> scores;
  final double margin;
  final bool confident;
  final bool usedFallback;
  final bool usedSessionRetry;

  double get startSec => startSample / 16000.0;
  double get endSec => endSample / 16000.0;

  Map<String, dynamic> toJson() => {
        'start': startSample,
        'end': endSample,
        'lang': lang,
        'text': text,
        'scores': scores,
        'margin': margin,
        'confident': confident,
        'usedFallback': usedFallback,
        'usedSessionRetry': usedSessionRetry,
      };

  static TinyAsrChunkInfo fromJson(Map<String, dynamic> j) => TinyAsrChunkInfo(
        startSample: (j['start'] as num?)?.toInt() ?? 0,
        endSample: (j['end'] as num?)?.toInt() ?? 0,
        lang: (j['lang'] as String?) ?? '',
        text: (j['text'] as String?) ?? '',
        scores: j['scores'] is Map
            ? {
                for (final e in (j['scores'] as Map).entries)
                  e.key.toString(): (e.value as num).toDouble(),
              }
            : const {},
        margin: ((j['margin'] as num?) ?? 0).toDouble(),
        confident: j['confident'] == true,
        usedFallback: j['usedFallback'] == true,
        usedSessionRetry: j['usedSessionRetry'] == true,
      );
}

class TinyAsrDecodeResult {
  const TinyAsrDecodeResult({
    required this.text,
    required this.lang,
    required this.scores,
    required this.speechSec,
    required this.margin,
    required this.usedFallback,
    required this.usedSessionRetry,
    this.chunks = const [],
  });

  final String text;
  final String lang;
  final Map<String, double> scores;
  final double speechSec;
  final double margin;
  final bool usedFallback;
  final bool usedSessionRetry;
  final List<TinyAsrChunkInfo> chunks;
}

class TinyAsrNative {
  TinyAsrNative({
    required this.libraryPath,
    required this.modelsDir,
    this.threads = 2,
    String native = 'en',
    String target = 'ja',
  })  : _native = native,
        _target = target;

  final String libraryPath;
  final String modelsDir;
  final int threads;

  String _native;
  String _target;
  String? _lastTurnLanguage;

  TinyAsrBindings? _bindings;
  Pointer<Void> _lid = nullptr;
  int _lidCount = 0;
  Map<String, int> _lidIndex = const {};
  final Map<String, Pointer<Void>> _packs = {};

  bool get isLoaded => _bindings != null;

  /// Diagnostic: names of packs currently loaded (0–2 in normal use).
  List<String> get loadedPacks => _packs.keys.toList(growable: false);

  String get nativeLanguage => _native;
  String get targetLanguage => _target;

  void updateLanguagePair({required String native, required String target}) {
    _native = native.toLowerCase();
    _target = target.toLowerCase();
    if (_bindings != null) _syncPacks();
  }

  /// Load tinylid, VAD and the active pair's packs. Safe to call repeatedly.
  void load() {
    if (_bindings != null) {
      _syncPacks();
      return;
    }
    final b = TinyAsrBindings.open(libraryPath);
    final vadBytes = File('$modelsDir/silero_vad.onnx').readAsBytesSync();
    final lidBytes = File('$modelsDir/tinylid.bin').readAsBytesSync();

    final lidBuf = calloc<Uint8>(lidBytes.length);
    lidBuf.asTypedList(lidBytes.length).setAll(0, lidBytes);
    final lid = b.lidLoad(lidBuf, lidBytes.length);
    calloc.free(lidBuf);
    if (lid == nullptr) {
      throw StateError('TinyASR: tinylid.bin could not be loaded');
    }

    final vadBuf = calloc<Uint8>(vadBytes.length);
    vadBuf.asTypedList(vadBytes.length).setAll(0, vadBytes);
    final vadOk = b.lidSetVad(lid, vadBuf, vadBytes.length);
    calloc.free(vadBuf);
    if (vadOk != 0) {
      b.lidFree(lid);
      throw StateError('TinyASR: silero_vad.onnx could not be loaded');
    }

    b.lidSetThreads(lid, threads);
    final count = b.lidNumLanguages(lid);
    final index = <String, int>{};
    for (var i = 0; i < count; i++) {
      index[readCString(b.lidLanguage(lid, i))] = i;
    }
    _lid = lid;
    _lidCount = count;
    _lidIndex = index;
    _bindings = b;
    _syncPacks();
  }

  /// Free every native handle. Called on dispose / isolate shutdown.
  void dispose() {
    final b = _bindings;
    if (b == null) return;
    for (final p in _packs.values) {
      b.freeModels(p);
    }
    _packs.clear();
    if (_lid != nullptr) {
      b.lidFree(_lid);
      _lid = nullptr;
    }
    _bindings = null;
  }

  /// Keep only the packs the active pair needs; unload the rest immediately.
  void _syncPacks() {
    final b = _bindings;
    if (b == null) return;
    final needed = {
      for (final p in TinyAsrManifest.packsForPair(_native, _target)) p,
    };
    final neededNames = needed.map((p) => p.name).toSet();
    for (final name in _packs.keys.toList()) {
      if (!neededNames.contains(name)) {
        b.freeModels(_packs.remove(name)!);
      }
    }
    for (final pack in needed) {
      if (_packs.containsKey(pack.name)) continue;
      _loadPack(b, pack);
    }
  }

  void _loadPack(TinyAsrBindings b, TinyAsrPack pack) {
    final asrPath = '$modelsDir/${pack.localName}';
    final vadPath = '$modelsDir/${TinyAsrManifest.sileroVad.localName}';
    if (!File(asrPath).existsSync()) {
      throw StateError('TinyASR pack missing: $asrPath');
    }
    if (!File(vadPath).existsSync()) {
      throw StateError('TinyASR VAD missing: $vadPath');
    }
    final asrUtf8 = asrPath.toNativeUtf8();
    final vadUtf8 = vadPath.toNativeUtf8();
    final err = calloc<Uint8>(512).cast<Utf8>();
    try {
      final m = b.loadFile(asrUtf8, vadUtf8, err, 512);
      if (m == nullptr) {
        throw StateError(
            'TinyASR failed to load ${pack.name}: ${readCString(err)}');
      }
      b.setThreads(m, threads);
      _packs[pack.name] = m;
    } finally {
      calloc.free(asrUtf8);
      calloc.free(vadUtf8);
      calloc.free(err);
    }
  }

  /// Decode one utterance. [language] forces a single language and bypasses LID.
  TinyAsrDecodeResult decode(Float32List pcm16k, {String? language}) {
    final b = _bindings;
    if (b == null) throw StateError('TinyAsrNative.load() was not called');
    if (pcm16k.isEmpty) {
      return const TinyAsrDecodeResult(
        text: '',
        lang: '',
        scores: {},
        speechSec: 0,
        margin: 0,
        usedFallback: false,
        usedSessionRetry: false,
      );
    }

    final samples = allocFloats(pcm16k);
    Pointer<Float> probs = nullptr;
    Pointer<Float> restricted = nullptr;
    Pointer<Int64> starts = nullptr;
    Pointer<Int64> ends = nullptr;
    Pointer<Utf8> pairUtf8 = nullptr;
    try {
      if (language != null) {
        final lang = language.toLowerCase();
        // Never decode a language outside the active pair, even when forced.
        if (lang != _native && lang != _target) {
          return TinyAsrDecodeResult(
            text: '',
            lang: lang,
            scores: const {},
            speechSec: 0,
            margin: 0,
            usedFallback: false,
            usedSessionRetry: false,
          );
        }
        const padSamples = 4800;
        final paddedLen = pcm16k.length + padSamples * 2;
        final padded = calloc<Float>(paddedLen);
        String text;
        try {
          padded
              .asTypedList(paddedLen)
              .setRange(padSamples, padSamples + pcm16k.length, pcm16k);
          text = _decodeWithLanguage(b, lang, padded, paddedLen);
        } finally {
          calloc.free(padded);
        }
        return TinyAsrDecodeResult(
          text: text,
          lang: lang,
          scores: {},
          speechSec: pcm16k.length / 16000.0,
          margin: 0,
          usedFallback: false,
          usedSessionRetry: false,
        );
      }

      // 1. VAD ranges from TinyASR's own Silero VAD: 64 ms of quiet ends a
      //    range, 30 ms of context around it. Fine-grained enough to split on
      //    short pauses; only real speech is kept (no 30 s padding).
      const maxRanges = 512;
      starts = calloc<Int64>(maxRanges);
      ends = calloc<Int64>(maxRanges);
      final count = b.lidSpeechRanges(
          _lid, samples, pcm16k.length, 64, 30, starts, ends, maxRanges);
      if (count <= 0) {
        return const TinyAsrDecodeResult(
          text: '',
          lang: '',
          scores: {},
          speechSec: 0,
          margin: 0,
          usedFallback: false,
          usedSessionRetry: false,
        );
      }

      probs = calloc<Float>(_lidCount);
      restricted = calloc<Float>(_lidCount);
      pairUtf8 = '$_native,$_target'.toNativeUtf8();

      final rawRanges = <({int start, int end})>[];
      var totalSpeechSamples = 0;
      for (var i = 0; i < count; i++) {
        final s = starts[i].clamp(0, pcm16k.length);
        final e = ends[i].clamp(0, pcm16k.length);
        if (e <= s) continue;
        rawRanges.add((start: s, end: e));
        totalSpeechSamples += e - s;
      }
      final speechSec = totalSpeechSamples / 16000.0;
      if (rawRanges.isEmpty || speechSec < kTinyAsrMinSpeechSec) {
        return TinyAsrDecodeResult(
          text: '',
          lang: '',
          scores: const {},
          speechSec: speechSec,
          margin: 0,
          usedFallback: false,
          usedSessionRetry: false,
        );
      }

      // 2. Pair-restricted LID per VAD range: predict all classes once,
      //    restrict to the active pair, compare ONLY those two languages.
      _SpeechRange scoreSlice(int start, int end) {
        final len = end - start;
        final rc = b.lidPredict(
            _lid, samples.elementAt(start), len, 16000, 0, probs);
        var ns = 0.0;
        var ts = 0.0;
        if (rc == 0) {
          b.lidRestrict(_lid, probs, pairUtf8, restricted);
          ns = _scoreOf(restricted, _native);
          ts = _scoreOf(restricted, _target);
        }
        final diff = ts - ns;
        final winner = diff.abs() < 1e-6
            ? _target
            : (diff > 0 ? _target : _native);
        return (
          start: start,
          end: end,
          ns: ns,
          ts: ts,
          confident: diff.abs() >= kTinyAsrNearTieMargin,
          winner: winner,
        );
      }

      // Zero-pause code-switch fallback: if a long confident range is acoustic
      // language A at its start and language B at its end, split at the quietest
      // point between them and recurse. Only fires when both windows are
      // confident and disagree, so normal single-language speech and paused
      // mixed turns are untouched.
      List<_SpeechRange> splitByLanguageSwitch(int start, int end, int depth) {
        final whole = scoreSlice(start, end);
        final len = end - start;
        if (depth >= 3 || !whole.confident || len < 32000) {
          return [whole];
        }
        final win = len * 45 ~/ 100 < 16000 ? len * 45 ~/ 100 : 16000;
        if (win < 8000) return [whole];
        final head = scoreSlice(start, start + win);
        final tail = scoreSlice(end - win, end);
        if (!head.confident ||
            !tail.confident ||
            head.winner == tail.winner) {
          return [whole];
        }
        final lo = start + len * 25 ~/ 100;
        final hi = end - len * 25 ~/ 100;
        var best = lo;
        var bestEnergy = double.infinity;
        for (var p = lo; p + 320 <= hi; p += 160) {
          var energy = 0.0;
          for (var j = 0; j < 320; j++) {
            final v = pcm16k[p + j];
            energy += v * v;
          }
          if (energy < bestEnergy) {
            bestEnergy = energy;
            best = p + 160;
          }
        }
        if (best <= start + 4000 || best >= end - 4000) return [whole];
        return [
          ...splitByLanguageSwitch(start, best, depth + 1),
          ...splitByLanguageSwitch(best, end, depth + 1),
        ];
      }

      // Ambiguous/near-tie ranges fall back to the pair's target (learning)
      // language; confident ranges keep their acoustic winner. A short range
      // is NOT forced to target when the acoustic scores are clear (e.g. a
      // single Russian word inside a Russian phrase).
      final scored = <_SpeechRange>[];
      for (final r in rawRanges) {
        for (final raw in splitByLanguageSwitch(r.start, r.end, 0)) {
          if (raw.confident) {
            scored.add(raw);
          } else {
            scored.add((
              start: raw.start,
              end: raw.end,
              ns: raw.ns,
              ts: raw.ts,
              confident: false,
              winner: _target,
            ));
          }
        }
      }

      // 3. Consecutive ranges assigned the same language are decoded together
      //    (keeps sentence context across pauses). A language change starts a
      //    new chunk.
      final chunks = <_SpeechRange>[];
      for (final r in scored) {
        if (chunks.isNotEmpty && chunks.last.winner == r.winner) {
          final last = chunks.last;
          final lastLen = last.end - last.start;
          final rLen = r.end - r.start;
          final total = lastLen + rLen;
          chunks[chunks.length - 1] = (
            start: last.start,
            end: r.end,
            ns: (last.ns * lastLen + r.ns * rLen) / total,
            ts: (last.ts * lastLen + r.ts * rLen) / total,
            confident: last.confident && r.confident,
            winner: last.winner,
          );
          continue;
        }
        chunks.add(r);
      }

      // One chunk covering the speech = the common single-language turn. Decode
      // the full original PCM so leading/trailing context is intact (this also
      // keeps learner-mistake transcripts stable on the session retry path).
      final singleChunkWhole = chunks.length == 1;

      final buffer = StringBuffer();
      var weightedNative = 0.0;
      var weightedTarget = 0.0;
      var totalWeight = 0;
      var usedFallback = false;
      var usedSessionRetry = false;
      var lastWinner = '';
      final chunkInfos = <TinyAsrChunkInfo>[];
      // TinyASR's file/session decoders need leading and trailing silence (its
      // internal VAD compresses speech and the EOU head reads a pause). A chunk
      // slice that starts/ends exactly on speech can decode empty (observed:
      // a 1.44 s Japanese line returned nothing until 0.3 s of zeros was added
      // on each side). Pad every chunk with 300 ms of silence.
      const padSamples = 4800;
      for (final chunk in chunks) {
        final srcStart = singleChunkWhole ? 0 : chunk.start;
        final srcLen =
            singleChunkWhole ? pcm16k.length : chunk.end - chunk.start;
        if (srcLen <= 0) continue;
        final chunkLen = chunk.end - chunk.start;
        final chunkSec = chunkLen / 16000.0;
        totalWeight += chunkLen;
        weightedNative += chunk.ns * chunkLen;
        weightedTarget += chunk.ts * chunkLen;

        final ambiguous =
            !chunk.confident || chunkSec < kTinyAsrShortUtteranceSec;
        if (ambiguous) usedFallback = true;
        final primary = chunk.winner;
        final secondary = primary == _target ? _native : _target;

        final paddedLen = srcLen + padSamples * 2;
        final padded = calloc<Float>(paddedLen);
        try {
          padded
              .asTypedList(paddedLen)
              .setRange(padSamples, padSamples + srcLen, pcm16k, srcStart);

          // 4. Full-context decode with a single explicit language.
          var usedLang = primary;
          var text = _usableText(
              _decodeWithLanguage(b, primary, padded, paddedLen));
          if (text.isEmpty && chunk.confident) {
            // Rare but product-critical: the file pass can blank on unusual
            // learner speech (clip 0010). The streaming session pass keeps the
            // learner's mistake verbatim, so retry once before giving up.
            text = _usableText(
                _decodeWithSession(b, primary, padded, paddedLen));
            usedSessionRetry = usedSessionRetry || text.isNotEmpty;
          }
          if (text.isEmpty) {
            // Short/ambiguous chunk where LID picked the wrong member of the
            // pair: try the other selected language before dropping the chunk.
            text = _usableText(
                _decodeWithLanguage(b, secondary, padded, paddedLen));
            if (text.isNotEmpty) {
              usedLang = secondary;
            } else {
              text = _usableText(
                  _decodeWithSession(b, secondary, padded, paddedLen));
              if (text.isNotEmpty) {
                usedLang = secondary;
                usedSessionRetry = true;
              }
            }
          }
          if (text.isEmpty && !chunk.confident) {
            text = _usableText(
                _decodeWithSession(b, primary, padded, paddedLen));
            usedSessionRetry = usedSessionRetry || text.isNotEmpty;
          }
          if (text.isEmpty) continue;
          if (buffer.isNotEmpty) buffer.write(' ');
          buffer.write(text);
          lastWinner = usedLang;
          _lastTurnLanguage = usedLang;
          chunkInfos.add(TinyAsrChunkInfo(
            startSample: singleChunkWhole ? 0 : chunk.start,
            endSample: singleChunkWhole ? pcm16k.length : chunk.end,
            lang: usedLang,
            text: text,
            scores: <String, double>{_native: chunk.ns, _target: chunk.ts},
            margin: (chunk.ts - chunk.ns).abs(),
            confident: chunk.confident,
            usedFallback: ambiguous,
            usedSessionRetry: usedSessionRetry,
          ));
        } finally {
          calloc.free(padded);
        }
      }

      final avgNative =
          totalWeight == 0 ? 0.0 : weightedNative / totalWeight;
      final avgTarget =
          totalWeight == 0 ? 0.0 : weightedTarget / totalWeight;
      final scores = <String, double>{_native: avgNative, _target: avgTarget};
      final overallMargin = (avgTarget - avgNative).abs();
      final lang = lastWinner.isNotEmpty
          ? lastWinner
          : (avgTarget > avgNative ? _target : _native);
      return TinyAsrDecodeResult(
        text: buffer.toString().trim(),
        lang: lang,
        scores: scores,
        speechSec: speechSec,
        margin: overallMargin,
        usedFallback: usedFallback,
        usedSessionRetry: usedSessionRetry,
        chunks: chunkInfos,
      );
    } finally {
      if (pairUtf8 != nullptr) calloc.free(pairUtf8);
      if (ends != nullptr) calloc.free(ends);
      if (starts != nullptr) calloc.free(starts);
      if (restricted != nullptr) calloc.free(restricted);
      if (probs != nullptr) calloc.free(probs);
      calloc.free(samples);
    }
  }

  double _scoreOf(Pointer<Float> restricted, String lang) {
    final i = _lidIndex[lang];
    if (i == null) return 0.0;
    return restricted[i];
  }

  /// Drops punctuation-only artefacts (e.g. a lone "。") from a short chunk.
  static String _usableText(String text) {
    final t = text.trim();
    if (t.isEmpty) return '';
    final content = t.replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '');
    return content.isEmpty ? '' : t;
  }

  Pointer<Void>? _modelsFor(String lang) {
    final pack = TinyAsrManifest.packFor(lang);
    if (pack == null) return null;
    return _packs[pack.name];
  }

  String _decodeWithLanguage(
      TinyAsrBindings b, String lang, Pointer<Float> samples, int n) {
    final m = _modelsFor(lang);
    if (m == null) return '';
    return _decodeFile(b, m, lang, samples, n);
  }

  String _decodeFile(TinyAsrBindings b, Pointer<Void> m, String lang,
      Pointer<Float> samples, int n) {
    final langUtf8 = lang.toNativeUtf8();
    final err = calloc<Uint8>(512).cast<Utf8>();
    Pointer<Void> f = nullptr;
    try {
      f = b.fileNew(m, langUtf8, 0, err, 512);
      if (f == nullptr) return '';
      b.filePush(f, samples, n);
      b.fileFinish(f);
      final out = StringBuffer();
      while (true) {
        final ptr = b.fileNext(f);
        if (ptr == nullptr) break;
        final piece = _textFromWordList(readCString(ptr));
        if (piece.isEmpty) continue;
        if (out.isNotEmpty) out.write(' ');
        out.write(piece);
      }
      return out.toString().trim();
    } finally {
      if (f != nullptr) b.fileFree(f);
      calloc.free(langUtf8);
      calloc.free(err);
    }
  }

  String _decodeWithSession(TinyAsrBindings b, String lang,
      Pointer<Float> samples, int n) {
    final m = _modelsFor(lang);
    if (m == null) return '';
    final langUtf8 = lang.toNativeUtf8();
    final err = calloc<Uint8>(512).cast<Utf8>();
    Pointer<Void> s = nullptr;
    try {
      s = b.sessionNew(m, langUtf8, nullptr, 4, 0, err, 512);
      if (s == nullptr) return '';
      final out = StringBuffer();
      void collect(Pointer<Utf8> events) {
        if (events == nullptr) return;
        final text = _textFromEvents(readCString(events));
        if (text.isEmpty) return;
        if (out.isNotEmpty) out.write(' ');
        out.write(text);
      }

      collect(b.sessionPush(s, samples, n));
      collect(b.sessionFinish(s));
      return out.toString().trim();
    } finally {
      if (s != nullptr) b.sessionFree(s);
      calloc.free(langUtf8);
      calloc.free(err);
    }
  }

  /// `[{"text":"...","start":..,"end":..,"join":true?}, ...]` -> text.
  static String _textFromWordList(String json) {
    try {
      final list = jsonDecode(json) as List;
      return _joinWords(list);
    } catch (_) {
      return '';
    }
  }

  /// Session events -> committed words only (partials are ignored).
  static String _textFromEvents(String json) {
    try {
      final events = jsonDecode(json) as List;
      final words = <Map<String, dynamic>>[];
      for (final e in events) {
        if (e is! Map) continue;
        if (e['type'] == 'commit' || e['type'] == 'replace') {
          final ws = e['words'];
          if (ws is List) {
            for (final w in ws) {
              if (w is Map) words.add(Map<String, dynamic>.from(w));
            }
          }
        }
      }
      return _joinWords(words);
    } catch (_) {
      return '';
    }
  }

  static String _joinWords(List<dynamic> words) {
    final out = StringBuffer();
    var first = true;
    for (final raw in words) {
      if (raw is! Map) continue;
      final text = (raw['text'] ?? '').toString();
      if (text.isEmpty) continue;
      final join = raw['join'] == true;
      if (!first && !join) out.write(' ');
      out.write(text);
      first = false;
    }
    return out.toString();
  }
}

/// Convenience: returns RawTranscript with the decoded language.
RawTranscript toRawTranscript(TinyAsrDecodeResult r) =>
    RawTranscript(text: r.text, lang: r.lang);
