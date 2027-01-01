// TextTutor — the first sub app.
//
// Paste a text, walk through it one WHOLE sentence (or a few) at a time, tap any
// word for the main app's lookup popup, ask a tutor about the chunk, and get a
// translate / explain bubble under it. Every chunk keeps its own conversation;
// every media session keeps its own chunks. Nothing here changes Chat mode.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/brain/explain_reply.dart';
import '../../core/brain/llm_client.dart';
import '../../core/brain/tool_harness.dart';
import '../../core/brain/translate_reply.dart';
import '../../core/lang/pair_config.dart';
import '../../core/prompts/prompt_system.dart';
import '../../core/speech/speech_service.dart';
import '../../core/storage/app_paths.dart';
import '../../core/storage/app_storage.dart';
import '../../core/stt/language_pair.dart';
import '../chat/app_toast.dart';
import '../chat/explain_bubble.dart';
import '../chat/lookable_text.dart';
import '../chat/sentence_split.dart';
import '../lookup/dictionary_data.dart';
import '../lookup/google_translation.dart';
import '../lookup/lookup_engine.dart';
import '../lookup/popup_placement.dart';
import '../lookup/word_lookup_popup.dart';
import '../lookup/word_resolver.dart';
import '../srs/deck_page.dart';
import '../srs/srs_store.dart';
import 'text_tutor_chunk.dart';
import 'text_tutor_chunk_reel.dart';
import 'text_tutor_file_import.dart';
import 'text_tutor_local_video.dart';
import 'text_tutor_local_video_player.dart';
import 'text_tutor_lookup.dart';
import 'text_tutor_video_player.dart';
import 'text_tutor_web_import.dart';
import 'text_tutor_web_page_dialog.dart';
import 'text_tutor_youtube.dart';
import 'text_tutor_prompts.dart';
import 'text_tutor_session.dart';
import 'text_tutor_chat.dart';

enum _TextTutorPanel { none, explain, chat }

class TextTutorPage extends StatefulWidget {
  const TextTutorPage({
    super.key,
    this.storageRoot,
    this.paths,
    this.settingsEpoch,
    required this.client,
    required this.speech,
    this.pair,
    this.lookupResolver,
    this.onOverlayOpenChanged,
    this.importPicker,
    this.webFetcher,
    this.youtubeFetcher,
    this.onOpenGlobalSettings,
    this.videoPlayerBuilder,
    this.videoPicker,
    this.subtitlePicker,
    this.videoProber,
    this.cueLoader,
    this.localVideoPlayerBuilder,
  });

  final String? storageRoot;
  final AppPaths? paths;
  final ValueNotifier<int>? settingsEpoch;

  /// The already-booted services from Chat mode. TextTutor deliberately does not
  /// start a second LLM engine or a second TTS worker.
  final LlmClient client;
  final SpeechService speech;

  /// Test seam. In the app the pair is read from config.
  final LanguagePair? pair;

  /// Shared lookup resolver owned by the main app (ChatPage), published
  /// through the shell. When present this is authoritative: a pair's local
  /// dictionary always wins over the online/LLM translation choice, and a
  /// resolver that finishes booting after TextTutor (for example Android's
  /// first dictionary import) replaces any temporary fallback immediately.
  final WordResolver? lookupResolver;

  /// Tells the shell when the sessions overlay or settings popup is open so
  /// the floating Chat | TextTutor switch hides instead of covering it.
  final ValueChanged<bool>? onOverlayOpenChanged;

  /// Test seam for file import. Production uses the OS-native picker; widget
  /// tests inject a canned result instead.
  final TextTutorImportPicker? importPicker;

  /// Test seam for the direct web fetch fallback; tests inject canned text.
  final Future<TextTutorWebImportResult> Function(Uri)? webFetcher;

  /// Test seam for YouTube subtitle import; tests inject canned video data.
  final Future<TextTutorYoutubeVideo> Function(String videoId, String target)?
  youtubeFetcher;

  /// Opens the app-wide settings page supplied by the shell (owned by the
  /// Speak miniapp's booted services). TextTutor-specific switches stay in
  /// this page's own gear menu.
  final Future<void> Function()? onOpenGlobalSettings;

  /// Test seam for the embedded video player; tests inject a placeholder so
  /// they can verify chunk timing/playback triggers without a native WebView.
  final Widget Function(
    String videoId,
    TextTutorChunk chunk,
    int playNonce,
    bool viewMode,
    bool autoPlay,
    ValueChanged<int>? onPositionMs,
  )?
  videoPlayerBuilder;

  /// Test seams for local-video import. Production uses the OS picker, libmpv
  /// track probing and FFmpeg subtitle extraction; tests inject canned values.
  final TextTutorVideoPicker? videoPicker;
  final TextTutorSubtitlePicker? subtitlePicker;
  final TextTutorVideoProber? videoProber;
  final TextTutorCueLoader? cueLoader;

  /// Test seam for the native local-video player.
  final Widget Function(
    TextTutorLocalVideo video,
    TextTutorChunk chunk,
    int playNonce,
    bool viewMode,
    bool autoPlay,
    ValueChanged<int>? onPositionMs,
  )?
  localVideoPlayerBuilder;

  @override
  State<TextTutorPage> createState() => _TextTutorPageState();
}

class _TextTutorPageState extends State<TextTutorPage> {
  late AppStorage _storage;
  late TextTutorStore _textTutorStore;
  LanguagePair _pair = const LanguagePair(target: 'ja', native_: 'en');
  PromptManager? _prompts;
  bool _ready = false;
  String? _status;
  bool _statusIsError = true;
  bool _importing = false;
  bool _onlineTranslations = true;

  /// Bumped by the Replay chunk button; the player starts the active chunk's
  /// range whenever a new chunk opens or this counter changes.
  int _videoPlayNonce = 0;

  /// False until the learner actually interacts with TextTutor. A restored
  /// video session must not start playing on app launch while the app is still
  /// showing the main Speak mode.
  bool _videoAutoPlayAllowed = false;

  /// User hid the video section to focus on the text (video sessions only).
  bool _videoHidden = false;

  /// View mode: watch continuously (no auto pause at chunk ends); the video
  /// position drives the active chunk and auto study tools are suppressed.
  bool _videoViewMode = false;

  /// Tracks in-flight translate/explain/tutor calls so chunk/session switches
  /// cancel them like the main app's undo does — stale results never land in
  /// the wrong chunk.
  final ToolHarness _tools = ToolHarness();

  /// Stable key for the embedded video player so the page can stop it when the
  /// session closes/switches, while reusing the loaded web view between
  /// videos.
  final GlobalKey<TextTutorVideoPlayerState> _videoPlayerKey =
      GlobalKey<TextTutorVideoPlayerState>();
  final GlobalKey<TextTutorLocalVideoPlayerState> _localVideoPlayerKey =
      GlobalKey<TextTutorLocalVideoPlayerState>();

  /// Bumped whenever content changes or a pending lookup is dismissed, so a
  /// late word-lookup result from a previous chunk can never open its popup on
  /// the new chunk.
  int _contentGen = 0;

  List<TextTutorSession> _sessions = [];
  String? _activeId;
  int _chunkIndex = 0;
  final Map<int, TextTutorChat> _tutors = {};

  final TextEditingController _input = TextEditingController();
  final TextEditingController _newText = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  bool _sending = false;
  bool _recording = false;
  final ValueNotifier<bool> _speakAnswersNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _autoTranslateNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _autoExplainNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _hideOtherLanguagesNotifier = ValueNotifier(false);
  bool get _ttsOn => _speakAnswersNotifier.value;
  bool get _autoTranslate => _autoTranslateNotifier.value;
  bool get _autoExplain => _autoExplainNotifier.value;
  bool _showTranslation = true;
  _TextTutorPanel _panel = _TextTutorPanel.none;
  bool _translateLoading = false;
  bool _explainLoading = false;
  bool _sessionsOpen = false;
  bool _settingsMenuOpen = false;
  TextTutorChunkSize _chunkSize = TextTutorChunkSize.small;
  double _mainFontSize = kTextTutorMainFontSizeDefault;
  double _toolFontSize = kTextTutorToolFontSizeDefault;
  int _autoRunGen = 0;

  TextTutorLookup? _lookup;
  SrsStore? _srs;

  /// Shared main-app resolver takes precedence over TextTutor's own fallback
  /// lookup so local dictionaries always win, even while/after Android imports.
  WordResolver? get _resolver => widget.lookupResolver ?? _lookup?.resolver;
  HttpGoogleFetcher? _onlineTranslator;
  LookupResult? _lookupActive;
  Rect? _lookupAnchorGlobal;
  final GlobalKey _popupKey = GlobalKey();
  OverlayEntry? _lookupOverlay;

  TextTutorSession? get _session {
    for (final s in _sessions) {
      if (s.id == _activeId) return s;
    }
    return null;
  }

  List<TextTutorChunk> get _chunks => _session?.chunks ?? const [];

  TextTutorChunk? get _chunk {
    final chunks = _chunks;
    if (_chunkIndex < 0 || _chunkIndex >= chunks.length) return null;
    return chunks[_chunkIndex];
  }

  String get _chunkKey => '$_chunkIndex';

  List<TextTutorTurn> get _turns =>
      _session?.conversations[_chunkKey] ?? const <TextTutorTurn>[];

  /// Explain and tutor chat use the classic single-chunk view so there is room
  /// for the explain bubble / conversation. The reel is the default view; the
  /// Explain and Chat tool buttons toggle these focused panels.
  bool get _isChunkFocusMode => _panel != _TextTutorPanel.none;

  @override
  void initState() {
    super.initState();
    widget.settingsEpoch?.addListener(_onSettingsChanged);
    _boot();
  }

  @override
  void didUpdateWidget(TextTutorPage old) {
    super.didUpdateWidget(old);
    if (widget.settingsEpoch != old.settingsEpoch) {
      old.settingsEpoch?.removeListener(_onSettingsChanged);
      widget.settingsEpoch?.addListener(_onSettingsChanged);
      _onSettingsChanged();
    }
    if (widget.lookupResolver != old.lookupResolver) {
      // The main app finished opening/importing the pair's dictionary (or
      // switched pair / lookup backend): drop any popup resolved by the old
      // resolver; the rebuild below hands the new resolver to LookableText.
      _dismissLookup(notify: false);
    }
  }

  void _onSettingsChanged() {
    if (mounted) _boot();
  }

