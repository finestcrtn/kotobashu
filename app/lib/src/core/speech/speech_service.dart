import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show ValueNotifier, debugPrint, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:audioplayers/audioplayers.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../debug/debug_log.dart';
import '../storage/app_paths.dart';
import '../storage/app_paths_flutter.dart';
import '../models/model_downloader.dart' show formatBytes;
import '../models/tts_model_catalog.dart';
import '../stt/language_pair.dart';
import '../stt/script_check.dart';
import '../platform/app_platform.dart';
import '../models/stt_model_catalog.dart';
import '../stt/android_whisper_engine.dart';
import '../stt/stt_model_locator.dart';
import '../stt/stt_service.dart';
import '../stt/whisper_engine.dart';
import '../text/wire_clean.dart';
import 'play_gap.dart';
import 'voice_bank.dart';
import 'voice_catalog.dart';
import 'wav.dart';
import '../lang/pack_checks.dart';
import 'for_speech.dart';
import 'ordered_segment_queue.dart';
import 'pcm_silence_trimmer.dart';
import 'tts_segmenter.dart';
import 'tts_language_labeler.dart';
import 'speech_worker.dart';
import 'edge_audio_file.dart';
import 'edge_tts_client.dart';

/// TTS reads kana/Han (Japanese) and Hangul (Korean) noticeably faster than
/// Latin text at the same speed setting. Multiply the user's global speed by
/// this factor for those scripts. 0.8 means 20% slower; change this ONE value
/// to tune the slowdown. The settings UI and the stored config keep showing
/// the user's own speed — only the synthesis call is adjusted.
const double kCjkTtsSpeedFactor = 0.8;

/// Send an explicit per-segment language code to Supertonic. With this off the
/// model reverts to guessing the language from the text, which is the accent
/// bug this labeler exists to fix. Kept as a constant so an A/B comparison is
/// one edit rather than a rewrite.
const bool kTtsExplicitLanguage = true;

/// The speed to hand to the TTS worker for one text chunk.
///
/// The result is always clamped to the model's accepted range, so a user who
/// picks the slowest setting still gets a valid speed after the CJK slowdown.
double ttsSpeedForChunk(double globalSpeed, String chunk) {
  final scripts = ScriptCheck.profileOf(chunk);
  final adjusted = scripts.hasJapanese || scripts.hasHangul
      ? globalSpeed * kCjkTtsSpeedFactor
      : globalSpeed;
  return clampSpeechSpeed(adjusted);
}

class SpeakResult {
  final String path;
  final Duration duration;
  const SpeakResult(this.path, this.duration);
}

class _OggSegment {
  final String path;
  final int durationMs;

  /// Submission order. **Playback must follow this, not completion order.**
  ///
  /// Each segment is encoded by its own ffmpeg process and they are launched
  /// concurrently, so the one that finishes first is not the one submitted
  /// first. Appending on completion therefore played a reply backwards whenever
  /// the race went the other way -- "russian part. english part." came out
  /// swapped. One synthesis used to make that rare; splitting a reply into six
  /// segments made it the common case.
  final int order;

  const _OggSegment(this.path, this.durationMs, this.order);
}

/// A parsed WAV file: de-interleaved samples (one Float32List per channel),
/// the sample rate, and the channel count.
class _Wav {
  _Wav(this.channels, this.sampleRate, this.samples);
  final int channels;
  final int sampleRate;
  final List<Float32List> samples;
}

class SpeechService {
  SpeechService({this._modelsDirOverride, this._sttLocator, this._paths});

  /// Injected in tests and by the STT harness. When null, resolved from
  /// [AppPaths] at init.
  final SttModelLocator? _sttLocator;

  /// Pre-resolved paths. Null in tests that never touch STT.
  final AppPaths? _paths;

  /// Why STT is unavailable, or null when it is. Read by the UI so a dead
  /// microphone button can explain itself instead of just being dead.
  String? _sttMissingReason;
  String? get sttUnavailableReason => _sttMissingReason;

  /// Same idea for the voice: null when TTS loaded.
  String? _ttsMissingReason;
  String? get ttsUnavailableReason => _ttsMissingReason;

  /// True once a voice is loaded and replies can be spoken.
  ///
  /// The online provider needs no local model files, so with it enabled a
  /// reply is speakable even when Supertonic is not installed.
  bool get hasVoice => _worker != null || _onlineTts;

  /// Optional online TTS provider. Off by default: an install keeps working
  /// exactly as before until the user opts in from settings. The choice is a
  /// runtime mirror of [OnlineTtsController]; this field drives synthesis.
  bool _onlineTts = false;
  bool get onlineTts => _onlineTts;

  void setOnlineTts(bool enabled) {
    if (_onlineTts == enabled) return;
    _onlineTts = enabled;
    DebugLog.log('TTS-EDGE', enabled ? 'enabled' : 'disabled');
  }

  /// Lazily created: creating an HttpClient at boot would be wasted work on
  /// the (default) offline path, and tests never touch the network.
  EdgeTtsClient? _edgeTts;

  /// Online provider settings. Kept separate from the local model's voice id
  /// and speed so switching providers does not silently change the other one.
  /// Both are captured at the start of a reply, so a mid-reply settings change
  /// cannot make one reply switch speaker halfway through.
  String _onlineVoice = kEdgePersona;
  double _onlineSpeed = kDefaultSpeechSpeed;

  String get onlineVoice => _onlineVoice;

  double get onlineSpeed => _onlineSpeed;

  String setOnlineVoice(String persona) {
    _onlineVoice = edgePersonaFromConfig(persona);
    DebugLog.log('TTS-EDGE', 'persona=$_onlineVoice');
    return _onlineVoice;
  }

  double setOnlineSpeed(double v) {
    _onlineSpeed = clampSpeechSpeed(v);
    DebugLog.log('TTS-EDGE', 'speed=${_onlineSpeed.toStringAsFixed(2)}');
    return _onlineSpeed;
  }

  Future<AppPaths> _appPaths() async {
    final injected = _paths;
    if (injected != null) return injected;
    return AppPaths.fromProvider(
      supportDir: (await systemSupportDirectory()).path,
      // `getApplicationCacheDirectory()` is FOLDERID_LocalAppData on Windows —
      // mislabelled by the plugin, but exactly the non-roaming directory models
      // belong in.
      localAppData: (await getApplicationCacheDirectory()).path,
      cacheDir: (await getTemporaryDirectory()).path,
    );
  }

  /// When set (test/dev harness), models come from this directory instead of
  /// being extracted from the bundled assets via rootBundle — lets the service
  /// run under `flutter test` where assets/plugins are unavailable.
  final String? _modelsDirOverride;

  SpeechWorker? _worker;

  /// Per-segment language labels. Loaded from the bundled fastText model at
  /// init; a missing model degrades to the script-based fallback, never to a
  /// silent language-agnostic synthesis.
  // Shared with the translate/explain/correction gates: the same fastText
  // decision that labels TTS chunks also decides whether a reply contains
  // the target language.
  final TtsLanguageLabeler _languageLabeler = TtsLanguageLabeler.shared;
  AudioPlayer? _player;
  AudioRecorder? _recorder;
  bool _initialized = false;
  bool get initialized => _initialized;
  bool _recording = false;

  // One player, one segment at a time. The two-player crossfade that used to be
  // here is gone: it overlapped the next segment onto the previous one to hide
  // the join, which the edge trimmer already does at the source, and it did so by
  // racing the audio backend. Its own code carried the comment "getCurrentPosition
  // can stall at 0", and when the position did stall, the loop waiting for a
  // segment to end never returned -- so the check for missing segments, one level
  // up, was never reached. That is how a reply played its first part and then sat
  // on "playing" with nothing left to do.
  static const int _pollMs = 30;

  /// 0..1 playback progress of the currently playing audio, logged from the
  /// real audio position. Used to drive word-by-word text reveal in sync
  /// with what is actually being heard.
  final ValueNotifier<double> playbackProgress = ValueNotifier(0);

  int _currentTotalMs = 0;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<void>? _completeSub;

  /// Tracking fields for sentence-by-sentence progress. When > 0, the
  /// position listener computes global progress across all sentences instead
  /// of per-file progress.
  int _sentenceCompletedMs = 0;
  int _sentenceTotalMs = 0;

  /// When true, the built-in _durSub and _completeSub listeners are
  /// suppressed so they don't clobber the streaming progress tracking.
  bool _streamingActive = false;

  /// STT engine — swappable. Default is Whisper subprocess.
  SttService? _stt;

  /// Voice used for synthesis when a call site does not pass one explicitly.
  ///
  /// The bank holds many voices indexed by `sid`; the app used to hard-code 0,
  /// so this is the switch that makes the rest reachable. Set it from settings
  /// (persisted in config.json) and every [speak] / [speakStreamed] follows.
  int _voiceId = kDefaultVoiceId;

  /// How many voices the loaded bank actually offers. Read from the bank header
  /// during [init], so the UI can never offer a voice that does not exist.
  int _voiceCount = kFallbackVoiceCount;

  int get voiceId => _voiceId;

  int get voiceCount => _voiceCount;

  /// The language pair STT should use.
  ///
  /// Phase 21 Stage 4. Speech init used to install a hardcoded `ja`/`en` here,
  /// from an `_initSpeech` that is fired **unawaited** in `initState`, racing
  /// `_initReferences` — so the pair a user configured could be silently reset
  /// to Japanese for the first turn. Now the configured pair is set before init
  /// (see [setConfiguredLanguagePair]) and init APPLIES it instead of
  /// replacing it, which closes the window rather than shortening it.
  ///
  /// Default is still ja/en: it is the shipped pair, and a pair the app has no
  /// config for is exactly the fresh-install case.
  LanguagePair _pendingPair = const LanguagePair(target: 'ja', native_: 'en');

  /// Sets the pair before speech init, so the very first utterance already uses
  /// it. Called from the boot sequence once config has been read.
  void setConfiguredLanguagePair(LanguagePair pair) {
    _pendingPair = pair;
  }

  /// The pack's `checks.json`, set before init and carried across pair changes.
  PackChecks? _pendingChecks;

  /// Sets the pack's behavioural rules, so STT's blocklist and romaji list come
  /// from the pack folder rather than from a constant in `hallucination.dart`.
  void setConfiguredChecks(PackChecks? checks) {
    _pendingChecks = checks;
    final stt = _stt;
    if (stt != null) {
      _stt = SttService(
        engine: stt.engine,
        languagePair: _pendingPair,
        checks: checks,
      );
    }
  }

  /// Selects a voice, clamped to the bank. Returns the id actually in effect —
  /// an out-of-range request clamps rather than failing, because sherpa-onnx
  /// would otherwise silently fall back to voice 0 and look like a dead switch.
  int setVoice(int id) {
    _voiceId = clampVoiceId(id, _voiceCount);
    DebugLog.log('TTS-VOICE', 'sid=$_voiceId of $_voiceCount');
    return _voiceId;
  }

  /// Speaking rate, 0.6–2.0 with 1.0 natural. Applied by the model itself (it
  /// scales the predicted duration), so it changes the voice's tempo rather
  /// than resampling the audio — pitch stays put.
  double _speed = kDefaultSpeechSpeed;

  double get speed => _speed;

  double setSpeed(double v) {
    _speed = clampSpeechSpeed(v);
    DebugLog.log('TTS-SPEED', _speed.toStringAsFixed(2));
    return _speed;
  }

  // ---------------------------------------------------------------------------
  // Text handed to the worker
  // ---------------------------------------------------------------------------
  // The expression tags this used to inject are GONE, deliberately rather than
  // by attrition. They were unreliable in the only form the model accepts (the
  // same tag twice, at the end of a sentence), they fought the sentence
  // segmentation below — a tag appended to a segment is a marker the model may
  // or may not honour, and a missed one is silence while a doubled one is read
  // aloud — and they cost a code path, a settings switch and two test files.
  // See current_state.md for the measurements.
  //
  // What replaced them is a segmentation that makes the model render each part
  // in one language, which is the difference a listener actually notices.

