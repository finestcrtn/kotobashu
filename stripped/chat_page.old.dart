import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/brain/brain.dart';
import '../../core/brain/compaction/compactor.dart';
import '../../core/brain/compaction/scene_reviewer.dart';
import '../../core/brain/context/brain_context.dart';
import '../../core/brain/context/cefr.dart';
import '../../core/brain/context/greeting.dart';
import '../../core/brain/context/reference_library.dart';
import '../../core/brain/memory/mistake_bank.dart';
import '../../core/brain/memory/user_profile_file.dart';
import '../../core/brain/mode.dart';
import '../../core/brain/llm_client.dart';
import '../../core/brain/output/json_reply.dart';
import '../../core/brain/output/reply_parser.dart';
import '../../core/brain/prompts/curriculum.dart';
import '../../core/brain/prompts/modes.dart';
import '../../core/brain/prompts/prompts.dart';
import '../../core/brain/session/session_store.dart';
import '../../core/brain/tools/read_reference.dart';
import '../../core/brain/tools/update_learning_progress.dart';
import '../../core/brain/tools/update_mistake_bank.dart';
import '../../core/brain/warmup.dart';
import '../../core/debug/debug_log.dart';
import '../../core/llm/provider_store.dart';
import 'provider_settings.dart';
import '../../core/llm/llm_model_manager.dart';
import '../../core/llm/local_llm_service.dart';
import '../../core/speech/speech_service.dart';
import '../../core/storage/app_storage.dart';
import '../../core/text/wire_clean.dart';
import 'message.dart';
import 'mode_bar.dart';
import 'mode_chooser.dart';
import 'reply_subtitle.dart';
import 'scene_summary_card.dart';
import 'sentence_split.dart';
import 'speak_button.dart';
import 'suggested_replies.dart';
import 'user_turn_card.dart';
import 'chat_history.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with TickerProviderStateMixin {
  final _messages = <ChatMessage>[];
  final _inputController = TextEditingController();
  final _inputFocus = FocusNode();

  late final Brain _brain;
  late final SpeechService _speech;
  late final AppStorage _storage;
  UserProfileFile _profile = UserProfileFile('');
  late final LocalLlmService _localLlm;
  LlmModelManager? _modelManager;
  late ProviderStore _providerStore;

  late String _sessionId;
  late SessionStore _sessionStore;

  /// Guards deferred brain work against session changes (reset / flush / new
  /// conversation / switch). Bumped by every session redefinition; background
  /// compactions check it after their awaits and abort when it changed, so a
  /// stale task can never re-inject the previous session's context or files.
  int _sessionEpoch = 0;

  /// Where reference files (grammar tables, memes, skills, keywords) live;
  /// read-only for the model via the `read_reference` tool.
  late String _referencesDir;

  /// Loaded from `references/master.md` (edit live, no rebuild); falls back to
  /// the compiled const seed when the file is absent.
  String _masterPrompt = masterPrompt;

  /// Active conversation mode + the loaded `<mode:…>` block injected right
  /// after the master prompt. Can switch seamlessly via buttons, spoken
  /// commands, or the model flagging `"mode"` in the JSON.
  ChatMode _mode = ChatMode.free;
  String _modeBlock = '';
  ChatMode? _pendingModeOverride;
  bool _openRoleplaySceneNextTurn = false;

  /// Scenario the model proposed (awaiting approval) before a scene opens.
  String? _pendingSceneProposal;

  /// The app-owned mistake bank (`references/mistakes.md`); injected in learn
  /// mode and written by summaries + the `update_mistake_bank` tool.
  MistakeBank? _mistakeBank;

  /// Discovered reference/skill files → the `<available-references>` prompt
  /// block (name + path + trigger sentence). Rebuilt at launch.
  final ReferenceLibrary _referenceLibrary = ReferenceLibrary();

  /// Name of the currently running roleplay scene (null when none); cleared
  /// when the model flags `end_of_scene`.
  String? _activeScene;

  /// Result of the post-scene review, shown as the summary card (errors are
  /// never spoken). Dismissed when the user starts the next turn.
  SceneReport? _lastSceneReport;
  bool _summaryDismissed = true;

  /// Preload queued by the summary card's "Practice" button — consumed by the
  /// next user message (like an accepted greeting-initiated scene).
  String? _practicePreload;

  String? _lastReviewedScene;
  String? _pendingNextScene;

  bool _reviewBusy = false;

  bool _brainReady = false;
  String _modelLoadStatus = 'Loading local model…';

  /// Provider names persisted in config.json. Default is online (cloud).
  static const _providerOnline = 'online';
  static const _providerLocal = 'local';
  late String _provider = _providerOnline;

  /// OpenCode Zen API key for online provider (`opencode_api_key` in
  /// config.json). Big Pickle free tier now requires `Authorization: Bearer …`
  /// and rejects anonymous free-tier calls with `FreeTierError`.
  String? _opencodeApiKey;

  /// Local context window (tokens), persisted as `ctx_tokens`. Only affects
  /// the local provider (online uses big-pickle's 200k). KV is q8_0, so 16k
  /// costs roughly 0.55 GiB.
  static const _ctxDefault = 4096;
  static const _ctxMin = 4096;
  static const _ctxMax = 32768;
  late int _ctxTokens = _ctxDefault;

  /// Dev shortcut: a GGUF already downloaded on this machine, used directly
  /// (no copy, no download) so development doesn't re-fetch the ~3.4 GB model.
  /// Honored whenever the file exists, in any build mode; a fresh machine
  /// (real release) won't have it, so it falls back to the first-run download.
  static const _devModelPath =
      '/home/finestcrtn/.local/share/kotoba-models/LFM2.5-1.2B-Instruct-Q4_K_M.gguf';

  /// The full agentic brain is ON: master prompt (short, friend-shaped) +
  /// `<env>`/`<user-info>` context + native tool loop (read_reference,
  /// update_learning_progress). Set to `true` only to A/B the raw model
  /// (no master prompt, no tools) — the new brain is the default.
  static const bool _bareMode = false;

  bool _compacting = false;
  bool _showCompacting = true;

  SpeakMode _speakMode = SpeakMode.idle;
  String _statusText = 'Tap to speak';
  bool _showHistory = false;

  /// Sentences currently shown in the subtitle box. Grows live as the reply
  /// streams (so subtitles appear the moment each sentence is spoken),
  /// replaced with the final deterministic split when the reply completes.
  List<String> _subtitleSentences = const [];
  int _replyEpoch = 0;

  /// True while the user is recording/thinking and the previous user bubble
  /// must stay hidden (the whole old exchange clears until they speak again).
  bool _awaitingUserTurn = false;

  /// Suggested-reply chips for the last reply (tap → send as if spoken).
  List<String> _cannedReplies = const [];

  String? _replayingMessageId;
  bool _replayLoading = false;

  /// Whether the main-page replay of the last reply is currently playing.
  bool _replayingReply = false;

  late AnimationController _historyAnimCtrl;
  late Animation<Offset> _historySlide;

  @override
  void initState() {
    super.initState();
    _speech = SpeechService();
    _storage = AppStorage(AppStorage.systemDefaultRoot());
    _localLlm = LocalLlmService();
    _providerStore = ProviderStore('${_storage.path}/config.json');
    _brain = Brain(
      client: LlmClient(online: true, streaming: false),
    );
    _sessionId = 'main';
    _sessionStore = SessionStore(_storage, _sessionId);
    _historyAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _historySlide = Tween<Offset>(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _historyAnimCtrl, curve: Curves.easeOutCubic));
    _initSpeech();
    _initPersistence();
  }

  Future<void> _initPersistence() async {
    try {
      await _storage.init();
      final cfg = await _storage.readJson(_storage.configFile());
      _showCompacting = (cfg?['dev_show_compacting'] is bool)
          ? cfg!['dev_show_compacting'] as bool
          : true;
      _provider = (cfg?['provider'] is String &&
              (cfg!['provider'] == _providerLocal ||
                  cfg['provider'] == _providerOnline))
          ? cfg['provider'] as String
          : _providerOnline;
      final rawKey = cfg?['opencode_api_key'] ?? cfg?['zen_api_key'];
      _opencodeApiKey = rawKey is String && rawKey.trim().isNotEmpty
          ? rawKey.trim()
          : null;
      // Load provider store and configure brain with active provider.
      await _providerStore.load();
      final activeProv = _providerStore.activeProvider;
      if (activeProv != null && _provider == _providerOnline) {
        _brain.client.configureProvider(activeProv);
        DebugLog.log('PROVIDER', 'active: ${activeProv.name} (${activeProv.apiFormat.name})');
      }
      // Set up rate-limit rotation: when 429 is detected, rotate to next provider.
      _brain.client.onRateLimited = () {
        // Rotation is synchronous — just field assignments, completes before retry.
        final next = _providerStore.rotateSync();
        if (next != null) {
          _brain.client.configureProvider(next);
          DebugLog.log('PROVIDER', 'auto-rotated to ${next.name}');
        }
      };
      _ctxTokens = (cfg?['ctx_tokens'] is int &&
              (cfg!['ctx_tokens'] as int) >= _ctxMin &&
              (cfg['ctx_tokens'] as int) <= _ctxMax)
          ? cfg['ctx_tokens'] as int
          : _ctxDefault;
      await _initBrainTools();
      _brain.setSystemPrompt(_buildSystemPrompt());
      _brain.setCurrentMode(_mode.wire);
      DebugLog.log(
        'BOOT',
        'root=${_storage.path} provider=$_provider '
        'session=«$_sessionId» refs=«$_referencesDir»',
      );
      if (!mounted) return;
      setState(() {
        for (final turn in _sessionStore.turns) {
          _messages.add(_messageFromTurn(turn));
        }
      });
      _restoreSceneStateFromTurns();
      _restoreModeFromTurns();
    } catch (e) {
      DebugLog.log('BOOT', 'persistence init failed: $e');
    }
    _initLlm();
  }

  /// Merge-safe config writer: reads the current config.json, applies the given
  /// overrides, and writes it back atomically (so settings never clobber each
  /// other).
  Future<void> _writeConfig({
    String? provider,
    bool? devShowCompacting,
    int? ctxTokens,
    String? opencodeApiKey,
    bool clearApiKey = false,
  }) async {
    final cfg = (await _storage.readJson(_storage.configFile())) ?? {};
    if (provider != null) cfg['provider'] = provider;
    if (devShowCompacting != null) {
      cfg['dev_show_compacting'] = devShowCompacting;
    }
    if (ctxTokens != null) {
      cfg['ctx_tokens'] = ctxTokens.clamp(_ctxMin, _ctxMax);
    }
    if (clearApiKey) {
      cfg.remove('opencode_api_key');
      cfg.remove('zen_api_key');
    } else if (opencodeApiKey != null) {
      cfg['opencode_api_key'] = opencodeApiKey!.trim();
    }
    await _storage.writeJson(_storage.configFile(), cfg);
  }

  Future<void> _initSpeech() async {
    try {
      await _speech.init();
    } catch (e) {
      if (mounted) {
        setState(() => _statusText = 'Speech init failed');
      }
    }
  }

  /// Boots the selected provider. The stored provider (default online) decides
  /// whether to use the cloud or start the local llama-server.
  Future<void> _initLlm() async {
    if (_provider == _providerLocal) {
      await _startLocalProvider();
    } else {
      await _useOnlineProvider();
    }
  }

  /// One throwaway pre-warm request for the ACTIVE provider so the first real
  /// message doesn't pay model-init / kernel warmup + a full system-prompt
  /// prefill (and the online connection/TLS is already established). Uses the
  /// REAL assembled system prompt so llama-server can reuse that prefill on
  /// the first actual turn. Goes straight through the client — never touches
  /// the conversation session, transcripts or memory; the reply is discarded.
  Future<bool> _warmupBrain() async {
    DebugLog.log('WARMUP', '«$_provider» start');
    return warmupBrain(_brain.client, _buildSystemPrompt());
  }

  /// Finishes provider boot: points the client at the fresh provider, warms it
  /// up, and only THEN marks the app ready (the big button stays in its
  /// disabled loading state until warmup completes). For the online cloud a
  /// transient warmup failure still proceeds (normal messages work anyway);
  /// for the local model the app stays blocked so the user can switch.
  Future<void> _finishProviderReady({
    required bool isLocal,
    required String baseUrl,
  }) async {
    if (mounted) {
      // Use active provider config if available; otherwise fallback to defaults.
      final activeProv = _providerStore.activeProvider;
      final onlineModel = activeProv?.activeModel ?? 'big-pickle';
      final onlineKey = isLocal ? null : (activeProv?.apiKey ?? _opencodeApiKey);
      setState(() {
        _brain.client
          ..online = !isLocal
          ..baseUrl = baseUrl
          ..model = onlineModel
          ..apiKey = onlineKey
          ..streaming = false;
        _modelLoadStatus = isLocal ? 'Warming up local model…' : 'Connecting to AI…';
      });
    }
    final warmed = await _warmupBrain();
    if (!mounted) return;
    final ready = warmed || !isLocal;
    setState(() {
      _brainReady = ready;
      _modelLoadStatus = ready
          ? (isLocal ? 'Ready' : 'Online AI ready')
          : 'Warmup failed — switch AI in settings or retry';
    });
  }

  /// Points the brain at the online OpenCode free tier (no model to load).
  Future<void> _useOnlineProvider() {
    // Apply active provider from ProviderStore if available.
    final activeProv = _providerStore.activeProvider;
    if (activeProv != null) {
      _brain.client.configureProvider(activeProv);
      DebugLog.log('PROVIDER-SWITCH', 'online (${activeProv.name} → ${activeProv.baseUrl})');
    } else {
      DebugLog.log('PROVIDER-SWITCH', 'online (no provider configured, using default)');
    }
    return _finishProviderReady(
      isLocal: false,
      baseUrl: activeProv?.baseUrl ?? 'https://opencode.ai/zen/v1',
    );
  }

  /// Starts the local llama-server (Gemma) and points the brain at it. If an
  /// already-downloaded GGUF exists at `_devModelPath` it is used directly; else
  /// it is downloaded to the app-data dir (release path).
  Future<void> _startLocalProvider() async {
    try {
      if (mounted) {
        setState(() {
          _modelLoadStatus = 'Preparing local model…';
        });
      }

      final devModel = File(_devModelPath).existsSync() ? _devModelPath : null;

      final String modelPath;
      if (devModel != null) {
        if (mounted) {
          setState(() => _modelLoadStatus = 'Using local model…');
        }
        modelPath = devModel;
      } else {
        final supportDir = await getApplicationSupportDirectory();
        _modelManager = LlmModelManager(directory: supportDir);
        if (mounted) {
          setState(() => _modelLoadStatus = 'Checking model…');
        }

        modelPath = await _modelManager!.ensure(onProgress: (p) {
          if (mounted) {
            setState(() {
              _modelLoadStatus = _fmtProgress(p);
            });
          }
        });
      }

      if (mounted) {
        setState(() => _modelLoadStatus = 'Loading model into memory…');
      }
      // Leave a couple of cores free for TTS/UI; everything decodes on CPU
      // until the iGPU actually offloads this arch.
      final cores = Platform.numberOfProcessors;
      final threads = cores > 4 ? cores - 2 : cores;
      final baseUrl = await _localLlm.start(
        modelPath: modelPath,
        contextSize: _ctxTokens,
        threads: threads,
      );
      DebugLog.log('PROVIDER-SWITCH', 'local url=$baseUrl ctx=$_ctxTokens');
      await _finishProviderReady(isLocal: true, baseUrl: baseUrl);
    } catch (e) {
      DebugLog.log('LLM-ENGINE', 'local init failed: $e');
      if (mounted) {
        setState(() {
          _modelLoadStatus = 'Model failed to load';
          _brainReady = false;
        });
      }
    }
  }

  String _fmtProgress(double p) {
    final pct = (p * 100).clamp(0, 100).toStringAsFixed(0);
    return 'Downloading model… $pct%';
  }

  @override
  void dispose() {
    _inputController.dispose();
    _inputFocus.dispose();
    _brain.client.dispose();
    _speech.dispose();
    _localLlm.stop();
    _historyAnimCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleTap() async {
    if (!_brainReady) return;
    switch (_speakMode) {
      case SpeakMode.idle:
        await _startRecording();
        break;
      case SpeakMode.recording:
        await _stopRecording();
        break;
      case SpeakMode.thinking:
        break;
      case SpeakMode.playing:
        await _stopPlayback();
        break;
    }
  }

  Future<void> _startRecording() async {
    // Interrupt any ongoing playback or streaming synthesis.
    try {
      await _speech.stopStreaming();
    } catch (_) {}
    try {
      await _speech.stopPlayback();
    } catch (_) {}
    // The user is about to speak: the old reply audio is no longer the current
    // file, so remove it (the replay button disappears).
    await _speech.clearReplayAudio();

    final started = await _speech.startRecording();
    if (!started) {
      if (mounted) setState(() => _statusText = 'Mic permission denied');
      return;
    }
    // Load-on-press: prewarm STT engine while user speaks.
    unawaited(_speech.prewarmStt());
    HapticFeedback.mediumImpact();
    setState(() {
      _speakMode = SpeakMode.recording;
      _statusText = 'Listening...';
      _replayingMessageId = null;
      _replayLoading = false;
      _replayingReply = false;
      // The user is starting their reply: clear the previous exchange so the
      // screen is clean until their new words + the reply land.
      _subtitleSentences = const [];
      _cannedReplies = const [];
      _awaitingUserTurn = true;
    });
  }

  Future<void> _stopRecording() async {
    HapticFeedback.lightImpact();
    setState(() {
      _speakMode = SpeakMode.thinking;
      _statusText = 'Thinking...';
    });

    try {
      final sw = Stopwatch()..start();
      final text = await _speech.stopRecordingAndTranscribe();
      sw.stop();
      DebugLog.log('LA', 'stt=${sw.elapsedMilliseconds}ms');
      if (text.isEmpty) {
        _resetToIdle();
        return;
      }
      await _sendText(text);
    } catch (e) {
      if (mounted) {
        setState(() => _statusText = 'Error: $e');
        _resetToIdle();
      }
    }
  }

  /// Sends [text] through the normal pipeline. When [hidden] is true the user
  /// "message" is an app-initiated starter (e.g. a mode button tapped): it is
  /// still added to the session context + transcript for consistency, but no
  /// user bubble is shown — only the AI's reply appears.
  Future<void> _sendText(String text, {bool hidden = false}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    // Fresh turn: nothing to reset here — subtitles are set at finalize and the
    // whole reply is synthesized as ONE unit once the full speech block lands.

    // A brand-new user turn: the scene summary card and any suggested chips
    // belonged to the turn that just ended — take them down, and drop the old
    // reply's subtitles too (they are no longer the current content). A fresh
    // subtitle key so the new reply's live sentences start from page 0.
    _summaryDismissed = true;
    _cannedReplies = const [];
    _subtitleSentences = const [];
    _replyEpoch++;
    _awaitingUserTurn = false;

    _inputController.clear();
    setState(() {
      if (!hidden) {
        _messages.add(ChatMessage(role: MessageRole.user, text: trimmed));
      }
      // The big button always reflects "thinking" while the model works —
      // including chip taps and mode-button initiators (not just STT).
      _speakMode = SpeakMode.thinking;
      _statusText = 'Thinking...';
    });
    unawaited(_sessionStore.append(
        StoredTurn(role: 'user', text: trimmed, mode: _mode.wire)));

    final assistantMsg = ChatMessage(role: MessageRole.assistant, text: '');
    setState(() => _messages.add(assistantMsg));

    try {
      final String fullText;
      final ReplyMeta? meta;
      final String raw;
      StructuredReply? turnStructured;

      if (_bareMode) {
        fullText = await _brain.sendBare(
          trimmed,
          onSpeak: _handleSpeak,
        );
        meta = null;
        raw = fullText;
      } else {
        // ---- MODE resolution (buttons / spoken commands) FIRST, so the right
        // mode block + roleplay preload apply to THIS request. ----
        final override = _pendingModeOverride;
        _pendingModeOverride = null;
        ChatMode target = _mode;
        if (override != null) {
          target = override;
        } else {
          final detected = detectMode(trimmed);
          if (detected != null) target = detected;
        }
        if (target != _mode) _applyMode(target);
        final explicitEntry =
            override == ChatMode.roleplay || _openRoleplaySceneNextTurn;

        // Fresh context every turn: re-read master.md + user.md from disk (so
        // hand-edits apply on the next message) and re-render the prompt.
        try {
          _masterPrompt =
              await File('$_referencesDir/master.md').readAsString();
        } catch (_) {}
        await _profile.load();
        _speech.updateLanguagePair(_profile.languagePair);
        await _loadModeBlockToField();
        _brain.setSystemPrompt(_buildSystemPrompt(userInfo: _profile.content));
        _brain.setCurrentMode(_mode.wire);
        // Scene/preload selection. Order matters:
        //   1. ROLEPLAY PROPOSAL awaiting approval  → only open the scene on
        //      the user's acceptance; a decline/another clears the proposal.
        //   2. ROLEPLAY ENTRY (button/command/greeting, no active scene, no
        //      pending proposal) → DO NOT open anything; the model proposes a
        //      scenario and asks for approval (sets "proposed_scene").
        //   3. otherwise honour reference triggers, queued practice, or the
        //      pending next-scene accept/decline (summary "Practice" next).
        // A mid-scene turn NEVER re-randomizes (active scene is set).
        _openRoleplaySceneNextTurn = false;
      _pendingSceneProposal = null;
        String? preload;
        if (_mode == ChatMode.roleplay && _activeScene == null) {
          final byText = _sceneForText(trimmed);
          if (_pendingSceneProposal != null) {
            if (_isSceneApproval(trimmed, _pendingSceneProposal)) {
              final approved = _pendingSceneProposal;
              _pendingSceneProposal = null;
              final scene = byText ??
                  _roleplayFile(approved) ??
                  _referenceLibrary.randomRoleplay(excludeName: null);
              if (scene != null) {
                _activeScene = scene.name;
                preload = await _sceneStarterPreload(scene);
                DebugLog.log('SCENE', 'approved → opening «${scene.name}»');
              }
            } else if (_isOtherSceneRequest(trimmed) ||
                (_pendingNextScene == null &&
                    looksLikeRejection(trimmed))) {
              _pendingSceneProposal = null;
              DebugLog.log('SCENE', 'proposal declined/another requested');
            }
          } else if (byText != null) {
            // The user named a scene directly — open it (explicit choice).
            _activeScene = byText.name;
            preload = await _sceneStarterPreload(byText);
            DebugLog.log('SCENE', 'direct choice → opening «${byText.name}»');
          } else if (_pendingNextScene == null &&
              (explicitEntry || looksLikeGreeting(trimmed))) {
            // Entry: the mode block has the model PROPOSE (not start).
            DebugLog.log('SCENE', 'roleplay entry → awaiting proposal');
          }
        }
        if (preload == null || preload.isEmpty) {
          try {
            preload = await _referenceLibrary.preloadFor(trimmed);
          } catch (e) {
            DebugLog.log('REF-PRELOAD', 'failed: $e');
          }
          if (preload == null || preload.isEmpty) {
            if (_practicePreload != null) {
              preload = _practicePreload;
              _practicePreload = null;
            } else if (_pendingNextScene != null) {
              if (looksLikeRejection(trimmed)) {
                DebugLog.log('SCENE', 'next-scene declined');
                _pendingNextScene = null;
              } else if (looksLikeAcceptance(trimmed) ||
                  _isSceneApproval(trimmed, _pendingNextScene)) {
                final pending = _pendingNextScene;
                _pendingNextScene = null;
                final scene = _roleplayFile(pending) ??
                    _referenceLibrary.randomRoleplay(excludeName: null);
                if (scene != null) {
                  _activeScene = scene.name;
                  preload = await _sceneStarterPreload(scene);
                  DebugLog.log('SCENE', 'approved → opening «${scene.name}»');
                }
              }
            }
          }
        }
        final turn = await _brain.send(
          trimmed,
          preload: preload,
          onSpeak: _handleSpeak,
        );
        fullText = turn.speakText;
        raw = turn.raw ?? '';
        turnStructured = StructuredReply(
          speechText: turn.speakText,
          hasCorrection: turn.hasCorrection,
          suggestedReplies: turn.suggestedReplies,
        );
        // Memory writes flow through tools (removed); compact user.md if needed.
        unawaited(_applyMemory(overCap: false));
      }

      ChatMessage? assistantDone;
      if (mounted) {
        assistantDone = ChatMessage(
          role: MessageRole.assistant,
          text: fullText,
          structured: turnStructured,
          sentences: SentenceSplitter.split(fullText),
        );
        final done = assistantDone;
        // The correction/"you're good"/info metadata describes what the user
        // just said — attach it to their message so UserTurnCard can animate.
        final userIdx = _messages.lastIndexWhere((m) => m.isUser);
        final userMsg =
            userIdx >= 0 ? _messages[userIdx] : null;
        // The full speech block is available: show it in the subtitle box and
        // surface chapter chips right away — sentence audio may still be
        // streaming, and the subtitles track its progress.
        setState(() {
          _messages.last = done;
          if (userMsg != null) {
            _messages[userIdx] = ChatMessage(
              role: MessageRole.user,
              text: userMsg.text,
              structured: turnStructured,
              timestamp: userMsg.timestamp,
            );
          }
          // Chips are surfaced AFTER the audio finishes (see below) so options never
          // appear before the reply is spoken. Here we just signal speaking.
          _statusText = 'Speaking...';
        });
      }

      // The full <speech> block is available: synthesize it as ONE unit (exactly
      // like a chat-history replay) — a single continuous synthesis reads the
      // whole reply with no dropped words and no inter-line waits. PCM streams
      // back via callback, so first audio still lands ~0.5-1 s after this.
      // Subtitles are populated only when the first segment actually starts
      // playing (onFirstAudio = the real audio start), so subs never show early.
      if (fullText.isNotEmpty && mounted) {
        try {
          await _speech.speakStreamed(fullText, onFirstAudio: () {
            if (!mounted) return;
            setState(() {
              _subtitleSentences = assistantDone?.sentences ?? const [];
              _speakMode = SpeakMode.playing;
              _statusText = 'Playing...';
            });
          });
          if (mounted) {
            setState(() {
              _speakMode = SpeakMode.idle;
              _statusText = 'Tap to speak';
              // Options appear only AFTER the audio finished.
              _cannedReplies =
                  dedupeSuggestions(
                      userText: trimmed,
                      replyText: fullText,
                      chips: turnStructured?.suggestedReplies ?? const [],
                    );
            });
          }
          // Persist the completed assistant turn exactly once.
          unawaited(_sessionStore.append(StoredTurn(
            role: 'assistant',
            text: fullText,
            id: assistantMsg.id,
            meta: null,
            raw: raw,
            mode: _mode.wire,
          )));
        } catch (e) {
          DebugLog.log('TTS-ERR', '$e');
          if (mounted) {
            setState(() => _statusText = 'TTS failed: $e');
            _resetToIdle();
          }
        }
      } else {
        if (mounted) {
          setState(() => _statusText = 'Reply has no speech. Tap to speak');
        }
        unawaited(_sessionStore.append(StoredTurn(
          role: 'assistant',
          text: fullText,
          id: assistantMsg.id,
          meta: null,
          raw: raw,
          mode: _mode.wire,
        )));
        _resetToIdle();
      }

      if (!_bareMode) {
        unawaited(_maybeCompactSession());
      }
    } catch (e) {
      // Errors (including a local model failure) and unmarked model
      // output must NEVER reach the user or the TTS. We only ever show the
      // special "Sorry" message, and never read it aloud (it is not marked).
      // Kill any playback/synthesis that already started.
      await _speech.stopStreaming();
      final isFreeTier = _isFreeTierError(e);
      if (mounted) {
        if (isFreeTier && _provider == _providerOnline) {
          setState(() {
            _messages.last = ChatMessage(
              role: MessageRole.assistant,
              text:
                  'Online free tier blocked. OpenCode Zen now requires User-Agent opencode/ (fixed) and an API key for free models. Tap ⋯ → Set API key (paste from opencode.ai/auth) or switch to Local in ⋯ → Provider.',
            );
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text(
                  'Free tier blocked — set API key or use Local.'),
              duration: const Duration(seconds: 8),
              action: SnackBarAction(
                  label: 'Set key', onPressed: _openApiKeyDialog),
            ),
          );
        } else {
          setState(() {
            _messages.last = ChatMessage(
              role: MessageRole.assistant,
              text: 'Sorry',
            );
          });
        }
      }
      _resetToIdle();
      if (isFreeTier) DebugLog.log('LLM-FREETIER', '$e');
    }
  }

  /// Feeds the next onSpeak chunk into the sentence→TTS pipeline and updates
  /// Feeds the streamed reply into the live chat bubble while the LLM generates.
  /// Subtitles are deliberately NOT touched here: they are audio-synced (set at
  /// finalize, then driven by playback progress), so they never run ahead of -
  /// or behind - what is actually being spoken.
  void _handleSpeak(String speak) {
    if (!mounted) return;
    setState(() {
      _messages.last = ChatMessage(
        role: MessageRole.assistant,
        text: speak,
      );
    });
  }

  Future<void> _stopPlayback() async {
    try {
      await _speech.stopStreaming();
    } catch (_) {}
    setState(() {
      _speakMode = SpeakMode.idle;
      _statusText = 'Tap to speak';
    });
  }

  void _resetToIdle() {
    if (mounted) {
      setState(() {
        _speakMode = SpeakMode.idle;
        _statusText = 'Tap to speak';
        _awaitingUserTurn = false;
      });
    }
  }

  Future<void> _handleReplay(String? path, String text, String messageId) async {
    // Toggle off: stop current replay.
    if (_replayingMessageId == messageId) {
      await _speech.stopStreaming();
      setState(() {
        _replayingMessageId = null;
        _replayLoading = false;
      });
      return;
    }

    // Stop any previous replay before starting a new one.
    if (_replayingMessageId != null) {
      await _speech.stopStreaming();
    }

    setState(() {
      _replayingMessageId = messageId;
      _replayLoading = true;
    });

    try {
      if (text.trim().isEmpty) throw StateError('No text to speak');
      await _speech.speakStreamed(
        text,
        onFirstAudio: () {
          if (mounted) {
            setState(() {
              _replayLoading = false;
            });
          }
        },
      );
      // Audio finished — clear the playing state.
      if (mounted && _replayingMessageId == messageId) {
        setState(() {
          _replayingMessageId = null;
        });
      }
    } catch (e) {
      DebugLog.log('TTS-ERR', 'replay: $e');
      if (mounted) {
        setState(() {
          _replayingMessageId = null;
          _replayLoading = false;
        });
      }
    }
  }

  void _toggleHistory() {
    setState(() => _showHistory = !_showHistory);
    if (_showHistory) {
      _historyAnimCtrl.forward();
    } else {
      _historyAnimCtrl.reverse();
    }
  }

  String _buildSystemPrompt({String? userInfo}) {
    if (_bareMode) return '/no_think';
    return BrainContext.build(
      userInfoMarkdown: userInfo ?? _profile.content,
      masterPromptOverride: _masterPrompt,
    );
  }

  /// Initializes reference library and user profile. No tools needed —
  /// the local model reads everything from the system prompt.
  Future<void> _initBrainTools() async {
    try {
      final support = await getApplicationSupportDirectory();
      _referencesDir = '${support.path}/references';
      final dir = Directory(_referencesDir);
      if (!await dir.exists()) await dir.create(recursive: true);

      // Master prompt: seeded once from code, editable live as Markdown.
      final masterFile = File('$_referencesDir/master.md');
      if (!await masterFile.exists()) await masterFile.writeAsString(masterPrompt);
      _masterPrompt = await masterFile.readAsString();

      // User profile
      final userFile = File('$_referencesDir/user.md');
      if (!await userFile.exists()) {
        await userFile.writeAsString(UserProfileFile.defaultTemplate);
      }
      _profile = UserProfileFile('$_referencesDir/user.md');
      await _profile.load();
      _speech.updateLanguagePair(_profile.languagePair);
    } catch (e) {
      DebugLog.log('BOOT', 'init failed: $e');
    }
  }

  static String _modeSeed(ChatMode m) => switch (m) {
        ChatMode.free => modeFreeBlock,
        ChatMode.roleplay => modeRoleplayBlock,
        ChatMode.learn => modeLearnBlock,
      };

  /// Reads the active mode's instruction file (edit-live, symmetric with
  /// master.md) and wraps it as `<mode:…>…</mode:…>`.
  Future<String> _readModeBody(ChatMode m) async {
    try {
      final f = File('$_referencesDir/modes/${m.wire}.md');
      if (await f.exists()) {
        final text = await f.readAsString();
        if (text.trim().isNotEmpty) return text.trim();
      }
    } catch (_) {}
    return _modeSeed(m);
  }

  Future<void> _loadModeBlockToField() async {
    final m = _mode;
    final body = await _readModeBody(m);
    _modeBlock = '<mode:${m.wire}>\n${body.trim()}\n</mode:${m.wire}>';
  }

  /// Applies a mode switch inline (buttons / spoken command / model flag).
  /// Leaving roleplay drops the active scene; entering roleplay offers to open
  /// a fresh scene on the next message.
  void _applyMode(ChatMode m) {
    if (m == _mode) {
      // Still honour an explicit "enter roleplay" press so it opens a scene.
      if (m == ChatMode.roleplay) _openRoleplaySceneNextTurn = true;
      return;
    }
    DebugLog.log('MODE', '${_mode.wire} → ${m.wire}');
    _brain.setCurrentMode(m.wire);
    if (_mode == ChatMode.roleplay && m != ChatMode.roleplay) {
      _activeScene = null;
      _pendingNextScene = null;
      _practicePreload = null;
      _pendingSceneProposal = null;
    }
    if (m == ChatMode.roleplay) {
      _pendingSceneProposal = null;
    }
    setState(() => _mode = m);
    _openRoleplaySceneNextTurn = m == ChatMode.roleplay;
    unawaited(_loadModeBlockToField());
  }

  /// A mode button (chooser or top bar) was tapped — the click IS the initiator:
  /// switch instantly and, when idle, have the AI open the mode with a real
  /// spoken reply (roleplay → introduces a scene from beat 1; learn → suggests
  /// a study target; free → greets).
  void _onModeChosen(ChatMode m) {
    if (m == _mode) return;
    _applyMode(m);
    if (m == ChatMode.roleplay) {
      _pendingModeOverride = ChatMode.roleplay;
    }
    if (_speakMode == SpeakMode.idle) {
      unawaited(_startModeIntro(m));
    }
  }

  /// Sends the app-initiated opener for [mode] as a HIDDEN user turn, so the
  /// AI replies (spoken + subtitle) without a fake bubble in the chat.
  Future<void> _startModeIntro(ChatMode m) async {
    final text = switch (m) {
      ChatMode.roleplay => 'ロールプレイを始めよう！',
      ChatMode.learn => '勉強を始めましょう！',
      ChatMode.free => 'こんにちは！',
    };
    DebugLog.log('MODE', 'intro «${m.wire}» sent');
    await _sendText(text, hidden: true);
  }

  /// Wraps a scene's roleplay block in an explicit "start from beat 1" opener,
  /// so the model always introduces the setting (never mid-action) and offers
  /// a different scenario.
  Future<String> _sceneStarterPreload(ReferenceFile scene) async {
    final block = await _referenceLibrary.roleplayBlock(scene);
    return '$block\n'
        '<instruction>The user has CHOSEN this scene (no proposal/approval '
        'needed). START the roleplay NOW: in character, open the scene from the '
        'FIRST beat — your first line introduces the setting (who you are, '
        'where you are, who the user is), then invite the user to begin. Do NOT '
        'ask for approval and do NOT mention other scenarios.</instruction>';
  }

  /// Approves the pending roleplay scene proposal ("はい / いいよ / the scene
  /// name / ok…").
  bool _isSceneApproval(String text, String? proposedSceneName) {
    if (looksLikeAcceptance(text)) return true;
    final name = proposedSceneName;
    if (name != null && name.trim().isNotEmpty && text.contains(name)) {
      return true;
    }
    const more = ['でいい', 'それで', 'やってみ', 'お願い', 'しよう', 'やろう', 'これで', 'スタート', '始めよう', 'はじめよう'];
    for (final w in more) {
      if (text.contains(w)) return true;
    }
    return false;
  }

  /// Declines or asks for ANOTHER scene ("いいえ / 別のがいい / 他の…").
  bool _isOtherSceneRequest(String text) {
    if (looksLikeRejection(text)) return true;
    const other = ['別', '他の', '他のが', 'もう一', '違う', 'different', 'another', 'ではなく'];
    for (final w in other) {
      if (text.contains(w)) return true;
    }
    return false;
  }

  ReferenceFile? _roleplayFile(String? name) {
    if (name == null) return null;
    final t = name.trim().toLowerCase();
    for (final f in _referenceLibrary.roleplayFiles) {
      if (f.name.toLowerCase() == t) return f;
    }
    return null;
  }

  static const _sceneKeywords = {
    'cafe_barista': ['カフェ', '喫茶', 'cafe', 'コーヒー', '店員'],
    'shopping_clothes': ['服', '買い物', 'ショッピング', 'shop', 'clothes'],
    'ask_directions': ['道', '案内', '方向', 'directions', '地図', '迷'],
  };

  /// Picks the scene the user explicitly names in [text] ("カフェでやろう",
  /// "cafe", "服屋…") by matching the roleplay name or spoke keywords.
  ReferenceFile? _sceneForText(String text) {
    final t = text.trim().toLowerCase();
    for (final f in _referenceLibrary.roleplayFiles) {
      if (t.contains(f.name.toLowerCase())) return f;
    }
    for (final entry in _sceneKeywords.entries) {
      for (final kw in entry.value) {
        if (t.contains(kw)) {
          for (final f in _referenceLibrary.roleplayFiles) {
            if (f.name == entry.key) return f;
          }
        }
      }
    }
    return null;
  }

  /// Restores the session's last mode from its stored assistant turns.
  void _restoreModeFromTurns() {
    for (final t in _sessionStore.turns) {
      final m = ChatMode.fromWire(t.mode);
      if (m != null) _mode = m;
    }
    unawaited(_loadModeBlockToField());
  }

  /// "Drill these mistakes" on the summary card: switch to learn mode so the
  /// teacher drills the banked mistakes (they were auto-fed from this summary).
  void _drillMistakes() {
    _summaryDismissed = true;
    _applyMode(ChatMode.learn);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Study mode — let\'s drill your mistakes.')),
      );
    }
  }

  Future<void> _applyMemory({bool overCap = false}) async {
    if (!overCap) return;
    final epoch = _sessionEpoch;
    try {
      _brain.setSystemPrompt(_buildSystemPrompt());
      if (mounted) setState(() => _compacting = true);
      try {
        final compactor = Compactor(client: _brain.client);
        if (epoch != _sessionEpoch) return;
//        await compactor.compactUserFile(_profile);
        if (epoch != _sessionEpoch) return;
        _brain.setSystemPrompt(_buildSystemPrompt());
      } finally {
        if (mounted && epoch == _sessionEpoch) {
          setState(() => _compacting = false);
        }
      }
    } catch (e) {
      DebugLog.log('COMPACT-ERROR', 'profile: $e');
    }
  }

  /// Builds a UI message from a stored turn. Assistant turns are enriched with
  /// the parsed structured metadata (re-parsed from `raw`) when it matches the
  /// stored spoken text; otherwise they render as plain text (graceful degrade
  /// for legacy/sloppy transcripts — the UI never breaks without the JSON).
  ChatMessage _messageFromTurn(StoredTurn t) {
    StructuredReply? structured;
    if (t.isAssistant && t.raw != null) {
      try {
        final parsed = parseStructuredReply(t.raw!);
        if (parsed.speechText.trim().isNotEmpty &&
            parsed.speechText.trim() == t.text.trim()) {
          structured = parsed;
        }
      } catch (_) {}
    }
    return ChatMessage(
      role: t.isAssistant ? MessageRole.assistant : MessageRole.user,
      text: cleanSpeechText(t.text),
      meta: t.meta,
      structured: structured,
      sceneReport: t.sceneReport,
      sentences: SentenceSplitter.split(t.text),
      timestamp: t.timestamp,
      mode: t.mode,
    );
  }

  /// After a session reload, rebuild the interactive scene-review state from
  /// any persisted report (the newest one wins), so accept/decline works again
  /// and the summary card can reappear after a restart.
  void _restoreSceneStateFromTurns() {
    for (final t in _sessionStore.turns) {
      if (!t.hasSceneReport) continue;
      _lastSceneReport = t.sceneReport;
      _lastReviewedScene = t.sceneName;
      _pendingNextScene = t.sceneReport?.nextScene;
      _summaryDismissed = false;
    }
  }

  /// Post-scene review ("autopsy"): after an `end_of_scene` turn, ask the model
  /// for a short spoken wrap-up + error list + next-scene proposal. The wrap
  /// and proposal are spoken via TTS; errors are stored for the (future) UI and
  /// never spoken.
  Future<void> _runSceneReview({required String sceneName}) async {
    if (_reviewBusy || !mounted) return;
    _reviewBusy = true;
    try {
      if (_lastReviewedScene == sceneName) return;
      final turns = _sessionStore.turns;
      final report = await SceneReviewer(client: _brain.client).review(
        sceneName: sceneName,
        turns: turns,
        availableScenes:
            _referenceLibrary.roleplayFiles.map((f) => f.name).toList(),
      );
      if (report == null || !mounted) return;
      _lastSceneReport = report;
      _lastReviewedScene = sceneName;
      _pendingNextScene = report.nextScene;

      // Feed the review's mistakes into the study bank automatically, so a
      // "drill these mistakes" handoff and any later learn session have them.
      final bank = _mistakeBank;
      if (bank != null && report.hasErrors) {
        // for (final e in report.errors) {
        //   bank.add(MistakeEntry(
        //     said: e.said,
        //     shouldSay: e.shouldSay,
        //     why: e.why,
        //     topic: e.topic,
        //   ));
        // }
        // await bank.save();
      }

      final spoken =
          '${report.spokenWrap} ${report.nextProposal ?? ''}'.trim();
      if (spoken.isEmpty) {
        setState(() => _summaryDismissed = false);
        return;
      }
      if (!mounted) return;
      final reviewMessage = ChatMessage(
        role: MessageRole.assistant,
        text: spoken,
        sentences: SentenceSplitter.split(spoken),
      );
      // Surface the review message + subtitles exactly when its audio starts.
      await _speech.speakStreamed(spoken, onFirstAudio: () {
        if (!mounted) return;
        setState(() {
          _messages.add(reviewMessage);
          _subtitleSentences = reviewMessage.sentences ?? const [];
          _replyEpoch++;
          _cannedReplies = const [];
          _summaryDismissed = false;
        });
      });
      await _sessionStore.append(
        StoredTurn(
          role: 'assistant',
          text: spoken,
          sceneName: sceneName,
          sceneReport: report,
          mode: _mode.wire,
        ),
      );
    } catch (e) {
      DebugLog.log('SCENE-REVIEW', 'failed: $e');
    } finally {
      _reviewBusy = false;
    }
  }

  /// Session compaction: triggered when the assembled context is about to
  /// outgrow the budget. Runs invisibly to the user; a separate dev-only
  /// spinner shows activity in this build.
  /// Token-aware session compaction trigger. Compacts when the whole assembled
  /// request (system prompt + transcript + the optional next user message)
  /// approaches the active model's usable window. After compacting, the
  /// session is restored to its checkpoint context, so the next turn is
  /// automatically served the compacted background — "auto-continue".
  Future<void> _maybeCompactSession([String? pendingText]) async {
    // Compaction disabled for simplified mode.
  }

  int _activeContextTokens() => 0;

  void _resetSession() {
    _sessionEpoch++;
    _brain.reset();
    _sessionId =
        's${DateTime.now().millisecondsSinceEpoch}';
    DebugLog.log('SESSION-NEW', '«$_sessionId»');
    _sessionStore = SessionStore(_storage, _sessionId);
    unawaited(_speech.clearReplayAudio());
setState(() {
      _messages.clear();
      _speakMode = SpeakMode.idle;
      _statusText = 'Tap to speak';
      _showHistory = false;
      _replayingReply = false;
      _lastSceneReport = null;
      _summaryDismissed = true;
      _practicePreload = null;
      _pendingNextScene = null;
      _lastReviewedScene = null;
      _cannedReplies = const [];
      _subtitleSentences = const [];
      _awaitingUserTurn = false;
      _mode = ChatMode.free;
      _pendingModeOverride = null;
      _openRoleplaySceneNextTurn = false;
      _pendingSceneProposal = null;
    });
    _historyAnimCtrl.reverse();
  }

  /// Flush the user: deletes all memory and session files, keeps config +
  /// master prompt + models, and starts fresh as if the app just launched.
  Future<void> _flushUser() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset everything?'),
        content: const Text(
          'This deletes all saved conversations, your profile and learning '
          'memory. The app returns to a fresh first-launch state. This cannot '
          'be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      // Invalidate any in-flight background compaction/profile rewrite first,
      // so their post-await steps can never touch the reset state.
      _sessionEpoch++;
      DebugLog.log('FLUSH-START', 'root=${_storage.path} (sessions + memory)');
      await _storage.flushUser();
      // Reset memory: user.md returns to the fresh template. The master prompt,
      // skills and data files are untouched.
      await _profile.reset();
      _brain.reset();
      _brain.setSystemPrompt(_buildSystemPrompt());
      _sessionId = 'main';
      _sessionStore = SessionStore(_storage, _sessionId);
      await _sessionStore.load();
      await _speech.clearReplayAudio();
      if (mounted) {
        setState(() {
          _messages.clear();
          _speakMode = SpeakMode.idle;
          _statusText = 'Tap to speak';
          _showHistory = false;
          _replayingReply = false;
          _lastSceneReport = null;
          _summaryDismissed = true;
          _practicePreload = null;
          _pendingNextScene = null;
          _lastReviewedScene = null;
          _cannedReplies = const [];
          _subtitleSentences = const [];
          _awaitingUserTurn = false;
          _mode = ChatMode.free;
          _pendingModeOverride = null;
          _openRoleplaySceneNextTurn = false;
      _pendingSceneProposal = null;
        });
        _historyAnimCtrl.reverse();
      }
      if (!mounted) return;
      DebugLog.log('FLUSH-DONE', 'fresh session=«$_sessionId»');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Everything reset to a fresh start.')),
      );
    } catch (e) {
      DebugLog.log('FLUSH-ERR', '$e');
    }
  }

  Future<void> _onMenuSelected(String value) async {
    switch (value) {
      case 'compact':
        await _compactNow();
      case 'provider':
        await _openProviderPicker();
      case 'providers':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ProviderSettingsPage(store: _providerStore)),
        );
        // Reconfigure brain with active provider.
        final activeProv = _providerStore.activeProvider;
        if (activeProv != null && _provider == _providerOnline) {
          _brain.client.configureProvider(activeProv);
        }
      case 'ctx':
        await _openCtxDialog();
      case 'level':
        await _openLevelDialog();
      case 'spinner':
        await _toggleDevSpinner();
      case 'reset':
        await _flushUser();
    }
  }

  bool _isFreeTierError(Object e) {
    final s = e.toString();
    return s.contains('FreeTierError') ||
        s.contains('can only be used from within OpenCode') ||
        s.contains('Free usage exceeded');
  }

  Future<void> _openApiKeyDialog() async {
    if (!mounted) return;
    final ctrl = TextEditingController(text: _opencodeApiKey ?? '');
    final saved = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('OpenCode Zen API key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
                'Free models (big-pickle etc) now require opencode.ai/auth. Paste your Zen API key. Stored locally in config.json. Leave empty to clear.'),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(
                hintText: 'opencode_...',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              obscureText: true,
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Save')),
        ],
      ),
    );
    if (saved == null) return;
    final trimmed = saved.trim();
    if (trimmed.isEmpty) {
      _opencodeApiKey = null;
      await _writeConfig(clearApiKey: true);
      _brain.client.apiKey = null;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('API key cleared.')));
      }
    } else {
      _opencodeApiKey = trimmed;
      await _writeConfig(opencodeApiKey: trimmed);
      _brain.client.apiKey = trimmed;
      if (_provider == _providerOnline && mounted) {
        setState(() => _modelLoadStatus = 'Saved — reconnecting…');
        _brain.client.apiKey = trimmed;
        await _useOnlineProvider();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('API key saved. Reconnected.')));
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('API key saved.')));
      }
    }
  }

  Future<void> _compactNow() async {
    // Compaction disabled for simplified mode.
  }

  Future<void> _toggleDevSpinner() async {
    setState(() => _showCompacting = !_showCompacting);
    await _writeConfig(devShowCompacting: _showCompacting);
  }

  /// Local context-window slider. Persists to config; restarts the local server
  /// if it is active so the new window applies immediately.
  Future<void> _openCtxDialog() async {
    if (!mounted) return;
    var value = _ctxTokens.toDouble();
    final chosen = await showDialog<double>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Local context window'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'How many tokens of context the local model keeps in memory. '
                'Bigger = more conversation remembered (KV is compressed, so 16k '
                'costs ~0.55 GB and 32k ~1.1 GB). Applies on restart; if the '
                'local provider is active it restarts now.',
              ),
              const SizedBox(height: 12),
              Text('${value.round()} tokens',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              Slider(
                value: value,
                min: _ctxMin.toDouble(),
                max: _ctxMax.toDouble(),
                divisions: (_ctxMax - _ctxMin) ~/ 512,
                label: '${value.round()}',
                onChanged: (v) => setDialogState(() => value = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, value),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    final tokens = chosen.round();
    if (tokens == _ctxTokens) return;
    setState(() => _ctxTokens = tokens);
    await _writeConfig(ctxTokens: tokens);
    DebugLog.log('CONFIG', 'ctx_tokens=$tokens');
    if (_provider == _providerLocal && _localLlm.isRunning) {
      // Restart the local server so the new window takes effect right away.
      await _restartLocal();
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Context window set to $tokens tokens.')),
      );
    }
  }

  Future<void> _restartLocal() async {
    try {
      await _localLlm.stop();
      if (mounted) setState(() => _brainReady = false);
      await _startLocalProvider();
    } catch (e) {
      DebugLog.log('LLM-ENGINE', 'context restart failed: $e');
    }
  }

  /// User's language level (0..3) — updates `user.md` and reloads the system
  /// prompt (CEFR constraints) so replies adapt on the next message.
  Future<void> _openLevelDialog() async {
    if (!mounted) return;
    final chosen = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Language level'),
        children: [
          for (var l = 0; l <= 3; l++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, l),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  '$l — ${['Very beginner', 'Basic (≈A1–A2)', 'Good, not fluent (≈B1)', 'Fluent (≈B2+)'][l]}',
                ),
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    await _profile.setLevel(chosen);
    _brain.setSystemPrompt(_buildSystemPrompt());
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Level set to $chosen (${cefrBlockFor(chosen).substring(0, 20)}…).')),
      );
    }
  }

  /// Offers a Local/Online provider picker and applies the choice on the fly.
  Future<void> _openProviderPicker() async {
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    final selected = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('AI provider'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, _providerOnline),
            child: Row(
              children: [
                Icon(Icons.cloud_outlined,
                    color: _provider == _providerOnline
                        ? cs.primary
                        : cs.outline),
                const SizedBox(width: 12),
                const Text('Online (OpenCode, cloud)'),
                if (_provider == _providerOnline)
                  Icon(Icons.check, size: 18, color: cs.primary),
              ],
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, _providerLocal),
            child: Row(
              children: [
                Icon(Icons.memory_outlined,
                    color: _provider == _providerLocal
                        ? cs.primary
                        : cs.outline),
                const SizedBox(width: 12),
                const Text('Local (Gemma, offline)'),
                if (_provider == _providerLocal)
                  Icon(Icons.check, size: 18, color: cs.primary),
              ],
            ),
          ),
        ],
      ),
    );
    if (selected == null || !mounted || selected == _provider) return;
    await _switchProvider(selected);
  }

  /// Switches the active provider without touching the conversation or memory
  /// (both are shared). Stops the local server when going online; starts it
  /// (loading the model) when going local.
  Future<void> _switchProvider(String next) async {
    _provider = next;
    await _writeConfig(provider: next);
    if (next == _providerOnline) {
      _localLlm.stop();
      _brainReady = false;
      if (mounted) setState(() {});
      await _useOnlineProvider();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Switched to Online AI.')),
        );
      }
    } else {
      _brainReady = false;
      if (mounted) setState(() {});
      await _startLocalProvider();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Switched to Local AI (Gemma).')),
        );
      }
    }
  }

  Future<void> _openSessions() async {
    final ids = _storage.sessionIds();
    if (!mounted) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => _buildSessionsSheet(ctx, ids),
    );
    if (selected != null && mounted) {
      if (selected == '__new__') {
        _resetSession();
      } else if (selected == '__flush__') {
        await _flushUser();
      } else if (selected.startsWith('__del__')) {
        await _deleteSession(selected.substring('__del__'.length));
      } else {
        await _switchToSession(selected);
      }
    }
  }

  Widget _buildSessionsSheet(BuildContext ctx, List<String> ids) {
    final cs = Theme.of(ctx).colorScheme;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            leading: const Icon(Icons.add_comment_outlined),
            title: const Text('New conversation'),
            onTap: () => Navigator.pop(ctx, '__new__'),
          ),
          const Divider(height: 1),
          for (final id in ids)
            ListTile(
              leading: Icon(Icons.forum_outlined, color: cs.primary),
              title: Text(
                id == 'main' ? 'Main conversation' : id,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                _sessionId == id ? 'Current session' : 'Tap to switch',
                style: TextStyle(fontSize: 12, color: cs.outline),
              ),
              onTap: () => Navigator.pop(ctx, id),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => Navigator.pop(ctx, '__del__$id'),
              ),
            ),
          if (ids.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  'No saved conversations yet.',
                  style: TextStyle(color: cs.outline),
                ),
              ),
            ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.delete_sweep_outlined),
            title: const Text('Reset everything…'),
            onTap: () => Navigator.pop(ctx, '__flush__'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteSession(String id) async {
    try {
      final f = _storage.sessionTranscript(id);
      if (await f.exists()) await f.delete();
      final cf = _storage.sessionContextFile(id);
      if (await cf.exists()) await cf.delete();
      DebugLog.log('SESSION-DELETE', '«$id»');
      if (id == _sessionId) _resetSession();
    } catch (e) {
      DebugLog.log('SESSION-ERR', 'delete: $e');
    }
  }

  Future<void> _switchToSession(String id) async {
    _sessionEpoch++;
    _sessionId = id;
    _sessionStore = SessionStore(_storage, id);
    await _sessionStore.load();
    _brain.reset();
    DebugLog.log('SESSION-SWITCH', '«$id» turns=${_sessionStore.turns.length}');

    final ctx = await _storage.readJson(_storage.sessionContextFile(id));
    if (ctx != null) {
      final summaries = (ctx['summaries'] is List)
          ? (ctx['summaries'] as List).whereType<String>().toList()
          : const <String>[];
      final recent = (ctx['recentTurns'] is List)
          ? (ctx['recentTurns'] as List)
              .whereType<Map>()
              .map((e) => e.cast<String, dynamic>())
              .toList()
          : const <Map<String, dynamic>>[];
      _brain.restoreContext(recent);
      DebugLog.log(
        'COMPACT-RESTORE',
        '«$id» summaries=${summaries.length} recent=${recent.length}',
      );
    }

    final msgs = <ChatMessage>[];
    for (final t in _sessionStore.turns) {
      msgs.add(_messageFromTurn(t));
    }
    _restoreSceneStateFromTurns();
    _restoreModeFromTurns();
    await _speech.clearReplayAudio();
    if (mounted) {
      // Subtitle the last assistant message of the session after a switch.
      ChatMessage? lastAssistant;
      for (final m in msgs.reversed) {
        if (m.isAssistant) {
          lastAssistant = m;
          break;
        }
      }
      setState(() {
        _messages
          ..clear()
          ..addAll(msgs);
        _showHistory = false;
        _replayingReply = false;
        _cannedReplies = const [];
        _subtitleSentences = lastAssistant?.sentences ?? const [];
        _awaitingUserTurn = false;
      });
      _historyAnimCtrl.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFF8F9FA), Color(0xFFFFFFFF)],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  _buildAppBar(cs),
                  Expanded(child: _buildMainContent(cs)),
                  const SizedBox(height: 10),
                ],
              ),
              if (_showHistory)
                SlideTransition(
                  position: _historySlide,
                  child: GestureDetector(
                    onVerticalDragEnd: (d) {
                      if (d.primaryVelocity != null && d.primaryVelocity! > 300) {
                        _toggleHistory();
                      }
                    },
                    child: ChatHistoryView(
                      messages: _messages,
                      onReplay: _handleReplay,
                      onClose: _toggleHistory,
                      replayingMessageId: _replayingMessageId,
                      replayLoading: _replayLoading,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAppBar(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Row(
        children: [
          IconButton(
            onPressed: _messages.isNotEmpty ? _toggleHistory : null,
            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
          ),
          const SizedBox(width: 8),
          Text(
            'Kotoba',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF2D3748),
              letterSpacing: -0.5,
            ),
          ),
          const Spacer(),
          IconButton(
            onPressed: _openSessions,
            tooltip: 'Conversations',
            icon: const Icon(Icons.forum_outlined, size: 20),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, size: 20),
            onSelected: _onMenuSelected,
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'compact',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.compress_rounded),
                  title: Text('Compact now'),
                ),
              ),
              PopupMenuItem(
                value: 'provider',
                child: ListTile(
                  dense: true,
                  leading: Icon(
                      _provider == _providerOnline
                          ? Icons.cloud_outlined
                          : Icons.memory_outlined,
                      size: 20),
                  title: Text(
                      'Provider: ${_provider == _providerOnline ? 'Online' : 'Local'}'),
                ),
              ),
              if (_provider == _providerOnline)
                PopupMenuItem(
                  value: 'providers',
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.tune, size: 20),
                    title: Text(_providerStore.activeProvider != null
                        ? 'LLM: ${_providerStore.activeProvider!.name}'
                        : 'Configure LLM provider'),
                  ),
                ),
              PopupMenuItem(
                value: 'ctx',
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.memory_outlined, size: 20),
                  title: Text('Local context: $_ctxTokens tokens'),
                ),
              ),
              PopupMenuItem(
                value: 'level',
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.signal_cellular_alt, size: 20),
                  title: Text('Level: ${_profile.level()}'),
                ),
              ),
              CheckedPopupMenuItem(
                value: 'spinner',
                checked: _showCompacting,
                child: const ListTile(
                  dense: true,
                  leading: Icon(Icons.bug_report_outlined),
                  title: Text('Show dev spinner'),
                ),
              ),
              const PopupMenuItem(
                value: 'reset',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.delete_sweep_outlined),
                  title: Text('Reset everything'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMainContent(ColorScheme cs) {
    if (!_brainReady) {
      return _buildModelLoading(cs);
    }

    if (_messages.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 6),
            _buildStatusPill(cs),
            if (_showCompacting && _compacting) ...[
              const SizedBox(height: 8),
              _buildCompactingIndicator(cs),
            ],
            const Spacer(flex: 1),
            Center(
              child: ModeChooser(onChoose: _onModeChosen),
            ),
            const Spacer(flex: 1),
            Center(
              child: SpeakButton(
                mode: _speakMode,
                onTap: _handleTap,
                size: 112,
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    }

    // The most recent user message is always visible — it is what the current
    // reply answers.
    ChatMessage? lastUser;
    for (final m in _messages.reversed) {
      if (m.isUser) {
        lastUser = m;
        break;
      }
    }
    final showSummary =
        _lastSceneReport != null && !_summaryDismissed;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 6),
          _buildStatusPill(cs),
          if (_showCompacting && _compacting) ...[
            const SizedBox(height: 8),
            _buildCompactingIndicator(cs),
          ],
          const SizedBox(height: 8),
          Center(
            child: ModeBar(mode: _mode, onMode: _onModeChosen),
          ),
          const SizedBox(height: 10),
          _buildActionRow(cs),
          const Spacer(flex: 2),
          if (showSummary) ...[
            Center(
              child: SceneSummaryCard(
                report: _lastSceneReport!,
                onPractice: _practiceSelectedScene,
                onDismiss: _dismissSummary,
                onDrill: _drillMistakes,
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (lastUser != null && !_awaitingUserTurn) ...[
            Center(
              child: UserTurnCard(
                key: ValueKey('user-${lastUser.id}'),
                text: lastUser.text,
                structured: lastUser.structured,
              ),
            ),
            const SizedBox(height: 14),
          ],
          Center(
            child: ReplySubtitles(
              replyId: 'reply-$_replyEpoch',
              sentences: _subtitleSentences,
              progress: _speech.playbackProgress,
              height: 200,
              maxWidth: MediaQuery.of(context).size.width * 0.72,
            ),
          ),
          const Spacer(flex: 1),
          if (_cannedReplies.isNotEmpty) ...[
            Center(
              child: SuggestedReplies(
                replies: _cannedReplies,
                onSelect: _handleSuggestionTap,
              ),
            ),
            const SizedBox(height: 14),
          ],
          Center(
            child: SpeakButton(
              mode: _speakMode,
              onTap: _handleTap,
              size: 112,
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// "Practice" on the scene summary card: queue the proposed scene so the next
  /// user message is served its beats (no synthetic message is inserted).
  Future<void> _practiceSelectedScene() async {
    final scene = _lastSceneReport?.nextScene;
    if (scene == null) return;
    ReferenceFile? file;
    for (final f in _referenceLibrary.roleplayFiles) {
      if (f.name == scene) {
        file = f;
        break;
      }
    }
    if (file == null) return;
    final preload = await _sceneStarterPreload(file);
    if (!mounted) return;
    setState(() {
      _summaryDismissed = true;
      _pendingNextScene = null;
      _practicePreload = preload;
      _activeScene = scene;
    });
    DebugLog.log('SCENE', 'practice approved → «$scene» on next message');
  }

  void _dismissSummary() {
    setState(() {
      _summaryDismissed = true;
      _pendingNextScene = null;
      _practicePreload = null;
    });
  }

  /// A suggested-reply chip was tapped: send it through the exact same
  /// pipeline as spoken input (the chip becomes the user's message).
  Future<void> _handleSuggestionTap(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    setState(() => _cannedReplies = const []);
    await _sendText(trimmed);
  }

  /// Row that sits above the speak button with the replay/stop circle and
  /// the "Tap to see conversation" hint, so the whole bottom of the screen
  /// stays free for the text.
  Widget _buildActionRow(ColorScheme cs) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (_speech.hasReplayAudio) ...[
          _buildReplayButton(cs),
          const SizedBox(width: 16),
        ],
        GestureDetector(
          onTap: _toggleHistory,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.chat_bubble_outline_rounded,
                size: 15,
                color: cs.primary.withValues(alpha: 0.6),
              ),
              const SizedBox(width: 6),
              Text(
                'Tap to see conversation',
                style: TextStyle(
                  color: cs.primary.withValues(alpha: 0.6),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Circular replay/stop toggle for the last reply shown on the main page.
  Widget _buildReplayButton(ColorScheme cs) {
    return InkWell(
      onTap: _handleReplyReplay,
      customBorder: const CircleBorder(),
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(
          _replayingReply ? Icons.stop_rounded : Icons.replay_rounded,
          size: 22,
          color: cs.primary,
        ),
      ),
    );
  }

  /// Plays the saved audio of the last reply (no regeneration).
  Future<void> _handleReplyReplay() async {
    if (_replayingReply) {
      await _speech.stopStreaming();
      if (mounted) setState(() => _replayingReply = false);
      return;
    }
    if (!_speech.hasReplayAudio) return;
    setState(() => _replayingReply = true);
    await _speech.replayLast();
    if (mounted && _replayingReply) setState(() => _replayingReply = false);
  }

  /// Dev-only indicator (removed later via the `dev_show_compacting` config
  /// flag): a small separate spinner, never part of the chat or the text.
  Widget _buildCompactingIndicator(ColorScheme cs) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: cs.tertiary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(100),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Text(
              'Compacting…',
              style: TextStyle(
                color: cs.tertiary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModelLoading(ColorScheme cs) {
    // Special loading state: the big speak button is visible but disabled and
    // dimmed; recording and the other chat controls stay inactive until the AI
    // is warmed up. Only the app bar (settings) remains usable, so a model that
    // never loads can always be switched away from.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          const SizedBox(height: 6),
          _buildStatusPill(cs),
          const Spacer(flex: 2),
          Opacity(
            opacity: 0.45,
            child: SpeakButton(
              mode: SpeakMode.idle,
              onTap: () {}, // disabled: _brainReady guards recording
              size: 112,
            ),
          ),
          const Spacer(flex: 1),
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _modelLoadStatus,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: cs.onSurface,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'AI is warming up. Settings stay available — switch the '
                    'provider if you like.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: cs.outline.withValues(alpha: 0.75),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(flex: 1),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildStatusPill(ColorScheme cs) {
    Color bg;
    IconData icon;
    Color fg;
    switch (_speakMode) {
      case SpeakMode.recording:
        bg = const Color(0xFFEF4444).withValues(alpha: 0.08);
        icon = Icons.mic_rounded;
        fg = const Color(0xFFEF4444);
        break;
      case SpeakMode.thinking:
        bg = const Color(0xFF4F46E5).withValues(alpha: 0.08);
        icon = Icons.psychology_alt_rounded;
        fg = const Color(0xFF4F46E5);
        break;
      case SpeakMode.playing:
        bg = const Color(0xFF10B981).withValues(alpha: 0.08);
        icon = Icons.volume_up_rounded;
        fg = const Color(0xFF10B981);
        break;
      default:
        bg = const Color(0xFFF3F4F6);
        icon = Icons.touch_app_rounded;
        fg = const Color(0xFF718096);
    }

    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 6),
            Text(
              _statusText,
              style: TextStyle(
                color: fg,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}