  Future<void> _boot() async {
    try {
      final root = widget.storageRoot ?? await AppStorage.systemDefaultRoot();
      _storage = AppStorage(root);
      try {
        Directory(root).createSync(recursive: true);
      } catch (_) {}
      Map<String, dynamic>? cfg;
      try {
        final raw = _storage.configFile().readAsStringSync();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) cfg = decoded;
      } catch (_) {}
      final pair = widget.pair ?? configuredPair(cfg);
      _onlineTranslations = cfg?[kConfigOnlineTranslations] != false;
      _speakAnswersNotifier.value = cfg?[kConfigTextTutorSpeakAnswers] == true;
      _autoTranslateNotifier.value =
          cfg?[kConfigTextTutorAutoTranslate] == true;
      _autoExplainNotifier.value = cfg?[kConfigTextTutorAutoExplain] == true;
      _hideOtherLanguagesNotifier.value =
          cfg?[kConfigTextTutorHideOtherLanguages] == true;
      _chunkSize = TextTutorChunkSize.fromId(
        cfg?[kConfigTextTutorChunkSize] as String?,
      );
      _mainFontSize = _readFontSize(
        cfg?[kConfigTextTutorMainFontSize],
        kTextTutorMainFontSizeDefault,
        kTextTutorMainFontSizeMin,
        kTextTutorMainFontSizeMax,
      );
      _toolFontSize = _readFontSize(
        cfg?[kConfigTextTutorToolFontSize],
        kTextTutorToolFontSizeDefault,
        kTextTutorToolFontSizeMin,
        kTextTutorToolFontSizeMax,
      );
      if (!mounted) return;
      setState(() => _pair = pair);

      _prompts = PromptManager(_storage.path);
      await _prompts!.load();
      _tutors.clear();
      _textTutorStore = TextTutorStore(_storage.path);
      _sessions = await _textTutorStore.load();
      if (_hideOtherLanguagesNotifier.value &&
          pair.target.toLowerCase() == 'ja') {
        _sessions = [
          for (final session in _sessions)
            if (session.video != null &&
                !_sameCues(
                  session.video!.cues,
                  session.video!.withFilteredCues(true).cues,
                ))
              _textTutorStore.createVideo(
                session.video!.withFilteredCues(true),
                chunkSize: session.chunkSize,
                subtitleOffsetMs: session.subtitleOffsetMs,
              )
            else
              session,
        ];
      }
      if (_sessions.isNotEmpty) {
        _activeId = _sessions.first.id;
        _chunkIndex = _resumeChunkIndex(_sessions.first);
      }
      _lookup = TextTutorLookup(
        storageRoot: _storage.path,
        client: widget.client,
        pair: pair,
        promptManager: _prompts,
        wordLookupSource: wordLookupSourceFromConfig(
          cfg?[kConfigWordLookupSource],
        ),
      );
      await _lookup!.boot();
      // The deck is shared with the main app so "Add to deck" in TextTutor's
      // lookup popup lands in the same deck the Cards page shows.
      try {
        _srs = SrsStore.open('${_storage.path}/srs.db');
      } catch (_) {
        _srs = null;
      }
      // Speech is owned and initialised by ChatPage (always mounted inside the
      // shell), which handed us the same instance. TextTutor never blocks on a
      // second init: a tap that arrives before boot just surfaces the error.
      if (!mounted) return;
      setState(() => _ready = true);
      if (_autoTranslate || _autoExplain) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _autoRunForCurrentChunk();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'TextTutor could not start: $e');
    }
  }

  static double _readFontSize(
    Object? raw,
    double fallback,
    double min,
    double max,
  ) {
    final value = raw is num
        ? raw.toDouble()
        : raw is String
        ? double.tryParse(raw)
        : null;
    if (value == null || !value.isFinite) return fallback;
    return value.clamp(min, max);
  }

  void _notifyOverlayChanged() {
    widget.onOverlayOpenChanged?.call(_sessionsOpen || _settingsMenuOpen);
  }

  void _setSessionsOpen(bool open) {
    if (_sessionsOpen == open) return;
    setState(() => _sessionsOpen = open);
    _notifyOverlayChanged();
  }

  /// Merges TextTutor's own settings into config.json without touching any
  /// main-app key.
  void _persistConfig() {
    try {
      final file = _storage.configFile();
      Map<String, dynamic> cfg = {};
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map<String, dynamic>) cfg = decoded;
      } catch (_) {}
      cfg[kConfigTextTutorSpeakAnswers] = _ttsOn;
      cfg[kConfigTextTutorAutoTranslate] = _autoTranslate;
      cfg[kConfigTextTutorAutoExplain] = _autoExplain;
      cfg[kConfigTextTutorHideOtherLanguages] =
          _hideOtherLanguagesNotifier.value;
      cfg[kConfigTextTutorChunkSize] = _chunkSize.id;
      cfg[kConfigTextTutorMainFontSize] = _mainFontSize;
      cfg[kConfigTextTutorToolFontSize] = _toolFontSize;
      final scratch = File('${file.path}.tmp');
      scratch.writeAsStringSync(jsonEncode(cfg), flush: true);
      if (file.existsSync()) file.deleteSync();
      scratch.renameSync(file.path);
    } catch (_) {}
  }

  void _applySettings(bool speak, bool autoTranslate, bool autoExplain) {
    final turnedOn =
        (autoTranslate && !_autoTranslate) || (autoExplain && !_autoExplain);
    _autoRunGen++;
    _speakAnswersNotifier.value = speak;
    _autoTranslateNotifier.value = autoTranslate;
    _autoExplainNotifier.value = autoExplain;
    setState(() {});
    _persistConfig();
    if (turnedOn) _autoRunForCurrentChunk();
  }

  void _setHideOtherLanguages(bool value) {
    if (_hideOtherLanguagesNotifier.value == value) return;
    _hideOtherLanguagesNotifier.value = value;
    _persistConfig();
    _regenerateYoutubeSessionsForSubtitleFilter();
  }

  /// Rebuilds YouTube sessions after the hide-other-languages toggle changes.
  /// Each session is regenerated from its saved raw cues (new chunk ids and no
  /// stale translations/chat), and the full cues return when toggling off.
  void _regenerateYoutubeSessionsForSubtitleFilter() {
    final apply = _hideOtherLanguagesNotifier.value &&
        _pair.target.toLowerCase() == 'ja';
    final activeId = _activeId;
    final replacements = <String, TextTutorSession>{};
    final next = <TextTutorSession>[];
    var anyChanged = false;
    for (final session in _sessions) {
      final video = session.video;
      if (video == null) {
        next.add(session);
        continue;
      }
      final filtered = video.withFilteredCues(apply);
      if (_sameCues(video.cues, filtered.cues)) {
        next.add(session);
        continue;
      }
      final replacement = _textTutorStore.createVideo(
        filtered,
        chunkSize: session.chunkSize,
        subtitleOffsetMs: session.subtitleOffsetMs,
      );
      replacements[session.id] = replacement;
      next.add(replacement);
      anyChanged = true;
    }
    if (!anyChanged) return;
    if (replacements.isNotEmpty) {
      _dismissLookup();
      _stopVideoPlayback();
      _abortPendingWork();
    }
    setState(() {
      _sessions = next;
      if (activeId != null && replacements.containsKey(activeId)) {
        _activeId = replacements[activeId]!.id;
        _chunkIndex = 0;
        _tutors.clear();
        _showTranslation = true;
        _panel = _TextTutorPanel.none;
        _status = null;
        _statusIsError = true;
        _sessionsOpen = false;
        _videoHidden = false;
        _videoViewMode = false;
        _videoPlayNonce++;
      }
    });
    _notifyOverlayChanged();
    unawaited(_persist());
    _autoRunForCurrentChunk();
  }

  static bool _sameCues(
    List<TextTutorCue> a,
    List<TextTutorCue> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].text != b[i].text ||
          a[i].startMs != b[i].startMs ||
          a[i].endMs != b[i].endMs) {
        return false;
      }
    }
    return true;
  }

  void _setNewSessionChunkSize(TextTutorChunkSize size) {
    setState(() => _chunkSize = size);
    _persistConfig();
  }

  void _setFontSizes({required double main, required double tool}) {
    final nextMain = main.clamp(
      kTextTutorMainFontSizeMin,
      kTextTutorMainFontSizeMax,
    );
    final nextTool = tool.clamp(
      kTextTutorToolFontSizeMin,
      kTextTutorToolFontSizeMax,
    );
    if (nextMain == _mainFontSize && nextTool == _toolFontSize) return;
    setState(() {
      _mainFontSize = nextMain;
      _toolFontSize = nextTool;
    });
    _persistConfig();
  }

  /// Shifts this video session's subtitle timings by [offsetMs] and saves it on
  /// the session so the adjustment stays when the session is reopened.
  void _setSubtitleOffset(int offsetMs) {
    final session = _session;
    if (session == null || !session.hasMedia) return;
    final clamped = offsetMs.clamp(-5000, 5000);
    if (clamped == session.subtitleOffsetMs) return;
    final updated = session.copyWithSubtitleOffset(clamped);
    final i = _sessions.indexWhere((s) => s.id == updated.id);
    if (i >= 0) _sessions[i] = updated;
    setState(() {});
    unawaited(_persist());
  }

  /// Asks for confirmation, then replaces this session with a fresh one built
  /// from the same text at the new chunk size — old chunk-keyed translations,
  /// explanations and messages are intentionally discarded.
  Future<void> _openChunkSizeDialog() async {
    final session = _session;
    if (session == null) return;
    var selected = session.chunkSize;
    final chosen = await showDialog<TextTutorChunkSize>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Change chunk size'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Changing the chunk size regenerates the chunks and deletes '
                  'all translations, explanations and chat messages in this '
                  'session. A new session with the same text will be created.',
                  key: const ValueKey('text-tutor-chunk-size-warning'),
                ),
                const SizedBox(height: 14),
                _ChunkSizeSelector(
                  selected: selected,
                  onChanged: (s) => setDialogState(() => selected = s),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('text-tutor-chunk-size-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('text-tutor-chunk-size-apply'),
              onPressed: () => Navigator.of(dialogContext).pop(selected),
              child: const Text('Regenerate chunks'),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    _recreateSessionWithChunkSize(chosen);
  }

  void _recreateSessionWithChunkSize(TextTutorChunkSize size) {
    _allowVideoAutoPlay();
    final old = _session;
    if (old == null) return;
    _dismissLookup();
    _stopVideoPlayback();
    _abortPendingWork();
    _chunkSize = size;
    final replacement = old.video != null
        ? _textTutorStore.createVideo(
            old.video!,
            chunkSize: size,
            subtitleOffsetMs: old.subtitleOffsetMs,
          )
        : old.localVideo != null
        ? _textTutorStore.createLocalVideo(
            old.localVideo!,
            chunkSize: size,
            subtitleOffsetMs: old.subtitleOffsetMs,
          )
        : _textTutorStore.create(
            old.text,
            chunkSize: size,
            subtitleOffsetMs: old.subtitleOffsetMs,
          );
    setState(() {
      final idx = _sessions.indexWhere((s) => s.id == old.id);
      if (idx >= 0) {
        _sessions[idx] = replacement;
      } else {
        _sessions.insert(0, replacement);
      }
      _activeId = replacement.id;
      _chunkIndex = 0;
      _tutors.clear();
      _showTranslation = true;
      _panel = _TextTutorPanel.none;
      _status = null;
      _sessionsOpen = false;
      _videoHidden = false;
      _videoViewMode = false;
      if (old.hasMedia) _videoPlayNonce++;
    });
    _notifyOverlayChanged();
    _persistConfig();
    _persist();
    _autoRunForCurrentChunk();
  }

  /// Interrupts pending translate/explain/tutor work (chunk or session switch).
  /// Cancels network requests where possible and invalidates any late result
  /// so it can never be applied to the chunk now on screen.
  void _allowVideoAutoPlay() => _videoAutoPlayAllowed = true;

  void _stopVideoPlayback() {
    _videoPlayerKey.currentState?.stopPlayback();
    _localVideoPlayerKey.currentState?.stopPlayback();
  }

  void _abortPendingWork() {
    _tools.cancelAll();
    _contentGen++;
    _autoRunGen++;
    if (_translateLoading || _explainLoading || _sending) {
      _translateLoading = false;
      _explainLoading = false;
      _sending = false;
      if (mounted) setState(() {});
    }
  }

  /// Runs auto translate and/or auto explain for the chunk currently open, as
  /// if the learner tapped the buttons: auto translate first, then auto explain
  /// (or auto explain alone when auto translate is off).
  Future<void> _autoRunForCurrentChunk() async {
    // View mode temporarily suppresses all automatic study actions; the
    // settings themselves stay untouched.
    if (_videoViewMode) return;
    final gen = ++_autoRunGen;
    final session = _session;
    final chunk = _chunk;
    if (session == null || chunk == null) return;
    final sid = session.id;
    final key = _chunkKey;
    bool alive() =>
        mounted &&
        gen == _autoRunGen &&
        _session?.id == sid &&
        _chunkKey == key;

    if (_autoTranslate) {
      if (session.translations.containsKey(key)) {
        if (alive() && !_showTranslation) {
          setState(() => _showTranslation = true);
        }
      } else {
        await _toggleTranslate();
      }
    }
    if (!alive() || _videoViewMode) return;
    // Explanation runs when auto-explain is on or while the Explain panel is
    // open (navigating chunks inside explain mode explains the new chunk too).
    if (_autoExplain || _panel == _TextTutorPanel.explain) {
      if (session.explanations.containsKey(key)) {
        if (alive() &&
            _autoExplain &&
            _panel == _TextTutorPanel.none) {
          setState(() => _panel = _TextTutorPanel.explain);
        }
      } else {
        if (alive() &&
            _autoExplain &&
            _panel == _TextTutorPanel.none) {
          setState(() => _panel = _TextTutorPanel.explain);
        }
        if (alive()) await _fetchExplanation();
      }
    }
  }

  Future<void> _persist() async {
    try {
      await _textTutorStore.save(_sessions);
    } catch (e) {
      if (mounted) setState(() => _status = 'Could not save: $e');
    }
  }

  int _resumeChunkIndex(TextTutorSession? session) {
    if (session == null) return 0;
    final count = session.chunks.length;
    if (count == 0) return 0;
    return session.lastChunk.clamp(0, count - 1);
  }

  /// Stores the currently visible chunk on the active session so reopening the
  /// session (even after restarting the app) lands on the same chunk.
  void _rememberCurrentChunk() {
    final session = _session;
    if (session == null || session.lastChunk == _chunkIndex) return;
    final updated = session.copyWithLastChunk(_chunkIndex);
    final i = _sessions.indexWhere((s) => s.id == updated.id);
    if (i >= 0) _sessions[i] = updated;
    unawaited(_persist());
  }

  String _promptFor(PromptId id) {
    final m = _prompts;
    if (m == null) return PromptRegistry.prompts[id]!.defaultText;
    return m.compose(id, pair: _pair);
  }

  TextTutorChat _tutorFor(int index) {
    final existing = _tutors[index];
    if (existing != null) return existing;
    final tutor = TextTutorChat(
      widget.client,
      nativeLanguage: LanguagePair.nameOf(_pair.native_),
      targetLanguage: LanguagePair.nameOf(_pair.target),
      targetCode: _pair.target,
      systemPrompt: _promptFor(PromptId.textTutorChat),
    );
    final saved = _session?.conversations['$index'];
    final chunks = _chunks;
    if (saved != null && saved.isNotEmpty && index < chunks.length) {
      tutor.restoreContext(saved, chunk: chunks[index].text);
    }
    _tutors[index] = tutor;
    return tutor;
  }

  // ---------------------------------------------------------- media sessions

  /// Opens a blank paste screen. Existing sessions stay in the left panel and
  /// can be reopened with one tap.
  void _newSession() {
    _dismissLookup();
    _stopVideoPlayback();
    _abortPendingWork();
    setState(() {
      _activeId = null;
      _videoHidden = false;
      _videoViewMode = false;
      _chunkIndex = 0;
      _tutors.clear();
      _newText.clear();
      _showTranslation = true;
      _panel = _TextTutorPanel.none;
      _status = null;
      _statusIsError = true;
      _sessionsOpen = false;
    });
    _notifyOverlayChanged();
  }

  Future<void> _createSession() async {
    _allowVideoAutoPlay();
    final text = _newText.text.trim();
    if (text.isEmpty) return;
    final session = _textTutorStore.create(text, chunkSize: _chunkSize);
    _stopVideoPlayback();
    _abortPendingWork();
    setState(() {
      _sessions.insert(0, session);
      _activeId = session.id;
      _chunkIndex = 0;
      _tutors.clear();
      _newText.clear();
      _showTranslation = true;
      _panel = _TextTutorPanel.none;
      _status = null;
      _statusIsError = true;
      _sessionsOpen = false;
      _videoHidden = false;
      _videoViewMode = false;
    });
    _notifyOverlayChanged();
    await _persist();
    _autoRunForCurrentChunk();
  }

  /// Imported text always lands in the paste dialog: the user reviews/edits it
  /// and presses Start learning, exactly as for pasted text.
  Future<void> _applyImportedText(String text, String label) async {
    _allowVideoAutoPlay();
    final clean = TextTutorFileImport.normalise(text);
    if (clean.isEmpty) {
      throw const TextTutorImportException(
        TextTutorImportFailure.emptyDocument,
      );
    }
    if (!mounted) return;
    setState(() {
      _newText.text = clean;
      _importing = false;
      _statusIsError = false;
      _status = 'Imported $label — review, then start learning.';
    });
    await _openPasteDialog();
  }

  /// The editable text window used by "Paste text" and by file/web imports:
  /// type or edit the text, then Start learning creates the session.
  Future<void> _openPasteDialog() async {
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    final start = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paste text'),
        content: SizedBox(
          width: 480,
          child: TextField(
            key: const ValueKey('text-tutor-new-text'),
            controller: _newText,
            autofocus: true,
            minLines: 6,
            maxLines: 12,
            decoration: const InputDecoration(
              hintText: 'Paste your text here…',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('text-tutor-paste-cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('text-tutor-start-session'),
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: cs.primary),
            child: const Text('Start learning'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (start == true) {
      await _createSession();
    } else {
      setState(() => _status = null);
    }
  }

  /// Import a local video file. Embedded audio/subtitle tracks are listed for
  /// the learner to pick from (a single track is preselected); an external
  /// subtitle file can always be chosen instead and becomes the chunk source.
  Future<void> _importLocalVideo() async {
    _allowVideoAutoPlay();
    if (_importing) return;
    setState(() {
      _importing = true;
      _status = null;
      _statusIsError = true;
    });
    try {
      final picker = widget.videoPicker ?? TextTutorLocalVideoService.pickVideo;
      final picked = await picker();
      if (picked == null) {
        if (mounted) setState(() => _importing = false);
        return;
      }
      if (!mounted) return;
      final prober = widget.videoProber ?? TextTutorLocalVideoService.probe;
      final tracks = await prober(picked.path);
      if (!mounted) return;
      setState(() => _importing = false);
      final video = await _showLocalVideoDialog(picked, tracks);
      if (video == null || !mounted) return;
      final session = _textTutorStore.createLocalVideo(
        video,
        chunkSize: _chunkSize,
      );
      _stopVideoPlayback();
      _abortPendingWork();
      setState(() {
        _sessions.insert(0, session);
        _activeId = session.id;
        _chunkIndex = 0;
        _tutors.clear();
        _newText.clear();
        _showTranslation = true;
        _panel = _TextTutorPanel.none;
        _status = null;
        _statusIsError = true;
        _importing = false;
        _sessionsOpen = false;
        _videoHidden = false;
        _videoViewMode = false;
      });
      _notifyOverlayChanged();
      await _persist();
      _autoRunForCurrentChunk();
    } on TextTutorLocalVideoException catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _statusIsError = true;
        _status = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _statusIsError = true;
        _status = 'Could not import this video. Check the file and try again.';
      });
    }
  }

  Future<TextTutorLocalVideo?> _showLocalVideoDialog(
    TextTutorPickedFile picked,
    TextTutorMediaTracks tracks,
  ) async {
    var selectedAudio = tracks.audio.isEmpty ? -1 : 0;
    var selectedSubtitle = tracks.subtitle.isEmpty ? -1 : 0;
    TextTutorPickedFile? external;
    List<TextTutorCue> cues = const [];
    String? error;
    var busy = false;
    var started = false;
    var dialogOpen = true;
    StateSetter? update;
    final workDir = _textTutorStore.file.parent.path;

    Future<void> loadCues() async {
      if (!dialogOpen) return;
      update?.call(() {
        busy = true;
        error = null;
      });
      try {
        final loader = widget.cueLoader ?? TextTutorLocalVideoService.loadCues;
        final loaded = await loader(
          picked.path,
          selectedSubtitle,
          external?.path ?? '',
          workDir,
        );
        update?.call(() {
          cues = loaded;
          busy = false;
        });
      } on TextTutorLocalVideoException catch (e) {
        update?.call(() {
          cues = const [];
          busy = false;
          error = e.message;
        });
      } catch (e) {
        update?.call(() {
          cues = const [];
          busy = false;
          error =
              'Could not read subtitles from this file. '
              'Try a different subtitle file.';
        });
      }
    }

    Future<void> chooseSubtitle() async {
      try {
        final picker =
            widget.subtitlePicker ?? TextTutorLocalVideoService.pickSubtitle;
        final file = await picker();
        if (file == null) return;
        update?.call(() {
          external = file;
          selectedSubtitle = -1;
          cues = const [];
        });
        await loadCues();
      } catch (e) {
        update?.call(() {
          error = e is TextTutorLocalVideoException
              ? e.message
              : 'Could not read that subtitle file. Try a different file.';
        });
      }
    }

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            update = setDialogState;
            if (!started) {
              started = true;
              WidgetsBinding.instance.addPostFrameCallback((_) => loadCues());
            }
            final cs = Theme.of(ctx).colorScheme;
            return AlertDialog(
              title: const Text('Video subtitles & audio'),
              content: SizedBox(
                width: 460,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        picked.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Embedded subtitles',
                        style: Theme.of(ctx).textTheme.titleSmall,
                      ),
                      if (tracks.subtitle.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            'No embedded subtitle tracks found. '
                            'Choose a subtitle file below.',
                            style: TextStyle(fontSize: 12),
                          ),
                        )
                      else
                        for (final track in tracks.subtitle)
                          RadioListTile<int>(
                            key: ValueKey(
                              'text-tutor-subtitle-track-${track.index}',
                            ),
                            dense: true,
                            title: Text(
                              track.label,
                              style: const TextStyle(fontSize: 13),
                            ),
                            value: track.index,
                            groupValue: selectedSubtitle,
                            onChanged: busy
                                ? null
                                : (value) {
                                    setDialogState(() {
                                      selectedSubtitle = value ?? -1;
                                      external = null;
                                      cues = const [];
                                    });
                                    loadCues();
                                  },
                          ),
                      const Divider(height: 16),
                      Text(
                        'Audio tracks',
                        style: Theme.of(ctx).textTheme.titleSmall,
                      ),
                      if (tracks.audio.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            'No audio tracks found.',
                            style: TextStyle(fontSize: 12),
                          ),
                        )
                      else
                        for (final track in tracks.audio)
                          RadioListTile<int>(
                            key: ValueKey(
                              'text-tutor-audio-track-${track.index}',
                            ),
                            dense: true,
                            title: Text(
                              track.label,
                              style: const TextStyle(fontSize: 13),
                            ),
                            value: track.index,
                            groupValue: selectedAudio,
                            onChanged: (value) => setDialogState(
                              () => selectedAudio = value ?? -1,
                            ),
                          ),
                      const Divider(height: 16),
                      OutlinedButton.icon(
                        key: const ValueKey('text-tutor-pick-subtitle'),
                        onPressed: busy ? null : chooseSubtitle,
                        icon: const Icon(Icons.closed_caption_outlined),
                        label: const Text('Choose subtitle file…'),
                      ),
                      if (external != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Using ${external!.name}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      if (busy)
                        const Padding(
                          padding: EdgeInsets.only(top: 10),
                          child: LinearProgressIndicator(),
                        ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            error!,
                            style: TextStyle(fontSize: 11, color: cs.error),
                          ),
                        )
                      else if (cues.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            '${cues.length} subtitle lines ready',
                            style: TextStyle(fontSize: 11, color: cs.primary),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  key: const ValueKey('text-tutor-local-start'),
                  onPressed: cues.isEmpty || busy
                      ? null
                      : () => Navigator.of(ctx).pop(true),
                  child: const Text('Start learning'),
                ),
              ],
            );
          },
        );
      },
    );
    dialogOpen = false;
    if (confirmed != true) return null;
    return TextTutorLocalVideo(
      filePath: picked.path,
      title: picked.name,
      cues: cues,
      audioTracks: tracks.audio,
      subtitleTracks: tracks.subtitle,
      selectedAudioIndex: selectedAudio < 0 ? 0 : selectedAudio,
      selectedSubtitleIndex: selectedSubtitle,
      subtitleFilePath: external?.path,
      subtitleFileLabel: external?.name,
    );
  }

  Future<void> _importFile() async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _status = null;
    });
    try {
      final picker = widget.importPicker ?? TextTutorFileImport.pick;
      final result = await picker();
      if (result == null) {
        if (mounted) setState(() => _importing = false);
        return;
      }
      if (!mounted) return;
      await _applyImportedText(result.text, result.name);
    } on TextTutorImportException catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _statusIsError = true;
        _status = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _statusIsError = true;
        _status = 'Import failed: $e';
      });
    }
  }

  /// Ask for a URL, then read the page in a real web view with reader mode.
  /// Linux has no stable WebView package, so it uses the pure-Dart article
  /// extractor directly; the web dialog also offers that as a fallback.
  Future<void> _importLink() async {
    final address = TextEditingController();
    String? inputError;
    final url = await showDialog<Uri>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Import from a web page'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: address,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'https://example.com/article',
                  labelText: 'Page address',
                  border: OutlineInputBorder(),
                ),
              ),
              if (inputError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    inputError!,
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  Navigator.of(ctx)
                      .pop(TextTutorWebImport.parseUrl(address.text));
                } on TextTutorWebImportException catch (e) {
                  setDialogState(() => inputError = e.message);
                }
              },
              child: const Text('Load'),
            ),
          ],
        ),
      ),
    );
    if (url == null || !mounted) return;

    final directFetcher = widget.webFetcher;
    if (directFetcher != null) {
      // Test seam (pure-Dart fetch without opening a real web view).
      setState(() {
        _importing = true;
        _status = null;
      });
      try {
        final result = await directFetcher(url);
        if (!mounted) return;
        await _applyImportedText(result.text, 'web page');
      } on TextTutorWebImportException catch (e) {
        if (!mounted) return;
        setState(() {
          _importing = false;
          _statusIsError = true;
          _status = e.message;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _importing = false;
          _statusIsError = true;
          _status = 'Import failed: $e';
        });
      }
      return;
    }

    TextTutorWebImportResult? imported;
    await showDialog<void>(
      context: context,
      builder: (_) => TextTutorWebPageDialog(
        url: url,
        targetLanguage: _pair.target,
        onResult: (result) => imported = result,
      ),
    );
    if (!mounted || imported == null) return;
    await _applyImportedText(imported!.text, 'web page');
  }

  /// Ask for a YouTube link, fetch its timed subtitles and open a video
  /// session. The embedded player lives at the top of the session and plays
  /// each chunk's time range automatically or via the Replay chunk button.
  Future<void> _importYoutube() async {
    _allowVideoAutoPlay();
    final address = TextEditingController();
    String? inputError;
    final videoId = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Import YouTube video'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: address,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'https://www.youtube.com/watch?v=…',
                  labelText: 'YouTube link',
                  border: OutlineInputBorder(),
                ),
              ),
              if (inputError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    inputError!,
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final id = TextTutorYoutube.parseVideoId(address.text);
                if (id == null) {
                  setDialogState(
                    () => inputError = 'Enter a YouTube link like https://www.youtube.com/watch?v=…',
                  );
                  return;
                }
                Navigator.of(ctx).pop(id);
              },
              child: const Text('Load'),
            ),
          ],
        ),
      ),
    );
    if (videoId == null || !mounted) return;

    setState(() {
      _importing = true;
      _status = 'Fetching YouTube subtitles…';
      _statusIsError = false;
    });
    try {
      final fetcher =
          widget.youtubeFetcher ??
          (String id, String target) =>
              TextTutorYoutube.fetch(id, targetLanguage: target);
      final fetched = await fetcher(videoId, _pair.target);
      if (!mounted) return;
      final video = fetched.withFilteredCues(
        _hideOtherLanguagesNotifier.value &&
            _pair.target.toLowerCase() == 'ja',
      );
      final session = _textTutorStore.createVideo(video, chunkSize: _chunkSize);
      _stopVideoPlayback();
      _abortPendingWork();
      setState(() {
        _sessions.insert(0, session);
        _activeId = session.id;
        _chunkIndex = 0;
        _tutors.clear();
        _newText.clear();
        _showTranslation = true;
        _panel = _TextTutorPanel.none;
        _status = null;
        _statusIsError = true;
        _importing = false;
        _sessionsOpen = false;
        _videoHidden = false;
        _videoViewMode = false;
      });
      _notifyOverlayChanged();
      await _persist();
      _autoRunForCurrentChunk();
    } on TextTutorYoutubeException catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _statusIsError = true;
        _status = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _statusIsError = true;
        _status = 'Could not import YouTube video: $e';
      });
    }
  }

  void _selectSession(String id) {
    _allowVideoAutoPlay();
    if (_activeId == id) return;
    _dismissLookup();
    _stopVideoPlayback();
    _abortPendingWork();
    final targetHasMedia = _sessions.any((s) => s.id == id && s.hasMedia);
    final targetIdx = _sessions.indexWhere((s) => s.id == id);
    final target = targetIdx >= 0 ? _sessions[targetIdx] : null;
    setState(() {
      _activeId = id;
      _chunkIndex = _resumeChunkIndex(target);
      _tutors.clear();
      _showTranslation = true;
      _panel = _TextTutorPanel.none;
      _sessionsOpen = false;
      _videoHidden = false;
      _videoViewMode = false;
      if (targetHasMedia) _videoPlayNonce++;
    });
    _notifyOverlayChanged();
    _autoRunForCurrentChunk();
  }

  Future<void> _deleteSession(String id) async {
    final deletingActive = id == _activeId;
    final hadMedia = _session?.hasMedia ?? false;
    if (deletingActive) {
      _dismissLookup();
      _stopVideoPlayback();
      _abortPendingWork();
    }
    setState(() {
      _sessions.removeWhere((s) => s.id == id);
      if (deletingActive) {
        // Closing the active session goes to the New session page. Other
        // sessions stay in the list, inactive; nothing keeps playing behind.
        _activeId = null;
        _chunkIndex = 0;
        _tutors.clear();
        _showTranslation = true;
        _panel = _TextTutorPanel.none;
        _status = null;
        _statusIsError = true;
        _sessionsOpen = false;
        _videoHidden = false;
        _videoViewMode = false;
        if (hadMedia) _videoPlayNonce++;
      }
    });
    if (deletingActive) _notifyOverlayChanged();
    await _persist();
    if (!deletingActive) _autoRunForCurrentChunk();
  }

  void _goChunk(int delta) {
    final chunks = _chunks;
    if (chunks.isEmpty) return;
    _selectChunk((_chunkIndex + delta).clamp(0, chunks.length - 1));
  }

  /// Selects a chunk from an arrow, a tap on the reel, or a reel scroll
  /// settling. All entry points share the same state transition.
  void _selectChunk(int next, {bool triggerVideoPlayback = true}) {
    _allowVideoAutoPlay();
    final chunks = _chunks;
    if (chunks.isEmpty) return;
    final target = next.clamp(0, chunks.length - 1);
    if (target == _chunkIndex) return;
    _dismissLookup();
    _abortPendingWork();
    setState(() {
      _chunkIndex = target;
      _showTranslation = true;
      // Keep the open Explain/Chat panel across chunk navigation.
      // In view mode the video drives chunk changes, so a manual arrow click /
      // reel selection must explicitly request playback; normal mode auto-seeks
      // on chunk change already.
      if (triggerVideoPlayback &&
          (_session?.hasMedia ?? false) &&
          _videoViewMode) {
        _videoPlayNonce++;
      }
    });
    _rememberCurrentChunk();
    _autoRunForCurrentChunk();
  }

  void _toggleVideoViewMode() {
    _allowVideoAutoPlay();
    setState(() {
      _videoViewMode = !_videoViewMode;
      if (_videoViewMode) _autoRunGen++;
    });
  }

  /// View mode: follow the video head — if the learner seeks/plays into
  /// another chunk's time range, switch the visible chunk there.
  void _onVideoPositionMs(int timeMs) {
    if (!_videoViewMode) return;
    final session = _session;
    if (session?.hasMedia != true) return;
    final chunks = _chunks;
    if (chunks.isEmpty) return;
    final target = chunkIndexForVideoTime(chunks, timeMs);
    if (target == _chunkIndex) return;
    // The video already moved; don't ask it to seek again from the selection.
    _selectChunk(target, triggerVideoPlayback: false);
  }

  void _replayVideoChunk() {
    _allowVideoAutoPlay();
    final chunk = _chunk;
    if (chunk == null || !chunk.isTimed) return;
    setState(() => _videoPlayNonce++);
  }

  // ------------------------------------------------------------------- tools

  Future<void> _speak(String text, {String? lang}) async {
    if (text.trim().isEmpty) return;
    try {
      await widget.speech.stopPlayback();
      await widget.speech.speak(text, lang: lang);
    } catch (e) {
      if (mounted) setState(() => _status = 'Could not speak: $e');
    }
  }

  /// Tutor replies mix native explanation with target-language examples. They
  /// go through the SAME streamed, per-segment language-detecting TTS pipeline
  /// as the main app's LLM-A replies — never a single forced language.
  Future<void> _speakReply(String text) async {
    if (text.trim().isEmpty) return;
    try {
      await widget.speech.stopPlayback();
      await widget.speech.speakStreamed(text);
    } catch (e) {
      if (mounted) setState(() => _status = 'Could not speak: $e');
    }
  }

  /// Reads the SAME config key the main app uses for its Translate button:
  /// `onlineTranslations` true = Google API, false = LLM. Read live on every
  /// translation so toggling it in the main app's settings affects TextTutor
  /// immediately (TextTutor boots at app start, before that toggle may change).
  bool _onlineTranslationsNow() {
    try {
      final decoded = jsonDecode(_storage.configFile().readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        return decoded[kConfigOnlineTranslations] != false;
      }
    } catch (_) {}
    return _onlineTranslations;
  }

  Future<void> _toggleTranslate() async {
    final session = _session;
    final chunk = _chunk;
    if (session == null || chunk == null || _translateLoading) return;
    final key = _chunkKey;
    if (session.translations.containsKey(key)) {
      setState(() => _showTranslation = !_showTranslation);
      return;
    }
    final sid = session.id;
    final gen = _tools.generation;
    final token = _tools.start();
    bool current() =>
        mounted &&
        _tools.generation == gen &&
        !token.isCancelled &&
        _session?.id == sid &&
        _chunkKey == key;
    setState(() => _translateLoading = true);
    String? out;
    try {
      if (_onlineTranslationsNow()) {
        final translator = _onlineTranslator ??= HttpGoogleFetcher();
        final result = await translator.fetch(
          chunk.text,
          '${_pair.target}|${_pair.native_}',
        );
        if (!current()) return;
        out = result.primary.trim();
      } else {
        out = await translateToEnglish(
          client: widget.client,
          message: chunk.text,
          systemPrompt: _promptFor(PromptId.textTutorTranslate),
          targetLang: _pair.target,
          nativeLang: _pair.native_,
          cancelToken: token,
        );
      }
      if (!current()) return;
      if (out != null) {
        out = cleanTextTutorOutput(out, japanese: false).trim();
      }
      if (out != null &&
          out.trim().isNotEmpty &&
          out.trim() != chunk.text.trim()) {
        session.translations[key] = out.trim();
        if (mounted) setState(() => _showTranslation = true);
      }
    } on LlmCancelledException {
      return;
    } catch (e) {
      if (!current()) return;
      if (mounted) setState(() => _status = 'Translate failed: $e');
    } finally {
      _tools.done(token);
      if (current() && mounted) {
        setState(() => _translateLoading = false);
      }
    }
    if (!current()) return;
    await _persist();
  }

  Future<void> _toggleExplain() async {
    if (_panel == _TextTutorPanel.explain) {
      setState(() => _panel = _TextTutorPanel.none);
      return;
    }
    setState(() {
      _panel = _TextTutorPanel.explain;
      _status = null;
    });
    await _fetchExplanation();
  }

  /// Loads and caches the explanation for the current chunk if absent.
  Future<void> _fetchExplanation() async {
    final session = _session;
    final chunk = _chunk;
    if (session == null || chunk == null || _explainLoading) return;
    final key = _chunkKey;
    if ((session.explanations[key] ?? '').isNotEmpty) return;
    final sid = session.id;
    final gen = _tools.generation;
    final token = _tools.start();
    bool current() =>
        mounted &&
        _tools.generation == gen &&
        !token.isCancelled &&
        _session?.id == sid &&
        _chunkKey == key;
    setState(() => _explainLoading = true);
    try {
      final out = await explainMessage(
        client: widget.client,
        message: chunk.text,
        systemPrompt: _promptFor(PromptId.textTutorExplain),
        targetLang: _pair.target,
        nativeLang: _pair.native_,
        maxChars: null,
        maxTokens: 1024,
        cancelToken: token,
      );
      if (!current()) return;
      if (out != null && out.isNotEmpty) {
        session.explanations[key] = cleanTextTutorOutput(
          out,
          japanese: _pair.target == 'ja',
        );
      }
    } on LlmCancelledException {
      return;
    } catch (e) {
      if (!current()) return;
      if (mounted) setState(() => _status = 'Explain failed: $e');
    } finally {
      _tools.done(token);
      if (current() && mounted) {
        setState(() => _explainLoading = false);
      }
    }
    if (!current()) return;
    await _persist();
  }

  void _toggleChat() {
    setState(() {
      _panel = _panel == _TextTutorPanel.chat
          ? _TextTutorPanel.none
          : _TextTutorPanel.chat;
    });
  }

  void _closePanel() {
    if (_panel == _TextTutorPanel.none) return;
    setState(() => _panel = _TextTutorPanel.none);
  }

  // -------------------------------------------------------------------- chat

  Future<void> _send(String raw) async {
    final text = raw.trim();
    final session = _session;
    final chunk = _chunk;
    if (text.isEmpty || session == null || chunk == null || _sending) return;
    final key = _chunkKey;
    final sid = session.id;
    final initial = (session.conversations[key]?.isEmpty ?? true);
    final tutor = _tutorFor(_chunkIndex);
    final userTurn = TextTutorTurn(role: 'user', text: text);
    final gen = _tools.generation;
    final token = _tools.start();
    bool current() =>
        mounted &&
        _tools.generation == gen &&
        !token.isCancelled &&
        _session?.id == sid &&
        _chunkKey == key;
    setState(() {
      _sending = true;
      _status = null;
      _panel = _TextTutorPanel.chat;
      session.conversations[key] = [...?session.conversations[key], userTurn];
      _input.clear();
    });

    try {
      final reply = await tutor.ask(
        text,
        chunk: chunk.text,
        initial: initial,
        cancelToken: token,
      );
      if (!current()) {
        _discardPendingTurn(session, key, userTurn);
        return;
      }
      setState(() {
        _sending = false;
        session.conversations[key] = [
          ...?session.conversations[key],
          TextTutorTurn(role: 'assistant', text: reply),
        ];
      });
      await _persist();
      if (_ttsOn) await _speakReply(reply);
    } catch (e) {
      if (!current()) {
        _discardPendingTurn(session, key, userTurn);
        return;
      }
      if (!mounted) return;
      setState(() {
        _sending = false;
        session.conversations[key] = (session.conversations[key] ?? [])
            .where((t) => t != userTurn)
            .toList();
        _status = 'Tutor failed: $e';
      });
    } finally {
      _tools.done(token);
    }
  }

  /// Removes a question whose reply was aborted by a chunk/session switch.
  void _discardPendingTurn(
    TextTutorSession session,
    String key,
    TextTutorTurn turn,
  ) {
    final list = session.conversations[key];
    if (list != null) {
      list.remove(turn);
      if (list.isEmpty) session.conversations.remove(key);
    }
    if (mounted) _persist();
  }

  Future<void> _startRecording() async {
    try {
      await widget.speech.stopPlayback();
      final started = await widget.speech.startRecording();
      if (!started) {
        if (mounted) setState(() => _status = 'Mic permission denied');
        return;
      }
      widget.speech.prewarmStt();
      if (mounted) setState(() => _recording = true);
    } catch (e) {
      if (mounted) setState(() => _status = 'Mic error: $e');
    }
  }

  Future<void> _stopRecording() async {
    if (mounted) setState(() => _recording = false);
    try {
      final text = await widget.speech.stopRecordingAndTranscribe(
        forcedLanguage: _pair.native_,
      );
      // Like "How to say that": put the transcript in the input so the learner
      // can edit it or decide when to send — never send it behind their back.
      final trimmed = text.trim();
      if (trimmed.isNotEmpty && mounted) {
        setState(() {
          _input.text = trimmed;
          _input.selection = TextSelection.collapsed(offset: trimmed.length);
        });
        _inputFocus.requestFocus();
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Speech error: $e');
    }
  }

  // ----------------------------------------------------------- word lookup

  void _dismissLookup({bool notify = true}) {
    if (_lookupActive?.presentation == LookupCardPresentation.loading) {
      _contentGen++;
    }
    _lookupOverlay?.remove();
    _lookupOverlay = null;
    if (_lookupActive == null && _lookupAnchorGlobal == null) return;
    if (notify) {
      if (!mounted) return;
      setState(() {
        _lookupActive = null;
        _lookupAnchorGlobal = null;
      });
    } else {
      _lookupActive = null;
      _lookupAnchorGlobal = null;
    }
  }

  void _handleLookupPending(
    String word,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  ) {
    _handleLookup(
      LookupResult.loading(word, 0, word.length),
      anchorGlobal,
      tapGlobal,
      bubbleText,
    );
  }

  void _handleLookup(
    LookupResult result,
    Rect anchorGlobal,
    Offset tapGlobal,
    String _bubbleText,
  ) {
    final popupBox = _popupKey.currentContext?.findRenderObject() as RenderBox?;
    final finished =
        _lookupActive?.presentation == LookupCardPresentation.definition;
    if (popupBox != null && popupBox.attached && finished) {
      if (popupBox.paintBounds.contains(popupBox.globalToLocal(tapGlobal))) {
        return;
      }
    }
    setState(() {
      _lookupActive = result;
      _lookupAnchorGlobal = anchorGlobal;
    });
    _refreshLookupOverlay();
  }

  void _refreshLookupOverlay() {
    _lookupOverlay?.remove();
    _lookupOverlay = null;
    final result = _lookupActive;
    final anchor = _lookupAnchorGlobal;
    if (result == null || anchor == null || _resolver == null) return;
    if (!mounted) return;
    final media = MediaQuery.of(context);
    const natural = Size(kWordLookupPopupWidth, kWordLookupPopupHeight);
    final scale = PopupPlacement.fitScale(
      screen: media.size,
      padding: media.padding,
      naturalSize: natural,
      scale: kWordLookupPopupScale,
    );
    final pos = PopupPlacement.place(
      anchor: anchor,
      screen: media.size,
      padding: media.padding,
      naturalSize: natural,
      scale: scale,
    );
    final isDefinition =
        result.presentation == LookupCardPresentation.definition &&
        result.entries.isNotEmpty;
    final alreadyInDeck =
        isDefinition &&
        _srs?.findByExpression(result.primary.expression) != null;
    _lookupOverlay = OverlayEntry(
      builder: (_) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _dismissLookup,
              child: Container(color: Colors.transparent),
            ),
          ),
          Positioned(
            left: pos.dx,
            top: pos.dy,
            child: GestureDetector(
              onTap: () {},
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.topLeft,
                child: WordLookupPopup(
                  key: _popupKey,
                  result: result,
                  onClose: _dismissLookup,
                  alreadyInDeck: alreadyInDeck,
                  onAddToDeck: !isDefinition || alreadyInDeck || _srs == null
                      ? null
                      : () => _addWordToDeck(result),
                  onSpeak: isDefinition
                      ? () => _speak(
                          result.primary.expression,
                          lang: _pair.target,
                        )
                      : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_lookupOverlay!);
  }

  /// Same insertion shape as the main app's lookup popup: compact glosses,
  /// the sentence the word came from, and the language code of the active
  /// target so the card speaks in its own language later.
  void _addWordToDeck(LookupResult result) {
    final srs = _srs;
    if (srs == null) return;
    final primary = result.primary;
    final groups = parseJitendexGroups(primary.glossary);
    String glosses;
    if (groups.isNotEmpty) {
      final first = groups.first;
      final gl = first.senses.isNotEmpty
          ? first.senses.first.glosses.join(', ')
          : '';
      glosses = gl.isNotEmpty ? gl : primary.glossTexts.join(' | ');
      if (first.senses.length > 1) {
        glosses +=
            ' | ${first.senses.skip(1).map((s) => s.glosses.join(', ')).join(' | ')}';
      }
    } else {
      glosses = primary.glossTexts.join(' | ');
    }
    if (srs.findByExpression(primary.expression) != null) {
      showAppToast(
        context,
        'Already in deck',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    final chunkText = _chunk?.text ?? '';
    srs.insertCard(
      expression: primary.expression,
      reading: primary.reading,
      glossesJson: glosses,
      contextSentence: _contextSentenceFor(chunkText, result.start),
      nowMs: DateTime.now().millisecondsSinceEpoch,
      languageCode: _pair.target,
    );
    showAppToast(context, 'Added ${primary.expression} to deck');
    _refreshLookupOverlay();
  }

  String _contextSentenceFor(String bubbleText, int wordStart) {
    final sentences = SentenceSplitter.split(bubbleText);
    var offset = 0;
    for (final s in sentences) {
      final end = offset + s.length;
      if (wordStart >= offset && wordStart < end) return s;
      offset = end;
    }
    return bubbleText;
  }

  Widget _lookable(String text, TextStyle style) {
    final gen = _contentGen;
    return LookableText(
      text: text,
      style: style,
      lookupEngine: _resolver,
      onLookup: (result, anchor, tap, bubble) {
        if (gen != _contentGen) return;
        _handleLookup(result, anchor, tap, bubble);
      },
      onMissedTap: () {
        if (gen != _contentGen) return;
        _dismissLookup();
      },
      onLookupPending: (word, anchor, tap, bubble) {
        if (gen != _contentGen) return;
        _handleLookupPending(word, anchor, tap, bubble);
      },
    );
  }

  // --------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (!_ready && status == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final session = _session;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            // Content always fills the whole window (no dead right margin).
            Positioned.fill(
              child: session == null || _chunks.isEmpty
                  ? _buildNewSession()
                  : _buildSessionView(),
            ),
            // Sessions panel is fully collapsible: hidden by default so the
            // learner can focus on the session, opened as an overlay only when
            // they want a new or another session.
            if (_sessionsOpen) ...[
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _setSessionsOpen(false),
                  child: Container(color: Colors.black26),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 220,
                child: Material(
                  elevation: 10,
                  color: cs.surface,
                  child: _buildLeftPanel(showClose: true),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _settingsButton() => PopupMenuButton<String>(
    key: const ValueKey('text-tutor-settings'),
    tooltip: 'TextTutor settings',
    icon: const Icon(Icons.settings_outlined, size: 20),
    onOpened: () {
      _settingsMenuOpen = true;
      _notifyOverlayChanged();
    },
    onCanceled: () {
      _settingsMenuOpen = false;
      _notifyOverlayChanged();
    },
    onSelected: (value) {
      _settingsMenuOpen = false;
      _notifyOverlayChanged();
      if (value == 'global') {
        widget.onOpenGlobalSettings?.call();
      }
    },
    itemBuilder: (context) => [
      PopupMenuItem<String>(
        enabled: false,
        height: 56,
        child: _TutorSettingSwitch(
          switchKey: const ValueKey('text-tutor-setting-speak'),
          value: _speakAnswersNotifier,
          title: 'Speak answers',
          icon: Icons.volume_up_rounded,
          onChanged: (v) => _applySettings(v, _autoTranslate, _autoExplain),
        ),
      ),
      PopupMenuItem<String>(
        enabled: false,
        height: 56,
        child: _TutorSettingSwitch(
          switchKey: const ValueKey('text-tutor-setting-auto-translate'),
          value: _autoTranslateNotifier,
          title: 'Auto translate',
          icon: Icons.translate_rounded,
          onChanged: (v) => _applySettings(_ttsOn, v, _autoExplain),
        ),
      ),
      PopupMenuItem<String>(
        enabled: false,
        height: 56,
        child: _TutorSettingSwitch(
          switchKey: const ValueKey('text-tutor-setting-auto-explain'),
          value: _autoExplainNotifier,
          title: 'Auto explain',
          icon: Icons.lightbulb_outline_rounded,
          onChanged: (v) => _applySettings(_ttsOn, _autoTranslate, v),
        ),
      ),
      if (_pair.target.toLowerCase() == 'ja')
        PopupMenuItem<String>(
          enabled: false,
          height: 62,
          child: _TutorSettingSwitch(
            switchKey: const ValueKey(
              'text-tutor-setting-hide-other-languages',
            ),
            value: _hideOtherLanguagesNotifier,
            title: 'Hide other languages',
            icon: Icons.translate_rounded,
            onChanged: _setHideOtherLanguages,
          ),
        ),
      if (_session?.hasMedia ?? false) ...[
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          enabled: false,
          height: 140,
          child: _SubtitleOffsetSlider(
            value: _session!.subtitleOffsetMs,
            onChanged: _setSubtitleOffset,
          ),
        ),
      ],
      const PopupMenuDivider(),
      PopupMenuItem<String>(
        enabled: false,
        height: 88,
        child: _FontSizeSlider(
          sliderKey: const ValueKey('text-tutor-main-font-slider'),
          title: 'Chunk font size',
          value: _mainFontSize,
          min: kTextTutorMainFontSizeMin,
          max: kTextTutorMainFontSizeMax,
          onChanged: (v) => _setFontSizes(main: v, tool: _toolFontSize),
        ),
      ),
      PopupMenuItem<String>(
        enabled: false,
        height: 88,
        child: _FontSizeSlider(
          sliderKey: const ValueKey('text-tutor-tool-font-slider'),
          title: 'Tool font size',
          subtitle: 'Translate, chat, explain',
          value: _toolFontSize,
          min: kTextTutorToolFontSizeMin,
          max: kTextTutorToolFontSizeMax,
          onChanged: (v) => _setFontSizes(main: _mainFontSize, tool: v),
        ),
      ),
      const PopupMenuDivider(),
      const PopupMenuItem<String>(
        key: ValueKey('text-tutor-global-settings'),
        value: 'global',
        child: ListTile(
          dense: true,
          leading: Icon(Icons.tune_rounded, size: 20),
          title: Text('Global settings'),
          subtitle: Text('Theme, AI, voice, models'),
        ),
      ),
    ],
  );

  /// Opens the exact same Cards page the Speak miniapp uses. TextTutor also
  /// creates cards (from word lookups), so the deck must be reachable here.
  Future<void> _openStudyCards() async {
    final srs = _srs;
    if (srs == null) {
      if (mounted) setState(() => _status = 'Cards are not ready yet.');
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DeckPage(
          store: srs,
          languageCode: _pair.target,
          lookupResolver: _resolver,
          onSpeakWord: (word, languageCode) =>
              widget.speech.speak(word, lang: languageCode),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _sessionsButton() => IconButton(
    key: const ValueKey('text-tutor-sessions-button'),
    onPressed: () => _setSessionsOpen(!_sessionsOpen),
    tooltip: 'Sessions',
    icon: const Icon(Icons.menu_rounded, size: 22),
  );

  Widget _buildLeftPanel({bool showClose = false}) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 200,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 4, 8),
            child: Row(
              children: [
                Text(
                  'SESSIONS',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.7,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                if (showClose)
                  IconButton(
                    onPressed: () => _setSessionsOpen(false),
                    tooltip: 'Close sessions',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: OutlinedButton.icon(
              key: const ValueKey('text-tutor-new-session'),
              onPressed: _newSession,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('New session'),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: OutlinedButton.icon(
              key: const ValueKey('text-tutor-study-cards'),
              onPressed: _openStudyCards,
              icon: const Icon(Icons.style_rounded, size: 16),
              label: const Text('Study cards'),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: _sessions.length,
              itemBuilder: (context, i) {
                final s = _sessions[i];
                final selected = s.id == _activeId;
                return ListTile(
                  key: ValueKey('text-tutor-session-${s.id}'),
                  selected: selected,
                  dense: true,
                  title: Text(
                    s.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text('${s.chunks.length} chunks'),
                  onTap: () => _selectSession(s.id),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                    tooltip: 'Delete session',
                    onPressed: () => _deleteSession(s.id),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '${LanguagePair.nameOf(_pair.native_)} → '
              '${LanguagePair.nameOf(_pair.target)}',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNewSession() {
    final cs = Theme.of(context).colorScheme;
    Widget sourceButton({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback onPressed,
    }) {
      return OutlinedButton.icon(
        key: key,
        onPressed: _importing ? null : onPressed,
        icon: Icon(icon, size: 22),
        label: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            label,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          alignment: Alignment.centerLeft,
          side: BorderSide(color: cs.outlineVariant),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
          child: Row(
            children: [_sessionsButton(), const Spacer(), _settingsButton()],
          ),
        ),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'What do you want to learn with?',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 14),
                        sourceButton(
                          key: const ValueKey('text-tutor-import-file'),
                          icon: Icons.upload_file_outlined,
                          label: 'Text file',
                          onPressed: _importFile,
                        ),
                        const SizedBox(height: 10),
                        sourceButton(
                          key: const ValueKey('text-tutor-import-web'),
                          icon: Icons.link_rounded,
                          label: 'Web page',
                          onPressed: _importLink,
                        ),
                        const SizedBox(height: 10),
                        sourceButton(
                          key: const ValueKey('text-tutor-import-youtube'),
                          icon: Icons.smart_display_outlined,
                          label: 'YouTube video',
                          onPressed: _importYoutube,
                        ),
                        const SizedBox(height: 10),
                        sourceButton(
                          key: const ValueKey('text-tutor-import-video-file'),
                          icon: Icons.movie_outlined,
                          label: 'Video file',
                          onPressed: _importLocalVideo,
                        ),
                        const SizedBox(height: 10),
                        sourceButton(
                          key: const ValueKey('text-tutor-import-paste'),
                          icon: Icons.article_outlined,
                          label: 'Paste text',
                          onPressed: () {
                            _newText.clear();
                            setState(() {
                              _status = null;
                              _statusIsError = true;
                            });
                            _openPasteDialog();
                          },
                        ),
                        if (_importing) ...[
                          const SizedBox(height: 12),
                          const LinearProgressIndicator(),
                        ],
                        if (_status != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              _status!,
                              style: TextStyle(
                                fontSize: 11,
                                color: _statusIsError ? cs.error : cs.primary,
                              ),
                            ),
                          ),
                        const SizedBox(height: 16),
                        _ChunkSizeSelector(
                          selected: _chunkSize,
                          onChanged: _setNewSessionChunkSize,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSessionView() {
    final chunk = _chunk!;
    final cs = Theme.of(context).colorScheme;
    final session = _session;
    final hasMedia = session?.hasMedia ?? false;
    final focused = _isChunkFocusMode;
    return LayoutBuilder(
      builder: (context, constraints) {
        return Column(
          children: [
            if (hasMedia && session != null)
              _buildVideoSection(
                session,
                chunk,
                session.id,
                constraints: constraints,
                heightFraction: focused ? 0.55 : 0.36,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
              child: Row(
                children: [
                  _sessionsButton(),
                  const Spacer(),
                  if (_status != null)
                    Flexible(
                      child: Text(
                        _status!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: cs.error),
                      ),
                    ),
                  if (hasMedia)
                    IconButton(
                      key: const ValueKey('text-tutor-video-toggle'),
                      onPressed: () =>
                          setState(() => _videoHidden = !_videoHidden),
                      tooltip: _videoHidden ? 'Show video' : 'Hide video',
                      icon: Icon(
                        _videoHidden
                            ? Icons.videocam_outlined
                            : Icons.videocam_off_outlined,
                        size: 20,
                      ),
                    ),
                  if (hasMedia)
                    IconButton(
                      key: const ValueKey('text-tutor-video-view-mode'),
                      onPressed: _toggleVideoViewMode,
                      tooltip: _videoViewMode
                          ? 'View mode on: video plays without chunk pauses'
                          : 'View mode off: tap to watch continuously',
                      icon: _PauseToggleIcon(
                        crossed: _videoViewMode,
                        size: 20,
                        color: _videoViewMode ? cs.primary : null,
                      ),
                    ),
                  IconButton(
                    key: const ValueKey('text-tutor-chunk-size-button'),
                    onPressed: _openChunkSizeDialog,
                    tooltip: 'Change chunk size',
                    icon: const Icon(Icons.segment_rounded, size: 20),
                  ),
                  _settingsButton(),
                ],
              ),
            ),
            Expanded(
              child: focused
                  ? Stack(
                      children: [
                        Positioned.fill(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(18, 6, 18, 84),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _buildChunkBubble(chunk),
                                _buildToolRow(),
                                _buildTranslationBubble(),
                                if (_panel == _TextTutorPanel.explain)
                                  _buildExplanationBubble(),
                                if (_panel == _TextTutorPanel.chat) ...[
                                  const SizedBox(height: 10),
                                  for (final turn in _turns)
                                    _buildTurnBubble(turn),
                                ],
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          left: 12,
                          bottom: 12,
                          child: _buildFixedChunkArrow(next: false),
                        ),
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: _buildFixedChunkArrow(next: true),
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        Expanded(
                          child: TextTutorChunkReel(
                            key: ValueKey(
                              'text-tutor-reel-${session?.id ?? ''}',
                            ),
                            chunks: _chunks,
                            currentIndex: _chunkIndex,
                            translations: session?.translations ?? const {},
                            showCurrentTranslation: _showTranslation,
                            onSelected: _selectChunk,
                            textBuilder: (text, style, _) =>
                                _lookable(text, style),
                            mainFontSize: _mainFontSize,
                            toolFontSize: _toolFontSize,
                          ),
                        ),
                        _buildReelFooter(),
                      ],
                    ),
            ),
            if (_panel == _TextTutorPanel.chat) _buildInputRow(),
          ],
        );
      },
    );
  }

  /// Embedded YouTube player pinned at the very top of the session. It keeps
  /// the real video ratio (letterboxed on wide/short windows) and scales with
  /// both window width and height. Hidden via the header button while the
  /// widget state (and loaded player) stays alive.
  Widget _buildVideoSection(
    TextTutorSession session,
    TextTutorChunk chunk,
    String sessionId, {
    required BoxConstraints constraints,
    double heightFraction = 0.55,
  }) {
    final widthLimited = constraints.maxWidth * 9 / 16;
    final heightBudget = constraints.maxHeight * heightFraction;
    final height = math
        .min(widthLimited, heightBudget)
        .clamp(140.0, 560.0)
        .toDouble();
    final width = height * 16 / 9;
    final local = session.localVideo;
    final youtube = session.video;
    final player = local != null
        ? widget.localVideoPlayerBuilder?.call(
                local,
                chunk,
                _videoPlayNonce,
                _videoViewMode,
                _videoAutoPlayAllowed,
                _onVideoPositionMs,
              ) ??
              TextTutorLocalVideoPlayer(
                key: _localVideoPlayerKey,
                video: local,
                activeChunk: chunk,
                playNonce: _videoPlayNonce,
                hidden: _videoHidden,
                obscured: _lookupActive != null,
                viewMode: _videoViewMode,
                autoPlay: _videoAutoPlayAllowed,
                onPositionMs: _onVideoPositionMs,
              )
        : youtube != null
        ? widget.videoPlayerBuilder?.call(
                youtube.videoId,
                chunk,
                _videoPlayNonce,
                _videoViewMode,
                _videoAutoPlayAllowed,
                _onVideoPositionMs,
              ) ??
              TextTutorVideoPlayer(
                key: _videoPlayerKey,
                videoId: youtube.videoId,
                activeChunk: chunk,
                playNonce: _videoPlayNonce,
                hidden: _videoHidden,
                obscured: _lookupActive != null,
                viewMode: _videoViewMode,
                autoPlay: _videoAutoPlayAllowed,
                onPositionMs: _onVideoPositionMs,
              )
        : const SizedBox.shrink();
    final section = SizedBox(
      key: const ValueKey('text-tutor-video-section'),
      width: double.infinity,
      height: height,
      child: ColoredBox(
        color: Colors.black,
        child: Center(
          child: SizedBox(
            width: width,
            height: height,
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(16),
              ),
              child: player,
            ),
          ),
        ),
      ),
    );
    return Offstage(offstage: _videoHidden, child: section);
  }

  Widget _buildChunkBubble(TextTutorChunk chunk) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      color: cs.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: _lookable(
          chunk.text,
          TextStyle(fontSize: _mainFontSize, height: 1.5, color: cs.onSurface),
        ),
      ),
    );
  }

  /// Circular fixed-bottom arrow used only by the legacy (explain/chat)
  /// single-chunk view. They stay put while the content scrolls.
  Widget _buildFixedChunkArrow({required bool next}) {
    final cs = Theme.of(context).colorScheme;
    final total = _chunks.length;
    final enabled = next ? _chunkIndex < total - 1 : _chunkIndex > 0;
    return Material(
      elevation: 2,
      color: cs.surfaceContainerHigh,
      shape: CircleBorder(
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.65)),
      ),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        key: ValueKey(
          next ? 'text-tutor-next-chunk' : 'text-tutor-prev-chunk',
        ),
        onPressed: enabled ? () => _goChunk(next ? 1 : -1) : null,
        icon: Icon(
          next ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
          size: 24,
        ),
        tooltip: next ? 'Next chunk' : 'Previous chunk',
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        padding: EdgeInsets.zero,
      ),
    );
  }

  /// Compact controls pinned under the chunk reel (new view has no arrows or
  /// chunk counter; scrolling and tapping switch chunks).
  Widget _buildReelFooter() {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      child: _buildToolRow(compact: true),
    );
  }

  Widget _buildToolRow({bool compact = false}) {
    final cs = Theme.of(context).colorScheme;
    ButtonStyle buttonStyle({required bool active}) {
      final base = OutlinedButton.styleFrom(
        visualDensity: compact ? VisualDensity.compact : null,
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 10)
            : const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: compact
            ? MaterialTapTargetSize.shrinkWrap
            : null,
      );
      if (!active) return base;
      return base.copyWith(
        backgroundColor: WidgetStatePropertyAll(cs.secondaryContainer),
        foregroundColor: WidgetStatePropertyAll(cs.onSecondaryContainer),
        side: WidgetStatePropertyAll(
          BorderSide(color: cs.primary.withValues(alpha: 0.45)),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 2 : 8),
      child: Wrap(
        spacing: compact ? 4 : 8,
        runSpacing: compact ? 2 : 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            key: const ValueKey('text-tutor-speak-chunk'),
            visualDensity: compact ? VisualDensity.compact : null,
            padding: compact ? const EdgeInsets.all(6) : null,
            constraints: compact
                ? const BoxConstraints(minWidth: 36, minHeight: 36)
                : null,
            onPressed: () => _speak(_chunk!.text, lang: _pair.target),
            icon: Icon(Icons.volume_up_rounded, size: compact ? 20 : 24),
            tooltip: 'Speak this chunk',
          ),
          if (_chunk?.isTimed == true)
            OutlinedButton.icon(
              key: const ValueKey('text-tutor-replay-chunk'),
              style: buttonStyle(active: false),
              onPressed: _replayVideoChunk,
              icon: const Icon(Icons.replay_rounded, size: 16),
              label: const Text('Replay chunk'),
            ),
          OutlinedButton.icon(
            key: const ValueKey('text-tutor-translate'),
            style: buttonStyle(active: false),
            onPressed: _translateLoading ? null : _toggleTranslate,
            icon: _translateLoading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.translate_rounded, size: 16),
            label: const Text('Translate'),
          ),
          OutlinedButton.icon(
            key: const ValueKey('text-tutor-chat'),
            style: buttonStyle(active: _panel == _TextTutorPanel.chat),
            onPressed: _toggleChat,
            icon: Icon(
              _panel == _TextTutorPanel.chat
                  ? Icons.chat_bubble_rounded
                  : Icons.chat_bubble_outline_rounded,
              size: 16,
            ),
            label: const Text('Chat'),
          ),
          OutlinedButton.icon(
            key: const ValueKey('text-tutor-explain'),
            style: buttonStyle(active: _panel == _TextTutorPanel.explain),
            onPressed: _toggleExplain,
            icon: _explainLoading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.lightbulb_outline_rounded, size: 16),
            label: const Text('Explain'),
          ),
          if (_panel != _TextTutorPanel.none)
            IconButton(
              key: const ValueKey('text-tutor-close-panel'),
              onPressed: _closePanel,
              tooltip: 'Back to reading',
              visualDensity: compact ? VisualDensity.compact : null,
              padding: compact ? const EdgeInsets.all(6) : null,
              constraints: compact
                  ? const BoxConstraints(minWidth: 36, minHeight: 36)
                  : null,
              icon: Icon(
                Icons.close_rounded,
                size: compact ? 20 : 24,
                color: cs.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTranslationBubble() {
    final session = _session;
    final text = session?.translations[_chunkKey];
    if (text == null || !_showTranslation) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      color: cs.secondaryContainer.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: _SelectableScrollText(
          text: text,
          maxHeight: 220,
          style: TextStyle(fontSize: _toolFontSize, color: cs.onSurface),
        ),
      ),
    );
  }

  Widget _buildExplanationBubble() {
    final text = _session?.explanations[_chunkKey];
    if (text == null || text.isEmpty) {
      if (!_explainLoading) return const SizedBox.shrink();
      final cs = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Card(
          elevation: 0,
          color: cs.surfaceContainerLow,
          child: const Padding(
            padding: EdgeInsets.all(14),
            child: Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 10),
                Text('Explaining this chunk…'),
              ],
            ),
          ),
        ),
      );
    }
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(
          _toolFontSize / kTextTutorToolFontSizeDefault,
        ),
      ),
      child: ExplainBubble(
        text: text,
        minimized: false,
        collapseToHeader: false,
        showHeaderToggle: false,
        maxBodyHeight: 320,
        onToggleMinimize: () {},
      ),
    );
  }

  Widget _buildTurnBubble(TextTutorTurn turn) {
    final cs = Theme.of(context).colorScheme;
    final isUser = turn.role == 'user';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: isUser
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: [
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isUser ? cs.primary : cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
              ),
              child: isUser
                  ? Text(
                      turn.text,
                      style: TextStyle(
                        color: cs.onPrimary,
                        fontSize: _toolFontSize,
                        height: 1.4,
                      ),
                    )
                  : _lookable(
                      turn.text,
                      TextStyle(
                        color: cs.onSurface,
                        fontSize: _toolFontSize,
                        height: 1.4,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputRow() {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('text-tutor-mic'),
            onPressed: _recording ? _stopRecording : _startRecording,
            icon: Icon(
              _recording ? Icons.stop_rounded : Icons.mic_rounded,
              color: _recording ? cs.error : cs.primary,
            ),
            tooltip: _recording
                ? 'Stop and transcribe'
                : ' Speak your question',
          ),
          Expanded(
            child: TextField(
              key: const ValueKey('text-tutor-input'),
              controller: _input,
              focusNode: _inputFocus,
              enabled: !_sending,
              decoration: const InputDecoration(
                hintText: 'Ask about this chunk…',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onSubmitted: _send,
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            key: const ValueKey('text-tutor-send'),
            onPressed: _sending ? null : () => _send(_input.text),
            icon: _sending
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded),
            tooltip: 'Ask the tutor',
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    widget.settingsEpoch?.removeListener(_onSettingsChanged);
    _tools.cancelAll();
    _dismissLookup(notify: false);
    _input.dispose();
    _newText.dispose();
    _inputFocus.dispose();
    _speakAnswersNotifier.dispose();
    _autoTranslateNotifier.dispose();
    _autoExplainNotifier.dispose();
    _hideOtherLanguagesNotifier.dispose();
    _lookup?.dispose();
    try {
      _srs?.close();
    } catch (_) {}
    _onlineTranslator = null;
    super.dispose();
  }
}

/// Four-preset chunk-size picker shared by the new-session form and the
/// change-chunk-size dialog.
class _PauseToggleIcon extends StatelessWidget {
  const _PauseToggleIcon({required this.crossed, this.size = 20, this.color});

  final bool crossed;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c =
        color ??
        IconTheme.of(context).color ??
        Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.pause_rounded, size: size, color: c),
          if (crossed)
            Transform.rotate(
              angle: -0.78,
              child: Container(width: size * 1.05, height: 1.8, color: c),
            ),
        ],
      ),
    );
  }
}