  /// The text actually handed to the worker for [text].
  ///
  /// Cleans and splits. Splitting happens HERE rather than in the page so that
  /// every caller — streamed replies, history replay, one-shot `speak` — gets
  /// the same segments, and so no caller can synthesise a whole mixed reply in
  /// one pass again by forgetting.
  ///
  /// `cleanSpeechText` is applied first because it strips wire markers and
  /// angle brackets, which would otherwise be read aloud.
  /// The text handed to the SPEECH MODEL, which is not the text on screen.
  ///
  /// The model pronounces some punctuation rather than treating it as a pause --
  /// measured: an ellipsis costs +681ms and an em dash +338ms, against +172ms for
  /// three full stops. So repeated stops, dashes and decorations are removed here
  /// and only here. The bubble, the karaoke reveal and the transcript keep their
  /// original punctuation, which is correct to look at and wrong to say.
  String _textForWorker(String text) => forSpeech(cleanSpeechText(text));

  Future<bool> init() async {
    if (_initialized) return true;
    try {
      final ttsDir = await _resolveTtsDir();
      if (ttsDir != null) {
        // How many voices the bank we are about to load actually holds.
        _voiceCount = voiceCountFromBank(p.join(ttsDir, 'voice.bin'));
        _voiceId = clampVoiceId(_voiceId, _voiceCount);
        DebugLog.log(
          'TTS-VOICE',
          'bank loaded: $_voiceCount voices, '
              'current sid=$_voiceId',
        );

        _worker = SpeechWorker();
        await _worker!.start(modelDir: ttsDir);
      }

      // STT engine — Whisper subprocess, artifacts resolved rather than hardcoded.
      //
      // A missing artifact is NOT fatal. Speech output is the app's main
      // channel, but the app must still open, and the user must be able to see
      // WHY speech is unavailable rather than find a dead button. The reason is
      // recorded and surfaced by the caller.
      if (AppPlatform.isAndroid) {
        // Native whisper.cpp on Android: reuse the same downloaded GGML model
        // and Silero file, but no subprocess and no ffmpeg.
        final ap = await _appPaths();
        final modelPath = SttModelCatalog.localPath(
          ap,
          SttModelCatalog.whisperForPlatform,
        );
        final vadPath = SttModelCatalog.localPath(
          ap,
          SttModelCatalog.sileroVad,
        );
        if (!File(modelPath).existsSync()) {
          _sttMissingReason = 'Speech recognition model is not downloaded yet.';
          DebugLog.log('STT-ANDROID', 'missing model: $modelPath');
        } else {
          _stt = SttService(
            engine: AndroidWhisperEngine(
              modelPath: modelPath,
              native: _pendingPair.native_,
              target: _pendingPair.target,
              vadModelPath: File(vadPath).existsSync() ? vadPath : null,
            ),
            languagePair: _pendingPair,
            checks: _pendingChecks,
            allowRepeats: true,
          );
        }
      } else {
        final sttLoc = _sttLocator ?? SttModelLocator.forApp(await _appPaths());
        final stt = sttLoc.resolve();
        if (stt == null) {
          DebugLog.log('STT-LIFECYCLE', 'unavailable: ${sttLoc.explain()}');
          _sttMissingReason = sttLoc.explain();
        } else {
          _stt = SttService(
            engine: WhisperEngine(
              binary: stt.whisperBin,
              model: stt.whisperModel,
              vadBinary: stt.vadBin,
              sileroModel: stt.sileroModel,
              native: _pendingPair.native_,
              target: _pendingPair.target,
            ),
            languagePair: _pendingPair,
            checks: _pendingChecks,
          );
        }
      }

      _player = AudioPlayer();
      _durSub = _player!.onDurationChanged.listen((d) {
        if (!_streamingActive && d.inMilliseconds > 0) {
          _currentTotalMs = d.inMilliseconds;
        }
      });
      _posSub = _player!.onPositionChanged.listen((pos) {
        final total = _knownTotalMs;
        if (total <= 0) return;
        double progress;
        if (_sentenceTotalMs > 0) {
          final localProgress = (pos.inMilliseconds / _sentenceTotalMs).clamp(
            0.0,
            1.0,
          );
          progress =
              (_sentenceCompletedMs + localProgress * _sentenceTotalMs) / total;
        } else {
          progress = pos.inMilliseconds / total;
        }
        // Cap below 1.0 while streaming so the reveal never snaps to "all"
        // before the reply actually finishes; completion sets it to 1.0.
        final p = progress.clamp(0.0, 0.995);
        if (p > playbackProgress.value) playbackProgress.value = p;
      });
      _completeSub = _player!.onPlayerComplete.listen((_) {
        if (!_streamingActive) {
          playbackProgress.value = 1.0;
        }
      });

      // Language labels are cheap to compute but the model has to be loaded
      // once. A broken or missing asset must not stop speech: the labeler
      // falls back to script detection and then to the active pair's target.
      try {
        final data = await rootBundle.load('assets/lid.176.ftz');
        await _languageLabeler.load(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        DebugLog.log('TTS-LANG', 'fastText language model loaded');
      } catch (e) {
        DebugLog.log(
          'TTS-LANG',
          'language model unavailable ($e); using script fallback only',
        );
      }

      _initialized = true;
      return true;
    } catch (e) {
      debugPrint('Speech init failed: $e');
      return false;
    }
  }

  /// Starts the local voice engine after its files were installed at runtime
  /// (Settings → Voice can download them when onboarding skipped them).
  ///
  /// `init()` is a no-op once `_initialized` is true, so it cannot be reused
  /// for this: it would leave the app silent until a restart. This only swaps
  /// the worker; the player, STT engine, subscriptions and language labeler
  /// already exist and must not be rebuilt.
  Future<bool> reloadLocalVoice() async {
    final dir = await _resolveTtsDir();
    if (dir == null) return false;
    final old = _worker;
    if (old != null) await old.stop();
    final worker = SpeechWorker();
    await worker.start(modelDir: dir);
    _worker = worker;
    _voiceCount = voiceCountFromBank(p.join(dir, 'voice.bin'));
    _voiceId = clampVoiceId(_voiceId, _voiceCount);
    DebugLog.log('TTS-LIFECYCLE', 'local voice loaded after download');
    return true;
  }

  /// Where the Supertonic files live, or null when they are not there yet.
  ///
  /// **This used to extract them from bundled assets.** That is why every install
  /// was 313 MB and why the app carried a second 141 MB copy of the same models
  /// in its data directory — the bundle shipped them *and* `rootBundle` wrote
  /// them out again on first launch. Both are gone: the seven files are fetched
  /// once from a pinned commit and verified by hash.
  ///
  /// A missing set is NOT fatal and is NOT silent: [ttsUnavailableReason] names
  /// what is absent, so a user without a voice can be told why rather than
  /// finding a mute app. Onboarding (`26e`) fetches the set; this only reports.
  Future<String?> _resolveTtsDir() async {
    final override = _modelsDirOverride;
    if (override != null) {
      // The live speech harness passes `assets/models` and the files sit in a
      // `supertonic/` subdirectory. Preserved so that test is unchanged.
      final sub = p.join(override, 'supertonic');
      return Directory(sub).existsSync() ? sub : override;
    }
    final paths = await _appPaths();
    final dir = paths.ttsDir;
    final android = AppPlatform.isAndroid;
    final missing = TtsModelCatalog.missingFor(paths, android: android);
    if (missing.isNotEmpty) {
      final reason =
          'The voice models are not downloaded yet. Missing ${missing.length} of '
          '${TtsModelCatalog.modelsFor(android: android).length} files '
          '(${formatBytes(TtsModelCatalog.totalBytesFor(android: android))} total) in $dir';
      _ttsMissingReason = reason;
      DebugLog.log('TTS-LIFECYCLE', 'unavailable: $reason');
      return null;
    }
    return dir;
  }

  bool get isRecording => _recording;

  String? _recordingPath;

  Future<bool> startRecording() async {
    if (_recording) return true;
    _recorder ??= AudioRecorder();
    if (!await _recorder!.hasPermission()) {
      return false;
    }

    final tempDir = await getTemporaryDirectory();
    _recordingPath = p.join(tempDir.path, 'kotoba_recording.wav');

    await _recorder!.start(
      const RecordConfig(
        sampleRate: 16000,
        numChannels: 1,
        encoder: AudioEncoder.wav,
      ),
      path: _recordingPath!,
    );
    _recording = true;
    DebugLog.log('STT-MIC', 'record start → «$_recordingPath»');
    return true;
  }

  /// Update the language pair for script-check cascade.
  void updateLanguagePair(LanguagePair pair) {
    _pendingPair = pair;
    final stt = _stt;
    if (stt != null) {
      stt.updateLanguagePair(pair);
    }
  }

  /// The language pair STT is using right now, for verification in the log and
  /// in tests. Read BEFORE profile load there was a real race: `_initSpeech` is
  /// fired unawaited in `initState` and used to install a hardcoded `ja`/`en`,
  /// overwriting whatever `_initReferences` had applied, so the pair was wrong
  /// until the first message. Speech init now applies the configured pair, but
  /// a way to READ it is what makes that testable at all.
  LanguagePair? get sttLanguagePair => _stt?.languagePair;

  /// Applies a pair chosen in settings immediately, without waiting for a turn.
  void applyConfiguredLanguagePair(LanguagePair pair) =>
      updateLanguagePair(pair);

  /// Loads the STT engine (call on button press-down for load-on-press).
  Future<void> prewarmStt() => _stt?.prewarm() ?? Future.value();

  /// Logs the level of the decoded audio.
  ///
  /// Numbers only — no audio is ever written to disk. A capture of silence
  /// has the right length but a peak of zero, and Whisper answers silence
  /// with a single hallucinated word; this one line is what makes that
  /// distinguishable from a decode bug in a bug report.
  static void _logAudioLevel(Float32List pcm) {
    var peak = 0.0;
    var sumSq = 0.0;
    for (final v in pcm) {
      final a = v.abs();
      if (a > peak) peak = a;
      sumSq += v * v;
    }
    final rms = pcm.isEmpty ? 0.0 : (sumSq / pcm.length);
    DebugLog.log(
      'STT-DECODE',
      'samples=${pcm.length} (${(pcm.length / 16000.0).toStringAsFixed(2)}s) '
          'peak=${peak.toStringAsFixed(5)} rms=${rms.toStringAsFixed(6)} '
          '${peak < 0.001 ? "<<< SILENCE >>>" : "<<< HAS AUDIO >>>"}',
    );
  }

  /// Waits until the recorder has FINALIZED the file it is writing.
  ///
  /// **macOS finalizes asynchronously, and reading before that is silent
  /// audio.** `AVCaptureAudioFileOutput` writes the WAV while recording and
  /// patches the chunk sizes when it finishes, which happens on another
  /// thread after `stop()` has already returned the path. Measured on a real
  /// capture: immediately after `stop()` the header declared a **0-byte**
  /// `data` chunk while the file was still growing (52 212 bytes and rising,
  /// final size 67 912 bytes). The app read that file, decoded zero samples,
  /// and handed Whisper pure silence — which comes back as a single
  /// hallucinated word ("you") for any input. Linux and Windows write the
  /// file synchronously, so this wait is a no-op there and the bug was macOS
  /// only.
  ///
  /// The wait ends when the declared `data` size matches the bytes actually
  /// present, or when the file size has been unchanged for a while (the
  /// writer is done), whichever comes first.
  static Future<void> _awaitRecordingFinalized(String path) async {
    const timeout = Duration(seconds: 5);
    final deadline = DateTime.now().add(timeout);
    var lastSize = -1;
    var lastModified = DateTime.fromMillisecondsSinceEpoch(0);
    var stableTicks = 0;
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final f = File(path);
      if (!f.existsSync()) continue;
      final int size;
      final DateTime modified;
      try {
        size = f.lengthSync();
        modified = f.lastModifiedSync();
      } catch (_) {
        continue;
      }
      if (size == 0) continue;
      // A finalized WAV declares exactly the bytes it contains.
      if (_wavDataBytesMatchFile(path, size)) {
        DebugLog.log('STT-MIC', 'recording finalized: $size bytes');
        return;
      }
      // The writer may be done without the header being patched (an empty
      // recording). Accept only after the file has been untouched for a
      // while — size AND mtime must both be unchanged — otherwise a pause
      // between two writes would be mistaken for "finished".
      if (size == lastSize && modified == lastModified) {
        stableTicks++;
        if (stableTicks >= 8) {
          DebugLog.log(
            'STT-MIC',
            'recording settled (size stable): $size bytes',
          );
          return;
        }
      } else {
        stableTicks = 0;
        lastSize = size;
        lastModified = modified;
      }
    }
    DebugLog.log('STT-MIC', 'recording finalize wait timed out');
  }

