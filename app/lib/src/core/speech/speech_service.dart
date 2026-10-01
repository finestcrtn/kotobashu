import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:audioplayers/audioplayers.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../debug/debug_log.dart';
import '../stt/language_pair.dart';
import '../stt/stt_service.dart';
import '../stt/whisper_engine.dart';
import '../text/wire_clean.dart';
import 'play_gap.dart';
import 'voice_bank.dart';
import 'voice_catalog.dart';
import '../lang/pack_checks.dart';
import 'ordered_segment_queue.dart';
import 'pcm_silence_trimmer.dart';
import 'tts_segmenter.dart';
import 'speech_worker.dart';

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

class SpeechService {
  SpeechService({this._modelsDirOverride});

  /// When set (test/dev harness), models come from this directory instead of
  /// being extracted from the bundled assets via rootBundle — lets the service
  /// run under `flutter test` where assets/plugins are unavailable.
  final String? _modelsDirOverride;

  SpeechWorker? _worker;
  AudioPlayer? _player;
  AudioPlayer? _playerB;
  AudioRecorder? _recorder;
  bool _initialized = false;
  bool _recording = false;

  // Gapless two-player playback state (streaming). One segment plays on
  // [_player], the next starts on [_playerB] ~[_crossfadeMs] before the end so
  // snippet joins are silent (no stop/play gap).
  AudioPlayer? _activePlayer;
  int _activeDurMs = 0;
  bool _activeCounted = false;
  static const int _crossfadeMs = 70;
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

  static const _ttsAssets = {
    'assets/models/supertonic/duration_predictor.int8.onnx',
    'assets/models/supertonic/text_encoder.int8.onnx',
    'assets/models/supertonic/vector_estimator.int8.onnx',
    'assets/models/supertonic/vocoder.int8.onnx',
    'assets/models/supertonic/tts.json',
    'assets/models/supertonic/unicode_indexer.bin',
    'assets/models/supertonic/voice.bin',
  };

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
      _stt = SttService(engine: stt.engine, languagePair: _pendingPair, checks: checks);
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
  String _textForWorker(String text) => cleanSpeechText(text);

  Future<bool> init() async {
    if (_initialized) return true;
    try {
      final modelsDir = await _extractModels();

      // How many voices the bank we are about to load actually holds.
      _voiceCount =
          voiceCountFromBank(p.join(modelsDir.path, 'supertonic', 'voice.bin'));
      _voiceId = clampVoiceId(_voiceId, _voiceCount);
      DebugLog.log('TTS-VOICE', 'bank loaded: $_voiceCount voices, '
          'current sid=$_voiceId');

      _worker = SpeechWorker();
      await _worker!.start(modelDir: modelsDir.path);

      // STT engine — Whisper subprocess.
      final whisperEngine = WhisperEngine(
        binary: WhisperEngine.defaultBinary,
        model: WhisperEngine.defaultModel,
        vadBinary: WhisperEngine.defaultVadBinary,
        sileroModel: WhisperEngine.defaultSileroModel,
      );
      _stt = SttService(
          engine: whisperEngine,
          languagePair: _pendingPair,
          checks: _pendingChecks);

      _player = AudioPlayer();
      _playerB = AudioPlayer();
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
          final localProgress =
              (pos.inMilliseconds / _sentenceTotalMs).clamp(0.0, 1.0);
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

      _initialized = true;
      return true;
    } catch (e) {
      debugPrint('Speech init failed: $e');
      return false;
    }
  }