class _ChunkSizeSelector extends StatelessWidget {
  const _ChunkSizeSelector({required this.selected, required this.onChanged});

  final TextTutorChunkSize selected;
  final ValueChanged<TextTutorChunkSize> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Chunk size',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final size in TextTutorChunkSize.values)
              ChoiceChip(
                key: ValueKey('text-tutor-size-${size.id}'),
                label: Text(size.label),
                selected: selected == size,
                onSelected: (_) => onChanged(size),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          selected.description,
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// Selectable, scrollable text block with a visible scrollbar: used for the
/// Translate bubble so long translations can be copied and scrolled.
class _SelectableScrollText extends StatefulWidget {
  const _SelectableScrollText({
    required this.text,
    required this.style,
    required this.maxHeight,
  });

  final String text;
  final TextStyle style;
  final double maxHeight;

  @override
  State<_SelectableScrollText> createState() => _SelectableScrollTextState();
}

class _SelectableScrollTextState extends State<_SelectableScrollText> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: Scrollbar(
        controller: _controller,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _controller,
          child: SelectionArea(child: Text(widget.text, style: widget.style)),
        ),
      ),
    );
  }
}

/// Compact switch tile used inside the gear popup menu, matching the main
/// app's settings popup: listens to a notifier so it flips while open.
class _TutorSettingSwitch extends StatelessWidget {
  const _TutorSettingSwitch({
    required this.switchKey,
    required this.value,
    required this.title,
    required this.icon,
    required this.onChanged,
  });