  /// True when the WAV header's `data` chunk declares exactly the bytes the
  /// file contains (i.e. the writer patched the header and is done).
  static bool _wavDataBytesMatchFile(String path, int fileSize) {
    try {
      final bytes = File(path).readAsBytesSync();
      if (bytes.length < 44) return false;
      final bd = ByteData.sublistView(bytes);
      var i = 12;
      while (i + 8 <= bytes.length) {
        final id = String.fromCharCodes(bytes.sublist(i, i + 4));
        final size = bd.getUint32(i + 4, Endian.little);
        if (id == 'data') {
          final expected = i + 8 + size + (size.isOdd ? 1 : 0);
          return size > 0 && expected == bytes.length;
        }
        i += 8 + size;
        if (size.isOdd) i++;
      }
    } catch (_) {}
    return false;
  }

  /// Stops recording and transcribes via the configured SttService engine.
  ///
  /// [forcedLanguage] is used by the "How to say that" tool to force the
  /// active pair's NATIVE language: only that one language is scored, never a
  /// choice between native and target.
  Future<String> stopRecordingAndTranscribe({String? forcedLanguage}) async {
    if (!_recording || _recorder == null) {
      return '';
    }
    _recording = false;
    final path = await _recorder!.stop();
    await _recorder!.dispose();
    _recorder = null;
    if (path == null || path.isEmpty) {
      DebugLog.log('STT-MIC', 'record stop → no path');
      return '';
    }
    // The file is still being written on macOS; reading it now yields a WAV
    // whose header declares zero bytes of audio.
    await _awaitRecordingFinalized(path);
    DebugLog.log(
      'STT-MIC',
      'record stop → «$path» bytes=${File(path).existsSync() ? File(path).lengthSync() : 0}',
    );

    if (!File(path).existsSync()) {
      return '';
    }
    final bytes = await File(path).readAsBytes();
    try {
      await File(path).delete();
    } catch (_) {}
    _recordingPath = null;
    if (bytes.isEmpty) return '';

    // Decode m4a → 16 kHz mono PCM.
    final pcm = await _decodeToPcm(bytes);
    _logAudioLevel(pcm);
    if (pcm.isEmpty) return '';

    final stt = _stt;
    if (stt == null) return '';
    final result = await stt.transcribe(pcm, forcedLanguage: forcedLanguage);
    await stt.release();
    return result.text;
  }

  /// Test seam: exposes [_awaitRecordingFinalized] so the macOS finalize race
  /// can be exercised without a microphone.
  @visibleForTesting
  static Future<void> awaitRecordingFinalizedForTest(String path) =>
      _awaitRecordingFinalized(path);

  /// Test seam: true when the file's WAV header matches its real size.
  @visibleForTesting
  static bool wavFinalizedForTest(String path) =>
      _wavDataBytesMatchFile(path, File(path).lengthSync());

  /// Test seam: exposes [\_decodeToPcm] so the macOS recording format can be
  /// verified against the real decoder without a microphone.
  @visibleForTesting
  static Future<Float32List> decodeToPcmForTest(Uint8List bytes) =>
      _decodeToPcm(bytes);