  Future<Directory> _extractModels() async {
    final override = _modelsDirOverride;
    if (override != null) {
      return Directory(override);
    }
    final supportDir = await getApplicationSupportDirectory();
    final dest = Directory(p.join(supportDir.path, 'models'));
    await dest.create(recursive: true);

    for (final asset in _ttsAssets) {
      final rel = asset.replaceFirst('assets/models/', '');
      final target = File(p.join(dest.path, rel));
      if (target.existsSync()) continue;

      final data = await rootBundle.load(asset);
      await target.parent.create(recursive: true);
      await target.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    }
    return dest;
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
    _recordingPath = p.join(tempDir.path, 'kotoba_recording.m4a');

    await _recorder!.start(
      const RecordConfig(
        sampleRate: 16000,
        numChannels: 1,
        encoder: AudioEncoder.aacLc,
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
      _stt = SttService(
          engine: stt.engine, languagePair: pair, checks: _pendingChecks);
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

  /// Stops recording and transcribes via the configured SttService engine.
  Future<String> stopRecordingAndTranscribe() async {
    if (!_recording || _recorder == null) {
      return '';
    }
    _recording = false;
    final path = await _recorder!.stop();
    await _recorder!.dispose();
    _recorder = null;
    DebugLog.log(
      'STT-MIC',
      'record stop → «$path» bytes=${path == null ? 0 : File(path).lengthSync()}',
    );

    if (path == null || path.isEmpty || !File(path).existsSync()) {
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
    if (pcm.isEmpty) return '';

    final stt = _stt;
    if (stt == null) return '';
    final result = await stt.transcribe(pcm);
    await stt.release();
    return result.text;
  }

  /// Decodes AAC/M4A bytes to 16 kHz mono float32 PCM via ffmpeg.
  static Future<Float32List> _decodeToPcm(Uint8List audioBytes) async {
    final dir = await Directory.systemTemp.createTemp('kotoba_decode');
    try {
      final src = File('${dir.path}/in.m4a')..writeAsBytesSync(audioBytes);
      final rawWav = File('${dir.path}/out_s16le.raw');
      // Output signed 16-bit little-endian mono 16 kHz.
      final ff = await Process.run('ffmpeg', [
        '-y', '-i', src.path,
        '-ar', '16000', '-ac', '1',
        '-f', 's16le',
        '-vn', '-sn', '-dn',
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

  Future<Uint8List> stopRecording() async {
    if (!_recording || _recorder == null) {
      return Uint8List(0);
    }
    _recording = false;
    final path = await _recorder!.stop();
    await _recorder!.dispose();
    _recorder = null;
    if (path == null || path.isEmpty) return Uint8List(0);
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
  Future<SpeakResult?> speak(String text, {int? speakerId}) async {
    final sid = speakerId ?? _voiceId;
    if (!_initialized || _worker == null) {
      throw StateError('SpeechService not initialized');
    }
    if (text.trim().isEmpty) return null;

    DebugLog.log('TTS-IN', '«$text»');
    debugPrint('[TTS] Generating for: ${text.length} chars');
    final result = await _worker!.synthesize(text, sid: sid, speed: _speed);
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

    final playablePath = await _convertToOgg(wavPath, oggPath);
    try {
      await File(wavPath).delete();
    } catch (_) {}

    debugPrint('[TTS] Playing: $playablePath (${duration.inMilliseconds}ms)');
    await _playFile(playablePath, totalMs: result.durationMs);
    return SpeakResult(playablePath, duration);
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
    if (!_initialized || _worker == null) {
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
    DebugLog.log('TTS-REPLAY', 'one-shot speakStreamed (chat-history replay)');
    _activeSpeakerId = speakerId ?? _voiceId;
    _activeSpeed = _speed;
    await beginReply(onFirstAudio: onFirstAudio);
    enqueueText(clean);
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
  final List<Float32List> _chunkBuffer = [];
  int _bufferSamples = 0;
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

  /// A reply with no audible progress for this long is declared dead.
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
  static const Duration _replyStallTimeout = Duration(seconds: 30);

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
    DebugLog.log('TTS-WATCHDOG', 'no progress for ${quiet}ms -- ending the '
        'reply. waiting to play: ${_oggQueue.length} segment(s), '
        '$_pendingOggCount encode(s) in flight, $_outstandingTexts text(s) '
        'outstanding, drain pump running: $_drainingEngine, '
        'finished ${_oggQueue.lostOrders.length} segment(s) lost');
    _stopSignal?.complete();
    final completer = _pendingCompleter;
    _replyActive = false;
    _streamingActive = false;
    _pendingCompleter = null;
    playbackProgress.value = 1.0;
    if (completer != null && !completer.isCompleted) {
      completer.complete(SpeakResult(_replyText.toString(),
          Duration(milliseconds: _completedMs)));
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
    if (_bufferSamples > 0) {
      t += (_bufferSamples * 1000) ~/ _sampleRate;
    }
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
    _activePlayer = null;
    _activeDurMs = 0;
    _activeCounted = false;
    _replyText.clear();
    _firstAudioCb = onFirstAudio;
    _sampleRate = 0;
    _chunkBuffer.clear();
    _bufferSamples = 0;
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
    _ttsStreamSub = _worker!.ttsStream.listen((msg) {
      // Ignore stale messages from a previous cancelled session.
      if (msg['streamId'] != sessionId || !_replyActive) return;
      final cmd = msg['cmd'] as String?;

      if (cmd == 'ttsChunk') {
        final samples = msg['samples'] as Float32List?;
        if (samples == null || samples.isEmpty) return;
        if (_sampleRate == 0 && msg.containsKey('sampleRate')) {
          _sampleRate = msg['sampleRate'] as int;
        }
        // Already edge-trimmed by the worker, which owns the per-sample work so
        // that this isolate stays free to draw the app. Stored as-is: the
        // trimmed samples are what is played, and the padding never is.
        _chunkBuffer.add(samples);
        _bufferSamples += samples.length;

        // First flush fires early (0.3s of audio, down from 0.5s) so sound starts
        // sooner; later flushes use a 1.8s cadence. A unit is a slice of ONE
        // synthesis, so a smaller first cut costs nothing but latency.
        final firstThreshold = (_sampleRate * 3) ~/ 10;
        final threshold =
            _firstAudioFired ? (_sampleRate * 9) ~/ 5 : firstThreshold;
        if (_sampleRate > 0 && _bufferSamples >= threshold) {
          _flushBuffer();
        }
      } else if (cmd == 'ttsDone') {
        final sr = msg['sampleRate'] as int? ?? _sampleRate;
        if (sr > 0) _sampleRate = sr;
        _synthesisedSegments++;
        DebugLog.log('TTS-SYNTH', 'segment $_synthesisedSegments of this '
            'reply synthesised, ${_outstandingTexts - 1} still queued');
        if (msg['gaveUpOnLeadingTrim'] == true) {
          // Padding was kept because a leading run was longer than framing
          // silence should be. Loud on purpose: it is the difference between a
          // slightly late-sounding reply and a reply that lost a word.
          DebugLog.log('TTS-PAD', 'segment ${_segIndex} kept up to '
              '${PcmSilenceTrimmer.maxPendingMs}ms of leading padding rather '
              'than risk dropping the first word');
        }
        // Flush any remaining samples for this unit.
        _flushBuffer(trimTail: true);
        // Finalize this batch's produced corpus and lock the reveal rate once.
        if (_batchQueue.isNotEmpty) {
          final b = _batchQueue.removeAt(0);
          _producedChars += b.chars;
          _producedDurMs += b.durMs;
          _lockRevealRate();
        }
        if (_outstandingTexts > 0) _outstandingTexts--;
        _tryCompleteEngine();
      }
    });

    await _player?.stop();
    debugPrint('[TTS] Streaming playback session started');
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
    final segments = TtsSegmenter.segments(clean);
    DebugLog.log('TTS-SPLIT',
        '${clean.length} chars -> ${segments.length} segment(s)'
        '${segments.length > 1 ? ' «${_truncate(segments.join(" | "))}»' : ''}');

    for (final seg in segments) {
      if (seg.trim().isEmpty) continue;
      _outstandingTexts++;
      _estChars += seg.length;
      _batchQueue.add((chars: seg.length, durMs: 0));
      _replyText.write(seg);
      _currentTotalMs = (_estChars * 125).clamp(2000, 120000);
      DebugLog.log('TTS-ENQ',
          'chars=${seg.length} totalChars=$_estChars '
          'out=$_outstandingTexts text=«${_truncate(seg)}»');
      // Two timestamps per segment, because the start-up gap was the one number
      // nobody could explain: the synthesis cost, and the cost of everything
      // after it (buffering, ffmpeg, the player). Logged separately because the
      // difference between them is the part that was invisible.
      _worker!.synthesizeStream(seg,
          sid: _activeSpeakerId, speed: _activeSpeed, id: _replySessionId);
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
    if (_oggQueue.isNotEmpty || _pendingOggCount != 0 || _drainingEngine) return;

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
        DebugLog.log('TTS-LOSS',
            '$_droppedSegments segment(s) generated but never played '
            '(${_droppedMs.round()}ms of audio missing from this reply)');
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
      DebugLog.log('TTS-STALL', '$what did not finish within '
          '${_playStartTimeoutMs}ms: $e');
      return false;
    }
  }

  Future<void> _drainQueue() async {
    if (_drainingEngine) return;
    _drainingEngine = true;

    // Re-read per iteration rather than captured once. A pump is long-lived: it
    // outlives any single reply and serves whichever reply is current, so
    // holding a stop signal from the moment it started meant a later
    // stopStreaming() completed a signal this loop was no longer watching, and
    // the loop could never be woken or stopped.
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

        final idle = _pendingOggCount == 0 &&
            _outstandingTexts == 0 &&
            _finishAsked;

        if (_oggQueue.isEmpty) {
          // Nothing to play; keep waiting unless the reply is fully done.
          if (idle) break;
          await wait(_pollMs);
          continue;
        }

        // Wait for this segment's turn even if a later one is already encoded.
        final seg = _oggQueue.takeNext();
        if (seg == null) {
          // Segments are waiting but the one whose turn it is has not arrived,
          // so there is a gap in the order. Waiting is right while the gap can
          // still be filled. When nothing is in flight, no more text is
          // outstanding and the reply is finished, the gap can never be filled
          // -- and a bare `continue` here spins until the heat death of the
          // universe, which is the other half of the stuck speaker button. Step
          // over the hole and say so.
          if (idle) {
            DebugLog.log('TTS-HOLE',
                'skipped order ${_oggQueue.nextOrder} (never encoded); '
                '${_oggQueue.length} segment(s) still queued');
            _oggQueue.skipPermanentGaps();
            continue;
          }
          await wait(_pollMs);
          continue;
        }
        _noteProgress();
        // Measure the audible pause since the previous segment ended (0/negative
        // when the two-player overlap already started the next sound).
        final gapMs = _gap.segmentStarted();
        if (gapMs > 100) {
          DebugLog.log('TTS-GAP', 'gapMs=$gapMs');
        }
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

        // Target the player that is not currently active, so consecutive
        // segments can overlap (gapless).
        final target = (_activePlayer == _player) ? _playerB! : _player!;
        final previous = _activePlayer;
        // Remember the segment currently on the old player to bill it.
        final prevDur = _activeDurMs;
        final prevCounted = _activeCounted;

        await _bounded(target.stop(), 'stop before play');
        _sentenceCompletedMs = _completedMs;
        _sentenceTotalMs = seg.durationMs;
        // `play()` is awaited with no timeout, and that is a stall of its own: if
        // the audio device disappears or the backend never answers, this await
        // never returns, the pump never loops again, and the reply sits on
        // "playing" for good. Starting a segment is milliseconds of work, so a
        // generous ceiling costs nothing when things are healthy and rescues the
        // reply when they are not.
        if (!await _bounded(target.play(DeviceFileSource(seg.path)),
            'start segment #${seg.order}')) {
          DebugLog.log('TTS-STALL', 'the player never started segment '
              '#${seg.order} (${seg.durationMs}ms); abandoning this reply '
              'rather than leaving it on "playing"');
          _droppedSegments++;
          _droppedMs += seg.durationMs;
          break;
        }
        _activePlayer = target;
        _activeDurMs = seg.durationMs;
        _activeCounted = false;

        if (previous != null) {
          // Let the previous segment play out over the overlap window, then
          // stop it and bill its duration once.
          await wait(_crossfadeMs);
          try {
            await previous.stop();
          } catch (_) {}
          if (!prevCounted) {
            _completedMs += prevDur;
          }
        }

        // Watch the current segment: advance to the next when it's near its end
        // (if one is queued) or bill it once it finishes. `onPlayerComplete`
        // is the reliable "done" signal (getCurrentPosition can stall at 0).
        final completeFut = _activePlayer!.onPlayerComplete.first;
        var billed = false;
        var lastPos = 0;
        void billCurrent() {
          if (!billed && !_activeCounted) {
            _completedMs += _activeDurMs;
            _activeCounted = true;
            billed = true;
          }
        }

        while (true) {
          if (stopSignal != null && stopSignal.isCompleted) break;
          var pos = 0;
          try {
            final p = await _activePlayer!.getCurrentPosition();
            if (p != null) pos = p.inMilliseconds;
          } catch (_) {}
          if (pos > lastPos) {
            lastPos = pos;
            _noteProgress();
          }
          if (pos >= seg.durationMs) {
            billCurrent();
            break;
          }
          if (_oggQueue.isNotEmpty &&
              pos >= seg.durationMs - _crossfadeMs) {
            break; // next is queued and near — overlap start on the other player
          }
          // The CURRENT reply's stop signal, not the one from whenever this pump
          // started -- so stopStreaming() can still interrupt a segment that is
          // already playing.
          final stop = _stopSignal;
          final r = await Future.any<int>([
            completeFut.then((_) => 1),
            Future<void>.delayed(const Duration(milliseconds: _pollMs))
                .then((_) => 2),
            if (stop != null) stop.future.then((_) => 3) else Future.value(0),
          ]);
          if (r == 3) break;
          if (r == 1) {
            billCurrent();
            break;
          }
        }
        if (stopSignal != null && stopSignal.isCompleted) break;
        _gap.segmentEnded();
      }
    } finally {
      _drainingEngine = false;
      _tryCompleteEngine();
    }
  }

  void _flushBuffer({bool trimTail = false}) {
    if (_chunkBuffer.isEmpty || _sampleRate == 0) return;
    var pcm = _assembleChunks(_chunkBuffer, _bufferSamples);
    var sampleCount = _bufferSamples;
    _chunkBuffer.clear();
    _bufferSamples = 0;
    if (trimTail) {
      pcm = _trimTrailingPcm(pcm, _sampleRate);
      sampleCount = pcm.length ~/ 4;
    }
    final durMs = (sampleCount * 1000 / _sampleRate).round();
    if (_batchQueue.isNotEmpty) {
      _batchQueue[0] = (chars: _batchQueue[0].chars, durMs: _batchQueue[0].durMs + durMs);
    }
    final idx = _segIndex++;
    final epoch = _encodeEpoch;
    _encodesInFlight[idx] = epoch;
    // A completion belonging to a superseded reply must touch nothing: not the
    // in-flight set, not the queue, not the cursors. It only has to not lie.
    if (epoch != _encodeEpoch) return;
    _pcmToOgg(pcm, _sampleRate, suffix: '_seg$idx').then((oggPath) {
      _encodesInFlight.remove(idx);
      if (epoch != _encodeEpoch) return;
      if (oggPath == null) {
        // The audio was generated and is now discarded. Silence here is the
        // worst kind of bug: the reply is shorter than it should be and nothing
        // says why. It is now counted and logged, so the next report can be
        // answered from the log instead of guessed at.
        DebugLog.log('TTS-DROP', 'segment $idx (${pcm.length ~/ 4} samples) '
            'discarded — audio generated but never played');
        _droppedSegments++;
        _droppedMs += sampleCount * 1000 / (_sampleRate == 0 ? 1 : _sampleRate);
        // Close the hole. Without this the pump waits for order $idx forever and
        // every segment behind it is stranded -- the reply plays its first part
        // and then never finishes.
        _oggQueue.markUnavailable(idx);
        _drainQueue();
        _tryCompleteEngine();
        return;
      }
      final ready = _ttsClock?.elapsedMilliseconds ?? -1;
      if (!_segPlayableLogged.contains(idx)) {
        _segPlayableLogged.add(idx);
        DebugLog.log('TTS-SEG',
            '#$idx ${pcm.length ~/ 4} samples -> ${durMs}ms playable at '
            '${ready}ms');
      }
      _oggQueue.add(idx, _OggSegment(oggPath, durMs, idx));
      _noteProgress();
      _replaySegmentsCapture.add(oggPath);
      _drainQueue();
      _tryCompleteEngine();
    }).catchError((e) {
      _encodesInFlight.remove(idx);
      DebugLog.log('TTS-OGG', 'segment $idx threw and will NOT be played: $e');
      // A dropped segment leaves a hole in the order, which the pump would
      // otherwise wait on forever. Say so, and let the pump step over it.
      if (epoch != _encodeEpoch) return;
      _droppedSegments++;
      _oggQueue.markUnavailable(idx);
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
    _chunkBuffer.clear();
    _bufferSamples = 0;
    playbackProgress.value = 0;
    _sentenceCompletedMs = 0;
    _sentenceTotalMs = 0;
    // Unblock a _drainQueue await on onPlayerComplete.
    final stopSignal = _stopSignal;
    if (stopSignal != null && !stopSignal.isCompleted) stopSignal.complete();
    await _player?.stop();
    await _playerB?.stop();
    _activePlayer = null;
    _activeDurMs = 0;
    _activeCounted = false;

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
        await Future.any<void>([
          _player!.onPlayerComplete.first,
          done.future,
        ]);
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
    await _playerB?.stop();
    _activePlayer = null;
    _activeDurMs = 0;
    _activeCounted = false;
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
  Future<String?> _pcmToOgg(Uint8List pcm, int sampleRate,
      {String suffix = ''}) async {
    final tempDir = await getTemporaryDirectory();
    final oggPath = p.join(tempDir.path, 'kotoba_stream$suffix.ogg');
    try {
      // f32le, not s16le: the buffer holds the model's own floats and ffmpeg
      // narrows them to int16 itself while encoding. Converting here instead
      // meant a per-sample loop on the interface isolate, which is a freeze for
      // a long reply. Both formats are little-endian on the platforms this runs
      // on, which is also what the previous s16le pipe assumed.
      final process = await Process.start('ffmpeg', [
        '-y',
        '-f', 'f32le',
        '-ar', sampleRate.toString(),
        '-ac', '1',
        '-i', 'pipe:0',
        '-c:a', 'libvorbis',
        '-q:a', '4',
        oggPath,
      ]);
      process.stdin.add(pcm);
      await process.stdin.close();
      final exitCode = await process.exitCode;
      if (exitCode == 0 && File(oggPath).existsSync()) {
        return oggPath;
      }
      // LOUD, because the next line drops this segment's audio entirely and the
      // result is indistinguishable from "the model did not say it".
      DebugLog.log('TTS-OGG', 'ffmpeg failed (exit=$exitCode) for $suffix '
          '(${pcm.length ~/ 4} samples) — this segment will NOT be played');
    } catch (e) {
      DebugLog.log('TTS-OGG', 'error on $suffix: $e '
          '(${pcm.length ~/ 4} samples) — this segment will NOT be played');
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
    final totalSamples = pcm.length ~/ 4; // float32, 4 bytes each
    if (totalSamples <= hopSamples) return pcm;
    final samples = Float32List.sublistView(pcm, 0, totalSamples);

    // Find the last 20ms hop that still contains real audio.
    var lastHot = -1;
    for (var t = totalSamples - hopSamples; t >= 0; t -= hopSamples) {
      var maxAbs = 0.0;
      final end = (t + hopSamples) < totalSamples ? t + hopSamples : totalSamples;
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
        '-y', '-i', wavPath, '-c:a', 'libvorbis', '-q:a', '4', oggPath,
      ]);
      if (result.exitCode == 0 && File(oggPath).existsSync()) {
        debugPrint('[TTS] Converted to OGG: ${File(oggPath).lengthSync()} bytes');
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
    await _playerB?.stop();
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
    _chunkBuffer.clear();
    _bufferSamples = 0;
    await _posSub?.cancel();
    await _durSub?.cancel();
    await _completeSub?.cancel();
    _posSub = null;
    _durSub = null;
    _completeSub = null;
    _recorder?.dispose();
    await _player?.dispose();
    await _playerB?.dispose();
    _player = null;
    _playerB = null;
    await _worker?.stop();
    _worker = null;
    await _stt?.release();
    _stt = null;
    _initialized = false;
  }
}
/// Debug-log helper: keeps a TTS line greppable without flooding the console
/// with a whole reply.
String _truncate(String text, {int max = 200}) =>
    text.length <= max ? text : '${text.substring(0, max)}…';