  final Key switchKey;
  final ValueNotifier<bool> value;
  final String title;
  final IconData icon;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: value,
      builder: (context, enabled, _) => SwitchListTile(
        key: switchKey,
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(title),
        secondary: Icon(icon, size: 20),
        value: enabled,
        onChanged: onChanged,
      ),
    );
  }
}

/// One of the two font-size sliders in TextTutor's gear menu. Keeps its own
/// slider position while dragging so the popup updates live as the page
/// rebuilds underneath it.
class _FontSizeSlider extends StatefulWidget {
  const _FontSizeSlider({
    required this.sliderKey,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.subtitle,
  });

  final Key sliderKey;
  final String title;
  final String? subtitle;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  State<_FontSizeSlider> createState() => _FontSizeSliderState();
}

class _FontSizeSliderState extends State<_FontSizeSlider> {
  late double _value = widget.value;

  @override
  void didUpdateWidget(covariant _FontSizeSlider old) {
    super.didUpdateWidget(old);
    _value = widget.value;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              widget.title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
            const Spacer(),
            Text(
              '${_value.round()}',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ],
        ),
        if (widget.subtitle != null)
          Text(
            widget.subtitle!,
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
        Slider(
          key: widget.sliderKey,
          value: _value,
          min: widget.min,
          max: widget.max,
          divisions: (widget.max - widget.min).round(),
          label: '${_value.round()}',
          onChanged: (v) {
            setState(() => _value = v);
            widget.onChanged(v);
          },
        ),
      ],
    );
  }
}