  /// Decodes recorded bytes to 16 kHz mono float32 PCM.
  ///
  /// **The WAV fast path reads the real header, because macOS does not record
  /// what the old code assumed.** The `record` plugin on macOS writes a WAV
  /// that is 48 kHz, 32-bit float, `WAVE_FORMAT_EXTENSIBLE`, and carries
  /// `JUNK` and `FLLR` chunks before the `data` chunk. The previous code
  /// assumed a 16-bit PCM `data` chunk at byte 12, so on macOS it decoded
  /// float samples as int16 and treated 48 kHz samples as 16 kHz: the audio
  /// handed to Whisper was 3x too fast, half the wrong bit depth, and full of
  /// noise from the chunk headers. That is why macOS transcription was both
  /// wrong and slow while Linux and Windows were fine — Windows records the
  /// 16 kHz 16-bit WAV the old parser expected.
  ///
  /// The parser below handles: 16-bit PCM, 32-bit PCM, 32-bit float, any
  /// channel count (downmixed), any sample rate (resampled to 16 kHz), and
  /// arbitrary chunk layouts (`LIST`, `JUNK`, `FLLR`, …).
  static Future<Float32List> _decodeToPcm(Uint8List audioBytes) async {
    if (audioBytes.length > 44 &&
        audioBytes[0] == 0x52 && // 'R'
        audioBytes[1] == 0x49 && // 'I'
        audioBytes[2] == 0x46 && // 'F'
        audioBytes[3] == 0x46) {
      // 'F'
      final parsed = _parseWav(audioBytes);
      if (parsed != null) {
        final Float32List mono = parsed.channels > 1
            ? _downmix(parsed.samples, parsed.channels)
            : parsed.samples[0];
        return _resampleTo16k(mono, parsed.sampleRate);
      }
    }

    // Fallback for compressed containers (m4a, etc.) via ffmpeg.
    final dir = await Directory.systemTemp.createTemp('kotoba_decode');
    try {
      final src = File('${dir.path}/in.m4a')..writeAsBytesSync(audioBytes);
      final rawWav = File('${dir.path}/out_s16le.raw');
      final ff = await Process.run('ffmpeg', [
        '-y',
        '-i',
        src.path,
        '-ar',
        '16000',
        '-ac',
        '1',
        '-f',
        's16le',
        '-vn',
        '-sn',
        '-dn',
        rawWav.path,
      ]);
      if (ff.exitCode != 0 || !rawWav.existsSync()) return Float32List(0);
      final raw = await rawWav.readAsBytes();
      final samples = Float32List(raw.length ~/ 2);
      final bd = ByteData.sublistView(raw);
      for (var i = 0; i < samples.length; i++) {
        samples[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
      }
      return samples;
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Parses a RIFF/WAVE file. Returns null when the file is not a WAV this
  /// parser understands, so the caller can fall back to ffmpeg.
  static _Wav? _parseWav(Uint8List bytes) {
    final bd = ByteData.sublistView(bytes);
    // Walk the chunk list. `data` is NOT necessarily first: macOS writes
    // `JUNK` and `FLLR` before it.
    var i = 12;
    int? fmtFormat, fmtChannels, fmtRate, fmtBits;
    var dataStart = -1, dataSize = 0;
    while (i + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes.sublist(i, i + 4));
      final size = bd.getUint32(i + 4, Endian.little);
      if (id == 'fmt ') {
        fmtFormat = bd.getUint16(i + 8, Endian.little);
        fmtChannels = bd.getUint16(i + 10, Endian.little);
        fmtRate = bd.getUint32(i + 12, Endian.little);
        fmtBits = bd.getUint16(i + 22, Endian.little);
        // WAVE_FORMAT_EXTENSIBLE (0xFFFE) stores the real format in the
        // extension's `SubFormat` GUID; the first two bytes of it are the
        // same PCM/float tag the plain header would carry.
        if (fmtFormat == 0xFFFE && size >= 40) {
          fmtFormat = bd.getUint16(i + 8 + 24, Endian.little);
        }
      } else if (id == 'data') {
        dataStart = i + 8;
        dataSize = size;
        // The writer may not have patched the header yet (macOS finalizes
        // asynchronously). Trust the bytes that are actually there rather
        // than a declared size of zero, which would decode to silence.
        final available = bytes.length - dataStart;
        if (dataSize == 0 || dataSize > available) {
          dataSize = available;
        }
        break;
      }
      i += 8 + size;
      if (size.isOdd) i++; // pad byte
    }
    if (dataStart < 0 ||
        fmtFormat == null ||
        fmtChannels == null ||
        fmtRate == null ||
        fmtBits == null) {
      return null;
    }
    final channels = fmtChannels < 1 ? 1 : fmtChannels;
    final bytesPerSample = fmtBits ~/ 8;
    if (bytesPerSample < 1) return null;
    final frameSize = bytesPerSample * channels;
    final frames = dataSize ~/ frameSize;
    if (frames <= 0) return null;

    final out = List<Float32List>.generate(
      channels,
      (_) => Float32List(frames),
      growable: false,
    );
    for (var f = 0; f < frames; f++) {
      final base = dataStart + f * frameSize;
      if (base + frameSize > bytes.length) break;
      for (var c = 0; c < channels; c++) {
        final off = base + c * bytesPerSample;
        double v;
        if (fmtBits == 16) {
          v = bd.getInt16(off, Endian.little) / 32768.0;
        } else if (fmtBits == 32 && fmtFormat == 3) {
          // IEEE float.
          v = bd.getFloat32(off, Endian.little);
        } else if (fmtBits == 32) {
          v = bd.getInt32(off, Endian.little) / 2147483648.0;
        } else if (fmtBits == 8) {
          v = (bd.getUint8(off) - 128) / 128.0;
        } else if (fmtBits == 24) {
          final lo = bd.getUint8(off);
          final mid = bd.getUint8(off + 1);
          final hi = bd.getInt8(off + 2);
          var val = (hi << 16) | (mid << 8) | lo;
          if (val & 0x800000 != 0) val -= 0x1000000;
          v = val / 8388608.0;
        } else {
          return null;
        }
        out[c][f] = v.clamp(-1.0, 1.0);
      }
    }
    return _Wav(channels, fmtRate, out);
  }

  /// Averages the channels into one.
  static Float32List _downmix(List<Float32List> channels, int count) {
    final frames = channels[0].length;
    final out = Float32List(frames);
    for (var f = 0; f < frames; f++) {
      var sum = 0.0;
      for (var c = 0; c < count; c++) {
        sum += channels[c][f];
      }
      out[f] = sum / count;
    }
    return out;
  }

  /// Linear resample to 16 kHz. Whisper's model is trained on 16 kHz, and
  /// feeding it 48 kHz makes it slow and inaccurate.
  static Float32List _resampleTo16k(Float32List input, int sampleRate) {
    if (input.isEmpty) return input;
    if (sampleRate == 16000) return input;
    if (sampleRate <= 0) return input;
    final ratio = sampleRate / 16000.0;
    final outLen = (input.length / ratio).floor();
    if (outLen <= 0) return Float32List(0);
    final out = Float32List(outLen);
    for (var i = 0; i < outLen; i++) {
      final pos = i * ratio;
      final i0 = pos.floor();
      final i1 = (i0 + 1 < input.length) ? i0 + 1 : i0;
      final frac = pos - i0;
      out[i] = input[i0] * (1 - frac) + input[i1] * frac;
    }
    return out;
  }

  Future<Uint8List> stopRecording() async {
    if (!_recording || _recorder == null) {
      return Uint8List(0);
    }
    _recording = false;
    final path = await _recorder!.stop();
    await _recorder!.dispose();
    _recorder = null;
    if (path == null || path.isEmpty) return Uint8List(0);
    // The file is still being written on macOS; reading it now yields a WAV
    // whose header declares zero bytes of audio.
    await _awaitRecordingFinalized(path);
    final file = File(path);
    if (!file.existsSync()) return Uint8List(0);
    final bytes = await file.readAsBytes();
    try {
      await file.delete();
    } catch (_) {}
    _recordingPath = null;
    return bytes;
  }

  /// Synthesizes speech in the worker isolate, converts to OGG, and plays it.
  ///
  /// [speakerId] overrides [voiceId] for this one call.
  ///
  /// [lang] forces the language for this one word instead of running the
  /// pair-restricted labeler. Used by the lookup popup and the SRS cards: a
  /// word has its own language, which may be neither the active pair's target
  /// nor a language the labeler would pick for a one-word utterance.
  Future<SpeakResult?> speak(
    String text, {
    int? speakerId,
    String? lang,
  }) async {
    final sid = speakerId ?? _voiceId;
    if (!_initialized || _worker == null) {
      throw StateError('SpeechService not initialized');
    }
    if (text.trim().isEmpty) return null;

    DebugLog.log('TTS-IN', '«$text»');
    debugPrint('[TTS] Generating for: ${text.length} chars');
    final forced = lang?.trim();
    final chosenLang = forced != null && forced.isNotEmpty
        ? forced
        : (kTtsExplicitLanguage
              ? _languageLabeler.label(
                  text,
                  target: _pendingPair.target,
                  native: _pendingPair.native_,
                )
              : null);
    DebugLog.log('TTS-LANG', 'forced=$forced chosen=$chosenLang');
    final result = await _worker!.synthesize(
      text,
      sid: sid,
      speed: _speed,
      lang: chosenLang,
    );
    if (result.wavData.isEmpty || result.durationMs == 0) {
      debugPrint('[TTS] No audio samples returned');
      return null;
    }
    debugPrint('[TTS] Got ${result.durationMs} ms of audio');

    final duration = Duration(milliseconds: result.durationMs);
    final tempDir = await getTemporaryDirectory();
    final wavPath = p.join(tempDir.path, 'kotoba_tts.wav');
    final oggPath = p.join(tempDir.path, 'kotoba_tts.ogg');
    await File(wavPath).writeAsBytes(result.wavData);
    debugPrint('[TTS] Wrote WAV: $wavPath (${result.wavData.length} bytes)');

    // Chat's streamed path, previews and this one-shot path must agree:
    // Windows plays WAV natively, but its audio backend fails to set source
    // on the Vorbis/OGG ffmpeg produces (and stock Windows has no ffmpeg).
    final playablePath = Platform.isWindows
        ? wavPath
        : await _convertToOgg(wavPath, oggPath);
    if (playablePath != wavPath) {
      try {
        await File(wavPath).delete();
      } catch (_) {}
    }

    debugPrint('[TTS] Playing: $playablePath (${duration.inMilliseconds}ms)');
    await _playFile(playablePath, totalMs: result.durationMs);
    return SpeakResult(playablePath, duration);
  }

  /// Synthesizes a preview clip for [voiceId] saying [text] at [speed],
  /// saves it to [path], and returns true on success.
  ///
  /// Used by [VoicePreviewPlayer] to generate previews on first launch
  /// instead of bundling them. The format is platform-appropriate: OGG on
  /// Linux (via ffmpeg), WAV on Windows/macOS (native playback).
  Future<bool> synthesizePreview(
    int voiceId,
    String text,
    String path, {
    double speed = 0.8,
  }) async {
    if (!_initialized || _worker == null) return false;
    try {
      final result = await _worker!.synthesize(
        text,
        sid: voiceId,
        speed: speed,
      );
      if (result.wavData.isEmpty || result.durationMs == 0) return false;

      final tempDir = await getTemporaryDirectory();
      final wavPath = p.join(tempDir.path, 'kotoba_preview_$voiceId.wav');
      await File(wavPath).writeAsBytes(result.wavData);

      // Convert to OGG on Linux (ffmpeg available); keep WAV on Windows/macOS.
      if (Platform.isLinux) {
        final oggPath = path.endsWith('.ogg') ? path : '$path.ogg';
        final converted = await _convertToOgg(wavPath, oggPath);
        if (converted != wavPath) {
          try {
            await File(wavPath).delete();
          } catch (_) {}
          return true;
        }
      }

      // WAV fallback (Windows, macOS, or ffmpeg failure on Linux).
      final wavDest = path.endsWith('.wav') ? path : '$path.wav';
      await File(wavDest).writeAsBytes(result.wavData);
      try {
        await File(wavPath).delete();
      } catch (_) {}
      return true;
    } catch (e) {
      DebugLog.log('TTS-PREVIEW', 'synthesize failed for voice $voiceId: $e');
      return false;
    }
  }

  StreamSubscription<Map<String, dynamic>>? _ttsStreamSub;

  /// Monotonically increasing session tag for streaming TTS. Every call to
  /// [speakStreamed] stamps chunks with this ID so stale messages from a
  /// previous cancelled session are ignored.
  int _streamSessionId = 0;

  /// Pending completer for the active [speakStreamed] call, so
  /// [stopStreaming] can resolve it and unblock the caller's `await`.
  Completer<SpeakResult?>? _pendingCompleter;

  /// OGG segment files of the last completed reply, kept so the main page can
  /// replay the current audio without regenerating it. Cleared when the user
  /// starts a new recording or on session reset.
  List<String>? _lastReplySegments;

  /// True when [replayLast] has a saved reply to play back.
  bool get hasReplayAudio =>
      _lastReplySegments != null && _lastReplySegments!.isNotEmpty;

  /// Completer for an active [replayLast] playback so [stopStreaming]/
  /// [clearReplayAudio] can interrupt it.
  Completer<void>? _replayCompleter;

  /// Streaming TTS engine. Text can be fed in pieces over time with
  /// [beginReply]/[enqueueText]/[finishReply] so speech overlaps LLM
  /// generation; [speakStreamed] is a one-shot convenience wrapper.
  ///
  /// Received PCM chunks are accumulated, flushed to OGG, and played
  /// sequentially as soon as audio is ready — true "play as it generates".
  /// [onFirstAudio] fires when the first segment begins playback.
  Future<SpeakResult?> speakStreamed(
    String text, {
    int? speakerId,
    void Function()? onFirstAudio,
  }) async {
    if (!_initialized) {
      throw StateError('SpeechService not initialized');
    }
    // Check the cleaned text here, but do NOT transform it. enqueueText is the
    // single point that cleans and injects, and speakStreamed feeds it.
    //
    // Running the transformation in both places was a real bug, and a subtle
    // one: the first pass added `<breath> <breath>`, then the second pass ran
    // cleanSpeechText over that text, stripped the brackets, and handed the
    // model "breath breath" — which it read aloud as two words. It looked
    // intermittent because it only happened when the FIRST roll succeeded; if
    // the first roll failed, the second pass had no tags to destroy and the
    // audio was fine. See current_state.md.
    final clean = cleanSpeechText(text);
    if (clean.isEmpty) return null;

    DebugLog.log('TTS-IN', '«${_truncate(clean)}»');
    _activeSpeakerId = speakerId ?? _voiceId;
    _activeSpeed = _onlineTts ? _onlineSpeed : _speed;

    // Online TTS is a provider swap, not a second pipeline: it reuses the same
    // reply session, ordered playback queue, karaoke progress and replay cache.
    // It can run with NO Supertonic models at all, which is the point of it.
    if (_onlineTts) {
      return _speakStreamedOnline(clean, onFirstAudio: onFirstAudio);
    }
    if (_worker == null) {
      throw StateError('SpeechService not initialized');
    }
    DebugLog.log('TTS-REPLAY', 'one-shot speakStreamed (chat-history replay)');
    await beginReply(onFirstAudio: onFirstAudio);
    enqueueText(clean);
    return finishReply();
  }

  /// Online path for [speakStreamed].
  ///
  /// The chosen persona is a single multilingual speaker: it detects the
  /// language of each sentence by itself, so the WHOLE reply goes in ONE
  /// request. Microsoft rejects both multiple `<voice>` tags and the
  /// `<lang xml:lang>` element on this endpoint (verified: 1007 SSML is
  /// invalid), so per-language requests were the only alternative — and they
  /// cost a fresh WebSocket handshake per chunk, caused audible gaps, and a
  /// dropped connection could silently lose a chunk. One request fixes all
  /// three. Very long replies are split at safe byte boundaries by the client
  /// over the SAME socket, so they still play as one continuous file.
  Future<SpeakResult?> _speakStreamedOnline(
    String clean, {
    void Function()? onFirstAudio,
  }) async {
    DebugLog.log('TTS-REPLAY', 'online speakStreamed (chat-history replay)');
    await beginReply(onFirstAudio: onFirstAudio);
    final sessionId = _replySessionId;
    // Pin the persona for this reply. A settings change while it is playing
    // must not make the second half sound like a different person.
    final persona = _onlineVoice;

    // The labeler is consulted for diagnostics only — the multilingual voice
    // itself handles each language in the reply.
    final lang = kTtsExplicitLanguage
        ? _languageLabeler.label(
            clean,
            target: _pendingPair.target,
            native: _pendingPair.native_,
          )
        : _pendingPair.target;
    DebugLog.log(
      'TTS-LANG-SEG',
      'online whole reply lang=$lang chars=${clean.length}',
    );

    if (clean.isEmpty) {
      return finishReply();
    }

    _outstandingTexts = 1;
    String? path;
    try {
      final edge = _edgeTts ??= EdgeTtsClient();
      final audio = await edge.synthesize(
        clean,
        lang: lang,
        speed: _activeSpeed,
        voice: persona,
      );
      if (!_replyActive || _replySessionId != sessionId) {
        return finishReply();
      }
      if (audio.mp3.isEmpty) {
        throw const EdgeTtsException('service returned no audio');
      }
      path = await writeEdgeAudioForPlayback(
        audio.mp3,
        name: 'kotoba_edge_${_encodeSerial++}_0',
      );
      if (!_replyActive || _replySessionId != sessionId) {
        return finishReply();
      }
      _estChars += clean.length;
      _replyText.write(clean);
      _batchQueue.add((chars: clean.length, durMs: audio.durationMs));
      _currentTotalMs = (_estChars * 125).clamp(2000, 120000);
      _enqueuedSegments++;
      _synthesisedSegments++;
      _replaySegmentsCapture.add(path);
      _oggQueue.add(0, _OggSegment(path, audio.durationMs, 0));
      DebugLog.log(
        'TTS-SEG',
        'online ${audio.mp3.length} bytes -> ${audio.durationMs}ms playable',
      );
    } catch (e) {
      DebugLog.log('TTS-EDGE', 'online reply failed: $e');
      if (path != null) {
        try {
          File(path).deleteSync();
        } catch (_) {}
      }
      _oggQueue.markUnavailable(0);
      _droppedSegments++;
    } finally {
      if (_outstandingTexts > 0) _outstandingTexts--;
      _noteProgress();
      _drainQueue();
      _tryCompleteEngine();
    }
    return finishReply();
  }

  // --- streaming playback engine state (one active reply at a time) ---
  //
  // Note what is NOT here: a trimmer. Edge-silence trimming is per-sample work
  // and it used to run in the ttsChunk handler below, on this isolate -- the one
  // that draws the interface. Measured, that held the UI thread for 212ms on a
  // 60-second reply, because the model emits one chunk per synthesis and the
  // whole segment arrived in a single message. The interface stopped responding
  // and the first word of the reply went missing with it.
  //
  // The worker isolate owns it now. This isolate receives finished, trimmed
  // Float32Lists, appends them to a buffer, and spawns ffmpeg. It does no
  // per-sample work at all, so no reply length can stall the interface.

  bool _replyActive = false;
  int _replySessionId = 0;
  int _activeSpeakerId = 0;
  double _activeSpeed = kDefaultSpeechSpeed;
  int _outstandingTexts = 0;
  bool _finishAsked = false;
  int _estChars = 0;

  // Karaoke reveal rate: locked once from the *produced* audio corpus so the
  // reveal speed is constant and matches how fast the voice actually talks.
  int _producedChars = 0;
  int _producedDurMs = 0;
  double? _lockedRateCharsPerMs;
  final List<({int chars, int durMs})> _batchQueue = [];
  final StringBuffer _replyText = StringBuffer();

  /// Chars-per-ms reveal rate, locked to a constant once the first batch has
  /// actually produced audio. Until then a ~90 ms/char default is used.
  double get revealRateCharsPerMs {
    final locked = _lockedRateCharsPerMs;
    if (locked != null) return locked;
    const defaultRate = 1 / 90;
    if (_producedDurMs > 0 && _producedChars > 0) {
      final r = _producedChars / _producedDurMs;
      return r.clamp(1 / 250, 1 / 25); // 25..250 ms per char
    }
    return defaultRate;
  }

  void _lockRevealRate() {
    if (_lockedRateCharsPerMs != null) return;
    if (_producedDurMs <= 0 || _producedChars <= 0) return;
    final r = (_producedChars / _producedDurMs).clamp(1 / 250, 1 / 25);
    _lockedRateCharsPerMs = r;
    DebugLog.log('KARAOKE', 'rate=${(r * 1000).toStringAsFixed(1)}ms/char');
  }

  void Function()? _firstAudioCb;
  int _sampleRate = 0;

  /// Trimmed audio, per segment index, while that segment is arriving.
  ///
  /// Keyed by the worker's own index rather than accumulated into one buffer and
  /// cut by a duration threshold. See [_flushBuffer] for why the threshold was a
  /// bug rather than an optimisation.
  final Map<int, List<Float32List>> _segmentSamples =
      <int, List<Float32List>>{};
  bool _drainingEngine = false;
  bool _firstAudioFired = false;

  /// Encoded segments awaiting playback.
  ///
  /// Ordered by submission, not completion: each segment gets its own ffmpeg
  /// process and they run concurrently, so the fastest encode would otherwise be
  /// played first and the reply would come out with its sentences shuffled. See
  /// `OrderedSegmentQueue` for why sorting alone is not enough.
  final OrderedSegmentQueue<_OggSegment> _oggQueue =
      OrderedSegmentQueue<_OggSegment>();
  final List<String> _replaySegmentsCapture = [];
  int _segIndex = 0;
  int _completedMs = 0;

  /// Encodes in flight right now, tagged with the epoch that started them.
  ///
  /// This replaces a bare counter, and the counter was a hang. `beginReply` set
  /// it to 0 while an ffmpeg encode from the previous reply was still running;
  /// that encode then completed and decremented it to **-1**. Every exit test is
  /// `== 0` or `!= 0`, so a reply whose counter went to -1 could never finish:
  /// the drain loop never broke and `_tryCompleteEngine` never completed, which
  /// is the speaker button stuck on "playing" forever. It only fired when a new
  /// reply began inside ffmpeg's 50-230ms window, hence "very frequently" and
  /// nothing else.
  ///
  /// Tagging each encode with the epoch that started it means a completion that
  /// belongs to a superseded reply is discarded outright instead of mutating the
  /// new reply's state.
  final Map<int, int> _encodesInFlight = <int, int>{};
  int _encodeEpoch = 0;

  /// Number of encodes running for the *current* reply.
  int get _pendingOggCount => _encodesInFlight.length;

  /// Ceiling on any single audio-backend call inside the playback pump.
  static const int _playStartTimeoutMs = 8000;

  /// Silence prepended to every segment so the audio sink has time to open
  /// before the first word starts. See [_flushBuffer] for why this is needed and
  /// why the cost is silence rather than speech.
  ///
  /// 300ms was tried first and reported as "kinda helped, but still omits
  /// sometimes when the word is short" -- so the sink's start-up occasionally
  /// costs more than 300ms, which is exactly the long tail this number exists to
  /// absorb. 500ms is a short pause before someone speaks, not a gap you would
  /// notice as a problem. The position diagnostic below could not confirm the
  /// figure because it sampled the instant `play()` returned, before the pipeline
  /// had consumed anything; it now measures the largest jump in reported
  /// position instead, which is where the unobservable cost actually shows up.
  static const int leadInMs = 500;

  /// Silence before every segment *after* the first.
  ///
  /// The reply opener needs the full [leadInMs] because it is the first sound
  /// after a quiet period and the sink is genuinely cold then. Later segments
  /// reuse the same player, and `autoaudiosink` lives inside an `audiobin` that
  /// the plugin does not tear down -- only the pipeline state and the URI change
  /// -- so the pulse connection survives and the open is cheap. That is why the
  /// missing first word was always the *reply's* first word and never a word
  /// mid-reply, and it is why paying 500ms on every segment would have been a
  /// tax for nothing.
  ///
  /// Raised from 100ms to 300ms after listening: 100ms made the parts run
  /// together as one unbroken sentence, which read as one long utterance rather
  /// than a reply with two halves. 300ms is roughly the gap a person leaves
  /// between two thoughts, and it is the same figure the reply opener uses.
  static const int interSegmentLeadInMs = 300;

  /// A reply with no audible progress for this long is declared dead.
  ///
  /// 15 seconds against a measured worst case of ~3.4s per segment, so a slow
  /// machine never trips it, while a genuine dead reply is over in the time a
  /// user will actually sit through.
  ///
  /// The individual stalls are all fixed at their source -- a negative counter, a
  /// gap nothing could fill, an unbounded await on the audio backend. But a reply
  /// that cannot finish takes the whole interface with it: the button stays on
  /// "playing" and nothing else in the app is reachable. This is the backstop for
  /// the cause nobody has found yet.
  ///
  /// It is armed when a reply starts and re-armed on every sign of life -- a
  /// segment beginning, the playhead moving, an encode landing -- so a long
  /// segment or a slow model keeps it quiet and only genuine silence trips it.
  static const Duration _replyStallTimeout = Duration(seconds: 15);

  Timer? _replyWatchdog;
  DateTime _lastProgress = DateTime.fromMillisecondsSinceEpoch(0);

  /// Records that the reply is still moving, and restarts the stall timer.
  void _noteProgress() {
    _lastProgress = DateTime.now();
    _replyWatchdog?.cancel();
    _replyWatchdog = Timer(_replyStallTimeout, _onReplyStalled);
  }

  /// Called when a reply has produced nothing audible for [_replyStallTimeout].
  void _onReplyStalled() {
    _replyWatchdog = null;
    if (!_replyActive) return;
    final quiet = DateTime.now().difference(_lastProgress).inMilliseconds;
    // Whatever is true here, the reply ends now. A partial reply with a visible
    // warning beats a button stuck on "playing" with no way out, and every one of
    // these lines is a bug report I did not anticipate.
    DebugLog.log(
      'TTS-WATCHDOG',
      'no progress for ${quiet}ms -- ending the '
          'reply. waiting to play: ${_oggQueue.length} segment(s), '
          '$_pendingOggCount encode(s) in flight, $_outstandingTexts text(s) '
          'outstanding, drain pump running: $_drainingEngine, '
          'finished ${_oggQueue.lostOrders.length} segment(s) lost',
    );
    _stopSignal?.complete();
    final completer = _pendingCompleter;
    _replyActive = false;
    _streamingActive = false;
    _pendingCompleter = null;
    playbackProgress.value = 1.0;
    if (completer != null && !completer.isCompleted) {
      completer.complete(
        SpeakResult(
          _replyText.toString(),
          Duration(milliseconds: _completedMs),
        ),
      );
    }
  }

  /// Segments whose audio was produced and then thrown away, and how much audio.
  /// Zero in every healthy reply; non-zero means part of a reply was never
  /// played, which is exactly the report this exists to make diagnosable.
  int _droppedSegments = 0;
  double _droppedMs = 0;

  /// Per-segment timeline for the active reply. Purely diagnostic; see
  /// `TTS-SEG`, which exists because a single "gap" number could not say whether
  /// the cost was the model or everything downstream of it.
  /// A counter that only ever goes up, so no two encodes in this process's life
  /// have ever shared a filename.
  int _encodeSerial = 0;

  /// Segments the worker has finished synthesising for this reply.
  ///
  /// A count, not a per-index map of finish times: the worker's messages are
  /// tagged with the reply's stream id, which is the same for every segment, so
  /// there is nothing to attribute a finish time to. The previous code wrote the
  /// finish time under [_segIndex] -- the index of the *next* segment -- and then
  /// printed it as this segment's, which is why TTS-SEG reported "synthesis ended
  /// -1ms" for a segment that plainly had finished. A diagnostic that guesses is
  /// worse than one that admits it only knows the count.
  int _synthesisedSegments = 0;

  /// The next index to hand the worker. Runs across the whole reply, not per
  /// enqueueText call: a streamed reply calls enqueueText repeatedly, and a
  /// per-call counter numbered every one of those segments 0, so the receiver
  /// filed them all under the same index and the rest of the reply vanished.
  int _nextSegmentIndex = 0;

  /// How many segments this reply has. Known the moment they are enqueued, which
  /// is what makes "this segment is never going to arrive" a decidable question
  /// rather than a guess: once the worker has reported this many syntheses and no
  /// encode is running, anything still missing is missing for good.
  int _enqueuedSegments = 0;
  final Set<int> _segPlayableLogged = {};

  /// Signal used to interrupt a blocked [_drainQueue] playback on stop.
  Completer<void>? _stopSignal;

  /// Real audio produced so far for the active streaming reply
  /// (played + queued + still-buffered PCM). Used as the karaoke denominator so
  /// the text reveal tracks actual playback instead of the char-based estimate.
  int get _knownTotalMs {
    if (!_streamingActive || _sampleRate == 0) return _currentTotalMs;
    var t = _completedMs;
    for (final s in _oggQueue.pending) {
      t += s.durationMs;
    }
    // Segments still being synthesised or encoded have no duration yet, so the
    // rest of the reply is estimated from its characters. The old version read a
    // single shared sample buffer instead, which no longer exists -- and a
    // denominator that grows as segments land makes the reveal lurch.
    final remaining = (_estChars - _producedChars).clamp(0, 1 << 30);
    t += remaining * 125;
    return t > 0 ? t : _currentTotalMs;
  }

  /// Measures time to first-audio / total for the active reply.
  Stopwatch? _ttsClock;

  /// Monotonic clock for inter-segment-gap measurement (see [_drainQueue]).
  /// Measures the pause between consecutive played segments of the current
  /// reply. Gapless playback keeps this near 0; exposed for tests + logs.
  final PlayGapMonitor _gap = PlayGapMonitor(_monoNowMs);
  int get maxPlayGapMs => _gap.maxGapMs;

  static int _monoNowMs() => _nowMsStopwatch.elapsedMilliseconds;
  static final Stopwatch _nowMsStopwatch = Stopwatch()..start();

  /// Starts a streaming playback session. Any previous TTS/replay is stopped
  /// and its audio invalidated. Returns the completion future via [finishReply].
  Future<void> beginReply({void Function()? onFirstAudio}) async {
    // Set the engine active synchronously (before any await) so the first
    // enqueueText() right after this call is accepted.
    _ttsStreamSub?.cancel();
    _ttsStreamSub = null;
    // Supersede every encode still in flight. They keep running to completion --
    // cancelling ffmpeg would be its own risk -- but when they land they are
    // recognised as belonging to a dead reply and change nothing.
    _encodeEpoch++;
    _streamSessionId++;
    _streamingActive = false;
    _replySessionId = _streamSessionId++;
    _replyActive = true;
    _finishAsked = false;
    _outstandingTexts = 0;
    _estChars = 0;
    _producedChars = 0;
    _producedDurMs = 0;
    _lockedRateCharsPerMs = null;
    _batchQueue.clear();
    _replyText.clear();
    _firstAudioCb = onFirstAudio;
    _sampleRate = 0;
    _segmentSamples.clear();
    // NOTE: _drainingEngine is deliberately NOT reset here. It belongs to the
    // pump in _drainQueue, not to a reply. Clearing it from here let a second
    // pump start while the first was still running, and both then popped the
    // same queue and advanced the same cursor. The running pump re-reads the
    // per-reply state every iteration, so it simply serves this reply instead.
    _firstAudioFired = false;
    _oggQueue.clear();
    _replaySegmentsCapture.clear();
    _segIndex = 0;
    _completedMs = 0;
    _droppedSegments = 0;
    _droppedMs = 0;
    _synthesisedSegments = 0;
    _enqueuedSegments = 0;
    _nextSegmentIndex = 0;
    _segPlayableLogged.clear();
    _stopSignal = Completer<void>();
    _ttsClock = Stopwatch()..start();
    _noteProgress();
    _gap
      ..reset()
      ..segmentEnded();

    playbackProgress.value = 0;
    _sentenceCompletedMs = 0;
    _sentenceTotalMs = 0;
    _lastReplySegments = null; // a new reply supersedes the old "current file"

    _currentTotalMs = 2000;
    _streamingActive = true;
    _pendingCompleter = Completer<SpeakResult?>();

    DebugLog.log('TTS-START', 'session=$_replySessionId');

    final sessionId = _replySessionId;
    // The online provider produces ready-made audio files and never sends
    // worker messages, so it also works when no Supertonic model is installed.
    final worker = _worker;
    if (worker == null) {
      await _player?.stop();
      debugPrint('[TTS] Streaming playback session started (online)');
      return;
    }
    _ttsStreamSub = worker.ttsStream.listen((msg) {
      // Ignore stale messages from a previous cancelled session.
      if (msg['streamId'] != sessionId || !_replyActive) return;
      final cmd = msg['cmd'] as String?;
      // A throw anywhere in here used to be fatal to the reply, silently and
      // completely. This handler is a stream callback: an exception escaping it
      // is reported by the framework and then nothing else runs, so every step
      // after the throw was skipped -- including the decrement that tells the
      // engine a segment is finished. The reply then waited for a segment that
      // had already been accounted for, and could never end. That is exactly
      // what a real `Float32List.sublistView` alignment error did here.
      //
      // So the accounting is in a `finally`, not after the work: whatever goes
      // wrong in handling a message, the reply is still told the segment is done
      // and given the chance to finish.
      try {
        _handleTtsMessage(msg, cmd);
      } catch (e, st) {
        // The stack goes in the log file too. `debugPrint` alone meant the one
        // diagnostic that matters went to stdout and never reached the file the
        // bug reports come from, so all that survived was the message.
        final top = st
            .toString()
            .split('\n')
            .where((l) => l.contains('kotoba/') || l.contains('dart:'))
            .take(4)
            .join(' <- ');
        DebugLog.log('TTS-THROW', 'handling $cmd threw: $e | $top');
        debugPrint('[TTS] handler error on $cmd: $e\n$st');
      } finally {
        if (cmd == 'ttsDone') {
          _onSegmentFinished(msg['index'] as int?);
        }
      }
    });

    await _player?.stop();
    debugPrint('[TTS] Streaming playback session started');
  }

  /// Tells the engine one segment is finished, whatever happened above.
  ///
  /// Kept out of the message handler so it runs from a `finally`: a reply whose
  /// bookkeeping is skipped is a reply that never ends, and that is a far worse
  /// failure than one segment going missing.
  void _onSegmentFinished(int? index) {
    if (_batchQueue.isNotEmpty) {
      final b = _batchQueue.removeAt(0);
      _producedChars += b.chars;
      _producedDurMs += b.durMs;
      _lockRevealRate();
    }
    if (_outstandingTexts > 0) _outstandingTexts--;
    // If the throw happened before the segment was filed, close its slot so the
    // player stops waiting for audio that was never going to be encoded.
    if (index != null && !_oggQueue.hasOrder(index) && _pendingOggCount == 0) {
      _oggQueue.markUnavailable(index);
    }
    _drainQueue();
    _tryCompleteEngine();
  }

  void _handleTtsMessage(Map<String, dynamic> msg, String? cmd) {
    if (cmd == 'ttsChunk') {
      final samples = msg['samples'] as Float32List?;
      if (samples == null || samples.isEmpty) return;
      if (_sampleRate == 0 && msg.containsKey('sampleRate')) {
        _sampleRate = msg['sampleRate'] as int;
      }
      // Already edge-trimmed by the worker, which owns the per-sample work so
      // that this isolate stays free to draw the app. Stored as-is: the
      // trimmed samples are what is played, and the padding never is.
      //
      // Collected under the segment's own index. There used to be one buffer
      // and a size threshold, on the reasoning that a synthesis arrives in
      // pieces worth cutting up: that reasoning is how a segment's audio got
      // filed under the wrong index, and how some of it got filed nowhere. One
      // synthesis in, one segment out -- no threshold, nothing to guess.
      final idx = msg['index'] as int? ?? _segIndex;
      _segmentSamples.putIfAbsent(idx, () => <Float32List>[]).add(samples);
    } else if (cmd == 'ttsDone') {
      final sr = msg['sampleRate'] as int? ?? _sampleRate;
      if (sr > 0) _sampleRate = sr;
      _synthesisedSegments++;
      final doneIndex = msg['index'] as int? ?? _segIndex;
      DebugLog.log(
        'TTS-SYNTH',
        'segment $doneIndex synthesised, '
            '${_outstandingTexts - 1} still queued'
            '${(msg['totalSamples'] as int? ?? 0) == 0 ? ' (NO AUDIO)' : ''}',
      );
      if (msg['gaveUpOnLeadingTrim'] == true) {
        // Padding was kept because a leading run was longer than framing
        // silence should be. Loud on purpose: it is the difference between a
        // slightly late-sounding reply and a reply that lost a word.
        DebugLog.log(
          'TTS-PAD',
          'segment ${_segIndex} kept up to '
              '${PcmSilenceTrimmer.maxPendingMs}ms of leading padding rather '
              'than risk dropping the first word',
        );
      }
      // The worker has finished this segment, so its audio is complete. Seal
      // it and encode it. If it produced nothing, say so and close the slot, so
      // playback moves on instead of waiting for audio that will never exist.
      _flushBuffer(index: doneIndex);
    }
  }

  /// Queues [text] for synthesis+playback in this session. Multiple calls are
  /// spoken in order (the worker serializes them); completion waits for all.
  void enqueueText(String text) {
    if (!_replyActive || _worker == null) return;
    final clean = _textForWorker(text);
    if (clean.isEmpty) return;

    // One synthesis per LANGUAGE, not per reply.
    //
    // The model renders whatever string it is given in a single pass and its
    // voice is tuned for one language, so a reply mixing the learner's target
    // with their native is read with the wrong accent on whichever part it
    // treats as foreign. Splitting at sentence AND language boundaries means each
    // part is one language and is rendered on its own.
    //
    // The splitting happens here rather than in the page so that every caller --
    // streamed replies, history replay, one-shot speak -- gets the same
    // segments, and so nothing can silently go back to one pass for the whole
    // reply.
    //
    // Enqueued as several units of ONE reply, which is what keeps playback
    // gapless: the segments queue behind each other and the existing two-player
    // crossfade joins them. Each unit's edge silence is removed by the trimmer
    // on the way through, so what meets at the seam is speech.
    // The configured pair is passed so the segmenter can also split two
    // languages that share a script (en-de). Without it, script alone cannot
    // tell English from German and the mixed reply stays in one synthesis pass.
    final segments = TtsSegmenter.segments(
      clean,
      target: _pendingPair.target,
      native: _pendingPair.native_,
    );
    DebugLog.log(
      'TTS-SPLIT',
      '${clean.length} chars -> ${segments.length} segment(s) '
          'pair=${_pendingPair.native_}-${_pendingPair.target}'
          '${segments.length > 1 ? ' «${_truncate(segments.join(" | "))}»' : ''}',
    );

    for (final seg in segments) {
      if (seg.trim().isEmpty) continue;
      _outstandingTexts++;
      _estChars += seg.length;
      _batchQueue.add((chars: seg.length, durMs: 0));
      _replyText.write(seg);
      _currentTotalMs = (_estChars * 125).clamp(2000, 120000);
      DebugLog.log(
        'TTS-ENQ',
        'chars=${seg.length} totalChars=$_estChars '
            'out=$_outstandingTexts text=«${_truncate(seg)}»',
      );
      // The index is how the worker labels every message this synthesis
      // produces, and it is what lets the receiving side know which segment it is
      // looking at. The reply's stream id is the same for all of them, so it
      // cannot do that job.
      _enqueuedSegments++;
      // Per-chunk speed, not per reply: a mixed reply can contain a Latin
      // sentence and a Japanese one, and only the latter needs slowing down.
      final chunkSpeed = ttsSpeedForChunk(_activeSpeed, seg);
      DebugLog.log(
        'TTS-SPEED',
        'global=${_activeSpeed.toStringAsFixed(2)} '
            'chunk=${chunkSpeed.toStringAsFixed(2)} '
            'text=«${_truncate(seg)}»',
      );
      final lang = kTtsExplicitLanguage
          ? _languageLabeler.label(
              seg,
              target: _pendingPair.target,
              native: _pendingPair.native_,
            )
          : null;
      DebugLog.log(
        'TTS-LANG-SEG',
        'segment #$_nextSegmentIndex lang=$lang text=«${_truncate(seg)}»',
      );
      _worker!.synthesizeStream(
        seg,
        index: _nextSegmentIndex++,
        sid: _activeSpeakerId,
        speed: chunkSpeed,
        id: _replySessionId,
        lang: lang,
      );
    }
  }

  /// Number of enqueued-but-not-yet-synthesized text batches. Used by the UI to
  /// apply backpressure so the worker can't run far ahead of playback.
  int get outstandingTextCount => _outstandingTexts;

  /// Marks the reply as complete (no more [enqueueText]) and resolves once all
  /// enqueued audio has been synthesized and played.
  Future<SpeakResult?> finishReply() {
    if (!_replyActive) return Future.value(null);
    _finishAsked = true;
    final future = _pendingCompleter?.future;
    _tryCompleteEngine();
    return future ?? Future.value(null);
  }

  /// Returns the text accumulated so far in the active reply (for karaoke).
  String get replyTextSoFar => _replyText.toString();

  /// Completes the reply only when everything is finished: all text enqueued,
  /// all units done, all OGG conversions done (count==0), and the queue drained.
  void _tryCompleteEngine() {
    if (!_replyActive || !_finishAsked || _outstandingTexts != 0) return;
    if (_oggQueue.isNotEmpty || _pendingOggCount != 0 || _drainingEngine)
      return;

    final completer = _pendingCompleter;
    if (completer == null || completer.isCompleted) return;
    _currentTotalMs = _completedMs;
    _sentenceCompletedMs = 0;
    _sentenceTotalMs = 0;
    _streamingActive = false;
    playbackProgress.value = 1.0;
    final duration = Duration(milliseconds: _completedMs);
    debugPrint('[TTS] Streaming done: ${duration.inMilliseconds}ms');
    var clockMs = 0;
    final clock = _ttsClock;
    if (clock != null) {
      clock.stop();
      clockMs = clock.elapsedMilliseconds;
      DebugLog.log('TTS-DONE', '${clock.elapsedMilliseconds}ms');
      if (_droppedSegments > 0) {
        DebugLog.log(
          'TTS-LOSS',
          '$_droppedSegments segment(s) generated but never played '
              '(${_droppedMs.round()}ms of audio missing from this reply)',
        );
      }
    }
    DebugLog.log('LA', 'ttsTotal=${clockMs}ms');
    _lastReplySegments = _replaySegmentsCapture.isEmpty
        ? null
        : List.of(_replaySegmentsCapture);
    _replyActive = false;
    _pendingCompleter = null;
    _replyWatchdog?.cancel();
    _replyWatchdog = null;
    completer.complete(SpeakResult(_replyText.toString(), duration));
  }

  /// Awaits [f], giving up after [_playStartTimeoutMs] and reporting false.
  ///
  /// Every unbounded await on the audio backend is a way for a reply to stop
  /// making progress without any error anywhere. The pump is the only thing that
  /// moves audio along, so a single await that never returns is a dead interface
  /// and a reply stuck on "playing". The ceiling is deliberately far longer than
  /// starting playback needs, because the cost of waiting is a slightly slower
  /// healthy path and the cost of not waiting is a permanently stuck app.
  Future<bool> _bounded(Future<void> f, String what) async {
    try {
      await f.timeout(const Duration(milliseconds: _playStartTimeoutMs));
      return true;
    } catch (e) {
      DebugLog.log(
        'TTS-STALL',
        '$what did not finish within '
            '${_playStartTimeoutMs}ms: $e',
      );
      return false;
    }
  }

  /// Plays the reply's segments, strictly in order, one at a time.
  ///
  /// This replaces a two-player crossfade that overlapped consecutive segments to
  /// hide the join. It was solving a real problem -- each independently rendered
  /// segment carries the model's framing silence, so untrimmed they butt together
  /// with a gap -- but the trimmer removes that silence at the source, and the
  /// crossfade then bought its smoothness by starting the next player before the
  /// previous one had finished and stopping the previous one 70ms later. That
  /// races the audio backend to save a few tens of milliseconds, and it was
  /// implicated in truncated openings.
  ///
  /// Sequential playback also removes the reason this function could hang. The
  /// crossfade loop waited on `onPlayerComplete` for a segment to finish, with
  /// `getCurrentPosition()` as a fallback, and the code even carried a comment
  /// admitting the position "can stall at 0". When it did, the loop never exited,
  /// the outer loop that checks for missing segments was never reached, and the
  /// reply sat on "playing" indefinitely. Now the wait has a ceiling derived from
  /// the segment's own known duration, so it cannot outlast the audio.
  Future<void> _drainQueue() async {
    if (_drainingEngine) return;
    _drainingEngine = true;

    Future<void> wait(int ms) async {
      final stop = _stopSignal;
      await Future.any<void>([
        Future<void>.delayed(Duration(milliseconds: ms)),
        if (stop != null) stop.future else Future<void>.delayed(Duration.zero),
      ]);
    }

    try {
      while (true) {
        final stopSignal = _stopSignal;
        if (stopSignal != null && stopSignal.isCompleted) break;

        // The worker has synthesised every segment of this reply, and nothing is
        // being encoded. So if the next index is not ready, it never will be --
        // and waiting for it is the hang, not the cure.
        final nothingLeftToArrive =
            _synthesisedSegments >= _enqueuedSegments && _pendingOggCount == 0;

        if (_oggQueue.isReady) {
          final seg = _oggQueue.takeNext()!;
          _noteProgress();
          final gapMs = _gap.segmentStarted();
          if (gapMs > 100) DebugLog.log('TTS-GAP', 'gapMs=$gapMs');
          if (!_firstAudioFired) {
            _firstAudioFired = true;
            final clock = _ttsClock;
            if (clock != null) {
              DebugLog.log('TTS-FIRST', '${clock.elapsedMilliseconds}ms');
            }
            final cb = _firstAudioCb;
            _firstAudioCb = null;
            cb?.call();
          }

          _sentenceCompletedMs = _completedMs;
          _sentenceTotalMs = seg.durationMs;
          if (!await _playSegment(seg, wait)) break;
          _completedMs += seg.durationMs;
          if (_batchQueue.isNotEmpty) {
            final b = _batchQueue.removeAt(0);
            _producedChars += b.chars;
            _producedDurMs += b.durMs;
            _lockRevealRate();
          }
          continue;
        }

        if (_oggQueue.isEmpty) {
          if (nothingLeftToArrive) break;
          await wait(_pollMs);
          continue;
        }

        // Segments are waiting but not this one's turn, so there is a gap in the
        // order. If nothing can still fill it, step over it; if something can,
        // wait for it.
        if (nothingLeftToArrive) {
          DebugLog.log(
            'TTS-HOLE',
            'segment ${_oggQueue.nextOrder} never arrived; '
                '${_oggQueue.length} segment(s) still queued, '
                'losing ${_oggQueue.lostOrders.length}',
          );
          _oggQueue.skipPermanentGaps();
          continue;
        }
        await wait(_pollMs);
      }
    } finally {
      _drainingEngine = false;
      _tryCompleteEngine();
    }
  }

  /// Plays one segment to the end, and reports whether the reply should continue.
  ///
  /// Returns false only if playback could not be started at all, which abandons
  /// the reply rather than leaving it on "playing".
  Future<bool> _playSegment(
    _OggSegment seg,
    Future<void> Function(int) wait,
  ) async {
    final player = _player;
    if (player == null) return false;
    try {
      await player.stop();
    } catch (_) {}
    if (!await _bounded(
      player.play(DeviceFileSource(seg.path)),
      'start segment #${seg.order}',
    )) {
      DebugLog.log(
        'TTS-STALL',
        'the player never started segment '
            '#${seg.order} (${seg.durationMs}ms); abandoning this reply rather '
            'than leaving it on "playing"',
      );
      _droppedSegments++;
      _droppedMs += seg.durationMs;
      return false;
    }

    // How much of the file is already gone by the time the sink is actually
    // running. This is the number the lead-in is sized against, and it has never
    // been measured before -- every theory about the missing first word was a
    // guess because nothing here reported the player's own view of time.
    //
    // `play()` returning says only that the pipeline was told to play. If the
    // position is already at 200ms when we first look, 200ms of audio was
    // consumed before anything reached the speakers.

    // Wait for the audio to finish, with a hard ceiling. The segment's own
    // trimmed duration is known, so the wait is bounded by construction: it
    // cannot outlast the audio it is waiting for, whatever the backend does.
    // Generous because a busy machine really is slower -- the alternative is
    // cutting a reply off mid-sentence.
    final deadline = seg.durationMs * 2 + 3000;
    var waited = 0;
    var lastPos = -1;
    var stuckPolls = 0;
    var biggestJump = 0;
    while (waited < deadline) {
      final stop = _stopSignal;
      if (stop != null && stop.isCompleted) return true;
      var pos = lastPos;
      try {
        final p = await player.getCurrentPosition();
        if (p != null) pos = p.inMilliseconds;
      } catch (_) {}
      if (pos > lastPos) {
        // The largest single step in reported position is where the sink's
        // start-up cost actually shows up: the poll interval is 30ms, so a jump
        // far larger than that is audio that was consumed between two samples,
        // which is audio the listener never heard. Sampling right after play()
        // returned showed nothing at all, because the pipeline had not begun by
        // then -- the loss is only visible in the gap between two positions.
        final jump = pos - lastPos;
        if (jump > biggestJump) biggestJump = jump;
        lastPos = pos;
        stuckPolls = 0;
        _noteProgress();
        if (pos >= seg.durationMs) break;
      } else {
        // A position that never moves is a backend that has stopped reporting.
        // Count it, and after a couple of seconds take the known duration as
        // authoritative rather than waiting for a signal that is not coming.
        stuckPolls++;
        if (stuckPolls >= 20) {
          DebugLog.log(
            'TTS-STALL',
            'the player stopped reporting position '
                'during segment #${seg.order} at ${lastPos}ms of '
                '${seg.durationMs}ms; finishing it on the clock instead',
          );
          break;
        }
      }
      await wait(_pollMs);
      waited += _pollMs;
    }
    _gap.segmentEnded();
    // Reported for every segment, because whether the cost is paid once per reply
    // or once per segment decides the shape of the next fix.
    if (biggestJump > _pollMs * 4) {
      DebugLog.log(
        'TTS-LEAD',
        'segment #${seg.order} (${seg.durationMs}ms): '
            'the player jumped ${biggestJump}ms between two samples, so that much '
            'was consumed without being heard; lead-in is ${leadInMs}ms',
      );
    }
    return true;
  }

  /// Encodes one finished segment to OGG and files it under [index].
  ///
  /// One synthesis in, one segment out. The previous version accumulated
  /// everything into a single buffer and cut it up by a duration threshold,
  /// which meant the cutting decided which segment a piece of audio belonged to
  /// -- and when the threshold and the actual segment boundaries disagreed, audio
  /// was filed under the wrong index or under none at all, and playback waited
  /// forever for a segment that was never going to arrive. The worker knows
  /// exactly where each synthesis ends, so this no longer guesses.
  void _flushBuffer({required int index}) {
    final pieces = _segmentSamples.remove(index);
    if (_sampleRate == 0) return;
    final total = pieces == null
        ? 0
        : pieces.fold<int>(0, (a, c) => a + c.length);
    if (total == 0) {
      // The model produced silence for this text. Close the slot explicitly:
      // the player must not wait on it, and the reason belongs in the log
      // because "one part of the reply was silent" is otherwise invisible.
      DebugLog.log(
        'TTS-SILENT',
        'segment $index produced no audio at all; '
            'skipping it so the rest of the reply still plays',
      );
      _oggQueue.markUnavailable(index);
      _droppedSegments++;
      _drainQueue();
      _tryCompleteEngine();
      return;
    }
    var pcm = _assembleChunks(pieces ?? const <Float32List>[], total);
    if (pcm.length != total * 4) {
      DebugLog.log(
        'TTS-PCM',
        'assembled ${pcm.length} bytes for $total '
            'samples; expected ${total * 4}',
      );
    }
    // Trimming is an optimisation: it removes the model's padding so consecutive
    // segments do not butt together with a gap. It is never worth losing audio
    // over, and it is exactly what threw here -- taking every segment of every
    // reply with it, silently, which is how a repair turned into an outage.
    // So a failure here costs the padding, never the speech.
    try {
      pcm = _trimTrailingPcm(pcm, _sampleRate);
    } catch (e) {
      DebugLog.log(
        'TTS-THROW',
        'trailing trim failed on segment $index '
            '($total samples): $e -- playing it untrimmed rather than losing it',
      );
    }
    // Lead-in silence.
    //
    // The file is provably complete -- the speaker button replays the same bytes
    // and the first word is there -- so what is missing is consumed by the time
    // the audio becomes audible. The cause is in audioplayers_linux: every
    // `play()` does `SetPosition(0); Resume();` while the plugin's source-setup
    // handler tears the pipeline to GST_STATE_NULL and rebuilds it for the new
    // URI. The sink is renegotiated on every segment, decoding starts
    // immediately, and the head of the file is spent before anything is heard.
    // Turning the volume up on a TV that is already showing the programme.
    //
    // The fix is to make that cost land on silence instead of speech. The amount
    // is generous on purpose: too much is a barely perceptible pause, too little
    // is the bug again, and the real figure is measured by TTS-LEAD below rather
    // than guessed.
    final isOpener = index == 0;
    final leadMs = isOpener ? leadInMs : interSegmentLeadInMs;
    final lead = _sampleRate * leadMs ~/ 1000;
    if (lead > 0) {
      final padded = Uint8List(pcm.length + lead * 4);
      // Uint8List is zero-filled, so the head is silence by construction.
      padded.setRange(lead * 4, padded.length, pcm);
      pcm = padded;
    }
    final sampleCount = pcm.length ~/ 4;
    final durMs = (sampleCount * 1000 / _sampleRate).round();
    if (isOpener) {
      DebugLog.log(
        'TTS-LEAD',
        'reply opens with ${leadInMs}ms of silence so '
            'the sink can come up before the first word; later parts get '
            '${interSegmentLeadInMs}ms each',
      );
    }
    if (durMs <= 0) {
      DebugLog.log(
        'TTS-SILENT',
        'segment $index was $total samples of '
            'silence, all trimmed away; skipping it',
      );
      _oggQueue.markUnavailable(index);
      _droppedSegments++;
      _drainQueue();
      _tryCompleteEngine();
      return;
    }
    if (_batchQueue.isNotEmpty) {
      _batchQueue[0] = (
        chars: _batchQueue[0].chars,
        durMs: _batchQueue[0].durMs + durMs,
      );
    }
    final epoch = _encodeEpoch;
    _encodesInFlight[index] = epoch;
    if (epoch != _encodeEpoch) return;
    _pcmToOgg(pcm, _sampleRate, tag: index)
        .then((oggPath) {
          _encodesInFlight.remove(index);
          if (epoch != _encodeEpoch) return;
          if (oggPath == null) {
            DebugLog.log(
              'TTS-DROP',
              'segment $index ($sampleCount samples) '
                  'discarded - audio generated but never played',
            );
            _droppedSegments++;
            _droppedMs += durMs;
            // Close the hole, or every later segment is stranded behind it.
            _oggQueue.markUnavailable(index);
            _drainQueue();
            _tryCompleteEngine();
            return;
          }
          final ready = _ttsClock?.elapsedMilliseconds ?? -1;
          DebugLog.log(
            'TTS-SEG',
            '#$index $sampleCount samples (${pcm.length} bytes) -> ${durMs}ms '
                'playable at ${ready}ms',
          );
          _oggQueue.add(index, _OggSegment(oggPath, durMs, index));
          _noteProgress();
          _replaySegmentsCapture.add(oggPath);
          _drainQueue();
          _tryCompleteEngine();
        })
        .catchError((e) {
          _encodesInFlight.remove(index);
          DebugLog.log(
            'TTS-OGG',
            'segment $index threw and will NOT be played: $e',
          );
          if (epoch != _encodeEpoch) return;
          _droppedSegments++;
          _oggQueue.markUnavailable(index);
          _drainQueue();
          _tryCompleteEngine();
        });
  }

  /// Cancels any in-progress streaming TTS synthesis and stops playback.
  /// Completes the pending completer so any caller awaiting
  /// [speakStreamed] is unblocked immediately.
  Future<void> stopStreaming() async {
    DebugLog.log('TTS-STOP', 'stopping streaming + playback');
    _replyWatchdog?.cancel();
    _replyWatchdog = null;
    _ttsStreamSub?.cancel();
    _ttsStreamSub = null;
    _streamSessionId++; // Invalidate any in-flight messages.
    _streamingActive = false;
    _replyActive = false;
    _segmentSamples.clear();
    playbackProgress.value = 0;
    _sentenceCompletedMs = 0;
    _sentenceTotalMs = 0;
    // Unblock a _drainQueue await on onPlayerComplete.
    final stopSignal = _stopSignal;
    if (stopSignal != null && !stopSignal.isCompleted) stopSignal.complete();
    await _player?.stop();

    // Unblock the caller awaiting speakStreamed.
    final pending = _pendingCompleter;
    if (pending != null && !pending.isCompleted) {
      _pendingCompleter = null;
      pending.complete(null);
    }

    // Interrupt an active replay of the last reply.
    final rp = _replayCompleter;
    if (rp != null && !rp.isCompleted) rp.complete();
    _replayCompleter = null;
  }

  /// Replays the last completed reply from its saved OGG segment files — no
  /// TTS synthesis, no worker call. Returns when playback finishes or is
  /// interrupted by [stopStreaming]/[clearReplayAudio].
  Future<void> replayLast() async {
    final segs = _lastReplySegments;
    if (segs == null || segs.isEmpty) return;

    _ttsStreamSub?.cancel();
    _ttsStreamSub = null;
    _streamSessionId++;
    _streamingActive = false;
    playbackProgress.value = 0;
    _sentenceCompletedMs = 0;
    _sentenceTotalMs = 0;
    await _player?.stop();

    final done = Completer<void>();
    _replayCompleter = done;
    try {
      for (final path in segs) {
        if (done.isCompleted) break;
        if (!File(path).existsSync()) continue;
        await _player!.stop();
        await _player!.play(DeviceFileSource(path));
        await Future.any<void>([_player!.onPlayerComplete.first, done.future]);
      }
    } finally {
      if (!done.isCompleted) done.complete();
      if (identical(_replayCompleter, done)) _replayCompleter = null;
    }
  }

  /// Deletes the saved reply audio so it can no longer be replayed. Called
  /// whenever the user starts a new recording or switches/resets a session.
  Future<void> clearReplayAudio() async {
    final rp = _replayCompleter;
    if (rp != null && !rp.isCompleted) rp.complete();
    _replayCompleter = null;
    await _player?.stop();
    for (final path in _lastReplySegments ?? const <String>[]) {
      try {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    _lastReplySegments = null;
  }

  /// Converts raw PCM16 LE bytes to OGG via ffmpeg without writing a WAV.
  /// Pipes the PCM data to ffmpeg's stdin and reads the OGG from disk.
  /// [suffix] differentiates concurrent segment files (e.g. '_seg0').
  Future<String?> _pcmToOgg(
    Uint8List pcm,
    int sampleRate, {
    int tag = 0,
  }) async {
    final tempDir = await getTemporaryDirectory();
    // Windows plays WAV natively, but its audio backend is unreliable with
    // Vorbis/OGG and stock Windows has no ffmpeg. Encode to WAV directly —
    // no subprocess, no pipe, no codec to fail. Online speech uses MP3 and is
    // unaffected; this is the local Supertonic path only.
    if (Platform.isWindows) {
      return _writeWavSegment(tempDir, pcm, sampleRate, tag);
    }
    // A name no other encode has ever used, and never will again.
    //
    // This used to be 'kotoba_stream_seg$idx.ogg' with idx restarting at 0 for
    // every reply, so each reply wrote the same three filenames. A reply that had
    // not finished -- which, given the stalls above, happened often -- had those
    // exact files open or about to open, and the next reply's encode overwrote
    // them underneath the player. The audible result was a truncated opening:
    // the first word of a part simply not there.
    final oggPath = p.join(tempDir.path, 'kotoba_${_encodeSerial++}_$tag.ogg');
    try {
      // f32le, not s16le: the buffer holds the model's own floats and ffmpeg
      // narrows them to int16 itself while encoding. Converting here instead
      // meant a per-sample loop on the interface isolate, which is a freeze for
      // a long reply. Both formats are little-endian on the platforms this runs
      // on, which is also what the previous s16le pipe assumed.
      final process = await Process.start('ffmpeg', [
        '-y',
        '-f',
        'f32le',
        '-ar',
        sampleRate.toString(),
        '-ac',
        '1',
        '-i',
        'pipe:0',
        '-c:a',
        'libvorbis',
        '-q:a',
        '4',
        oggPath,
      ]);
      // ffmpeg prints its banner and progress to stderr. Process.start pipes
      // both streams, and leaving them undrained fills the pipe buffer: ffmpeg
      // blocks on stderr, stops reading stdin, and both stdin.close() and
      // exitCode hang forever. The segment then stays "in flight" until the
      // watchdog ends the reply with no audio at all. Drain both pipes.
      final stderr = BytesBuilder();
      process.stdout.listen((_) {});
      final stderrSub = process.stderr.listen(stderr.add);
      process.stdin.add(pcm);
      await process.stdin.close();
      final exitCode = await process.exitCode;
      await stderrSub.cancel();
      if (exitCode == 0 && File(oggPath).existsSync()) {
        return oggPath;
      }
      DebugLog.log(
        'TTS-OGG',
        'ffmpeg failed (exit=$exitCode) for segment $tag '
            '(${pcm.length ~/ 4} samples) — falling back to WAV: '
            '${utf8.decode(stderr.takeBytes(), allowMalformed: true).trim()}',
      );
    } catch (e) {
      DebugLog.log(
        'TTS-OGG',
        'ffmpeg unavailable for segment $tag: $e '
            '(${pcm.length ~/ 4} samples) — falling back to WAV',
      );
    }
    // ffmpeg is unavailable or failed: WAV still plays everywhere.
    return _writeWavSegment(tempDir, pcm, sampleRate, tag);
  }

  /// Writes the model's own float samples as a 16-bit PCM WAV. Used as the
  /// primary encoder on Windows and as the fallback when ffmpeg is missing.
  Future<String?> _writeWavSegment(
    Directory tempDir,
    Uint8List pcm,
    int sampleRate,
    int tag,
  ) async {
    try {
      final wavPath = p.join(
        tempDir.path,
        'kotoba_${_encodeSerial++}_$tag.wav',
      );
      final aligned = pcm.length - (pcm.length % 4);
      final samples = Float32List.sublistView(pcm, 0, aligned);
      await File(wavPath).writeAsBytes(encodeWav(samples, sampleRate));
      if (File(wavPath).existsSync()) return wavPath;
    } catch (e) {
      DebugLog.log('TTS-OGG', 'WAV encode failed for segment $tag: $e');
    }
    return null;
  }

  /// Assembles accumulated float32 chunks into a single PCM16 LE byte buffer.
  /// Concatenates the buffered chunks into one raw float buffer for ffmpeg.
  ///
  /// This is a copy and nothing else, and that is deliberate. The obvious version
  /// -- loop over the samples and write each one as int16 -- is per-sample work on
  /// the isolate that draws the interface, and it was the last place a reply
  /// could still freeze the app: measured at 44ms for a 60-second reply
  /// (tool/trimmer_perf.dart), because the model emits one chunk per synthesis
  /// and the whole segment therefore arrived in a single message.
  ///
  /// ffmpeg reads `f32le` natively and clips to int16 itself when encoding, so
  /// the app does not have to. The bytes go to the encoder exactly as the model
  /// produced them.
  static Uint8List _assembleChunks(List<Float32List> chunks, int totalSamples) {
    final bytes = Uint8List(totalSamples * 4);
    final out = Float32List.sublistView(bytes);
    var offset = 0;
    for (final chunk in chunks) {
      out.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    return bytes;
  }

  /// Cuts the trailing near-silence off raw PCM16 LE audio so two streamed TTS
  /// batches connect with a natural breath pause instead of a stacked silence.
  /// Only trims when the silent tail is clearly longer than a natural pause.
  /// Cuts a long silent tail, reading the same raw floats ffmpeg will read.
  ///
  /// Scans in 20ms hops from the end and stops at the last one holding real
  /// audio, so the cost is a handful of hops rather than a pass over the reply.
  static Uint8List _trimTrailingPcm(Uint8List pcm, int sampleRate) {
    // The same threshold _trimTrailingPcm has always used, in float: 300/32767.
    const ampThreshold = 0.00916;
    const minTailSec = 0.25; // only trim if tail is at least this long
    const keepTailSec = 0.12; // leave this much rest at the end

    final hopSamples = sampleRate ~/ 50; // 20 ms
    // float32, so the buffer must be a whole number of 4-byte samples to be
    // viewable at all. `Float32List.sublistView` throws if it is not, and this
    // function used to be able to throw that from inside a stream callback --
    // which silently discarded the segment, skipped the reply's bookkeeping and
    // left the reply unable to finish. So the alignment is established here,
    // visibly, instead of being assumed by whoever built the buffer.
    final aligned = pcm.length - (pcm.length % 4);
    if (aligned != pcm.length) {
      DebugLog.log(
        'TTS-PCM',
        'trailing-trim received ${pcm.length} bytes, '
            'which is not a whole number of float samples; using $aligned',
      );
    }
    final totalSamples = aligned ~/ 4;
    if (totalSamples <= hopSamples) return pcm;
    final samples = Float32List.sublistView(pcm, 0, aligned);

    // Find the last 20ms hop that still contains real audio.
    var lastHot = -1;
    for (var t = totalSamples - hopSamples; t >= 0; t -= hopSamples) {
      var maxAbs = 0.0;
      final end = (t + hopSamples) < totalSamples
          ? t + hopSamples
          : totalSamples;
      for (var i = t; i < end; i++) {
        final a = samples[i].abs();
        if (a > maxAbs) maxAbs = a;
      }
      if (maxAbs >= ampThreshold) {
        lastHot = end;
        break;
      }
    }
    if (lastHot < 0) return pcm;

    final newSampleCount = lastHot + (sampleRate * keepTailSec).round();
    if (newSampleCount >= totalSamples) return pcm; // nothing to cut
    final cutSamples = totalSamples - newSampleCount;
    if (cutSamples < sampleRate * minTailSec) return pcm; // natural pause
    return pcm.sublist(0, newSampleCount * 4);
  }

  Future<String> _convertToOgg(String wavPath, String oggPath) async {
    try {
      final result = await Process.run('ffmpeg', [
        '-y',
        '-i',
        wavPath,
        '-c:a',
        'libvorbis',
        '-q:a',
        '4',
        oggPath,
      ]);
      if (result.exitCode == 0 && File(oggPath).existsSync()) {
        debugPrint(
          '[TTS] Converted to OGG: ${File(oggPath).lengthSync()} bytes',
        );
        return oggPath;
      }
      debugPrint('[TTS] ffmpeg conversion failed: ${result.stderr}');
    } catch (e) {
      debugPrint('[TTS] ffmpeg error: $e');
    }
    return wavPath;
  }

  Future<void> stopPlayback() async {
    playbackProgress.value = 0;
    await _player?.stop();
  }

  Future<void> _playFile(String path, {int totalMs = 0}) async {
    playbackProgress.value = 0;
    _currentTotalMs = totalMs;
    await _player!.stop();
    await _player!.play(DeviceFileSource(path));
  }

  Future<void> dispose() async {
    _streamingActive = false;
    _replyActive = false;
    _segmentSamples.clear();
    await _posSub?.cancel();
    await _durSub?.cancel();
    await _completeSub?.cancel();
    _posSub = null;
    _durSub = null;
    _completeSub = null;
    _recorder?.dispose();
    await _player?.dispose();
    _player = null;
    await _worker?.stop();
    _worker = null;
    await _edgeTts?.close();
    _edgeTts = null;
    await _stt?.release();
    _stt = null;
    _initialized = false;
  }
}

/// Debug-log helper: keeps a TTS line greppable without flooding the console
/// with a whole reply.
String _truncate(String text, {int max = 200}) =>
    text.length <= max ? text : '${text.substring(0, max)}…';