/// Per-session subtitle timing shift for video lessons. Positive delays the
/// captions (they came too early), negative brings them forward (too late).
class _SubtitleOffsetSlider extends StatefulWidget {
  const _SubtitleOffsetSlider({
    required this.value,
    required this.onChanged,
  });

  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_SubtitleOffsetSlider> createState() => _SubtitleOffsetSliderState();
}

class _SubtitleOffsetSliderState extends State<_SubtitleOffsetSlider> {
  late int _value = widget.value;

  @override
  void didUpdateWidget(covariant _SubtitleOffsetSlider old) {
    super.didUpdateWidget(old);
    _value = widget.value;
  }

  String _describe(int ms) {
    final seconds = (ms.abs() / 1000).toStringAsFixed(1);
    if (ms > 0) return 'Subtitles $seconds s later';
    if (ms < 0) return 'Subtitles $seconds s earlier';
    return 'Subtitle timing (0.0 s)';
  }

  void _set(int ms) {
    final next = ms.clamp(-5000, 5000);
    setState(() => _value = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.timer_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Subtitle timing',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 26),
          child: Text(
            _describe(_value),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
        Slider(
          key: const ValueKey('text-tutor-subtitle-offset-slider'),
          value: _value.toDouble(),
          min: -5000,
          max: 5000,
          divisions: 100,
          label: _describe(_value),
          onChanged: (v) => _set(v.round()),
        ),
        Row(
          children: [
            Expanded(
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed: () => _set(_value - 100),
                child: const Text('-0.1 s'),
              ),
            ),
            Expanded(
              child: TextButton(
                key: const ValueKey('text-tutor-subtitle-offset-reset'),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed: () => _set(0),
                child: const Text('Reset'),
              ),
            ),
            Expanded(
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed: () => _set(_value + 100),
                child: const Text('+0.1 s'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
