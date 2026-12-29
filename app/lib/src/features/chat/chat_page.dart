import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../lookup/dictionary_data.dart';
import '../lookup/dictionary_importer.dart';
import '../lookup/dictionary_locator.dart';
import '../lookup/dictionary_store.dart';
import '../lookup/fuzzy.dart';
import '../lookup/lookup_engine.dart';
import '../lookup/google_lookup.dart';
import '../lookup/llm_lookup.dart';
import '../lookup/google_translation.dart';
import '../lookup/popup_placement.dart';
import '../lookup/word_lookup_popup.dart';
import '../lookup/word_resolver.dart';
import 'explain_bubble.dart';
import 'fixed_bottom_chat_layout.dart';
import 'how_to_say_popup.dart';
import '../srs/deck_page.dart';
import 'settings_entries_page.dart';
import '../srs/srs_card.dart';
import '../srs/srs_store.dart';

import '../../core/brain/brain.dart';
import '../../core/brain/context/brain_context.dart';
import '../../core/brain/context_budget.dart';
import '../../core/brain/correction_gate.dart';
import '../../core/brain/explain_reply.dart';
import '../../core/brain/how_to_say_reply.dart';
import '../../core/lang/language_pack.dart';
import '../../core/lang/lookup_backend.dart';
import '../../core/lang/pack_seed.dart';
import '../../core/lang/pair_config.dart';
import '../../core/stt/language_pair.dart';
import '../../core/lang/pack_checks.dart';
import '../../core/lang/pack_activation.dart' show PackActivation, kLevelsFile;
import '../../core/lang/pack_content.dart';
import '../../core/lang/pack_resolver.dart';
import '../../core/lang/pair_registry.dart';
import '../../core/lang/pack_store.dart';
import '../../core/platform/app_platform.dart';
import '../../core/brain/llm_client.dart';
import '../../core/brain/lookup_reply.dart';
import '../../core/brain/prompts/word_lookup_prompt.dart';
import '../../core/brain/prompts/how_to_say_prompt.dart';
import '../../core/brain/memory/user_profile_file.dart';
import '../../core/brain/mode.dart';
import '../../core/brain/output/json_reply.dart';
import '../../core/brain/prompts/level_prompt.dart';
import '../../core/brain/prompts/personality_prompt.dart';
import '../../core/brain/prompts/prompts.dart';
import '../../core/brain/roleplay/roleplay_mode.dart';
import '../../core/brain/topic/topic.dart';
import '../../core/brain/roleplay/roleplay_tools.dart';
import '../../core/brain/roleplay/scenario.dart';
import '../../core/brain/session/session_open.dart';
import '../../core/brain/session/session_store.dart';
import '../../core/brain/correct_reply.dart';
import '../../core/brain/suggest_reply.dart';
import '../../core/brain/tool_harness.dart';
import '../../core/brain/translate_reply.dart';
import '../../core/text/diff_words.dart';
import '../../core/brain/warmup.dart';
import '../../core/debug/debug_log.dart';
import '../../core/storage/app_paths.dart';
import '../../core/storage/app_paths_flutter.dart';
import '../../core/llm/android_local_llm_service.dart';
import '../../core/llm/local_llm_service.dart';
import '../../core/llm/local_model.dart';
import '../../core/personality/personality_store.dart';
import '../../core/models/model_downloader.dart';
import '../../core/models/stt_model_catalog.dart';
import '../../core/models/tts_model_catalog.dart';
import '../../core/llm/provider_store.dart';
import '../../core/speech/speech_service.dart';
import '../../core/speech/edge_tts_client.dart';
import '../../core/speech/voice_bank.dart';
import '../../core/speech/voice_catalog.dart';
import '../../core/storage/app_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../core/text/wire_clean.dart';
import 'app_toast.dart';
import 'appearance_settings_page.dart';
import 'llm_settings_page.dart';
import 'personality_settings_page.dart';
import 'level_picker_page.dart';
import 'pair_picker_page.dart';
import 'chat_history.dart';
import 'count_badge.dart';
import 'about_page.dart';
import 'message.dart';
import 'mistake_store.dart';
import 'mistakes_page.dart';
import 'mode_chooser.dart';
import 'online_voice_preview.dart';
import 'reply_subtitle.dart';
import 'sentence_split.dart';
import 'speak_button.dart';
import 'suggested_replies.dart';
import 'tts_settings_page.dart';
import 'voice_preview.dart';
import 'dictation_settings_page.dart';
import 'user_turn_card.dart';

/// Kotoba — a language-learning speaking partner.
///
/// Simplified pipeline: user speaks (or types) → brain (LLM) → spoken + subtitled
/// reply with suggested-reply chips. One mode (free), one editable master prompt
/// read from `references/master.md` on every turn. No modes, no scene/roleplay,
/// no injection blocks, no tools, no mistake bank, no compaction.
class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    this.storageRoot,
    this.bootLlm = true,
    this.paths,
    this.settingsEpoch,
    this.onServicesReady,
    this.onLookupResolverChanged,
    this.onGlobalSettingsOpener,
    this.onContentInsetChanged,
    this.onOverlayOpenChanged,
  });

  /// Data root. Null in the app (the real XDG dir); tests inject a temp dir so
  /// boot — which now *opens the latest session* — is exercised against fixture
  /// data instead of the user's own chats.
  final String? storageRoot;

  /// Injected in tests so model downloads land in a temp directory rather than
  /// the developer's own `~/.local/share`. Null in the app.
  final AppPaths? paths;

  /// Set by `Startup`. Bumped by Reset so the gate re-evaluates immediately.
  final ValueNotifier<int>? settingsEpoch;

  /// Whether to start/warm the LLM on open. Only tests turn this off: booting
  /// spawns a real llama-server, which no unit test should do — and the boot
  /// behaviour these tests cover (opening the latest session, restoring its
  /// context) happens before the LLM is even involved.
  @visibleForTesting
  final bool bootLlm;

  /// Published once, at construction, so a top-level mini app can reuse the
  /// ALREADY-BOOTED LLM client and speech service instead of starting a second
  /// engine. Both objects are mutated in place by provider/settings switches,
  /// so a single hand-off is enough. Optional: nothing changes when absent.
  final void Function(LlmClient client, SpeechService speech)? onServicesReady;

  /// Publishes the active-pair lookup resolver whenever the pair/config
  /// rebuilds it, so miniapps (CustomDrill) can reuse the exact same
  /// dictionary / API / LLM lookup stack and popup as the main app.
  final ValueChanged<WordResolver?>? onLookupResolverChanged;

  /// Publishes the horizontal width consumed by the left rail (0 when hidden)
  /// so the floating Chat | TextTutor switch can centre over the main pane
  /// without reserving any dead space on the right.
  final ValueChanged<double>? onContentInsetChanged;

  /// Tells the shell when the drawer or settings popup is open so the floating
  /// mode switcher can hide instead of covering them.
  final ValueChanged<bool>? onOverlayOpenChanged;

  /// The shell hands ChatPage's own global settings entries to other miniapps
  /// so they can open the exact same settings without duplicating any wiring.
  final ValueChanged<Future<void> Function()>? onGlobalSettingsOpener;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const double _railWidth = 52;
  bool _drawerOpen = false;
  bool _settingsMenuOpen = false;
  final _messages = <ChatMessage>[];
  final _inputController = TextEditingController();
  final _inputFocus = FocusNode();

  late final Brain _brain;
  late final SpeechService _speech;
  late AppStorage _storage;
  late AppPaths _paths;
  UserProfileFile _profile = UserProfileFile('');

  /// Created in `initState` so it always exists — a provider switch or a dispose
  /// can happen before boot finishes, and a `late` field read then throws.
  late final LocalLlmService _localLlm;

  /// Android's in-process LiteRT-LM engine. Desktop never starts it; the
  /// desktop path stays `_localLlm` (llama.cpp/GGUF).
  final AndroidLocalLlmService _androidLlm = AndroidLocalLlmService();
  late ProviderStore _providerStore;
  late PersonalityStore _personalityStore;
  bool _settingsReady = false;

  late String _sessionId;
  late SessionStore _sessionStore;

  /// Where reference files live. Only `master.md` (the editable master prompt)
  /// and `user.md` (the target/native language pair for the STT cascade) are
  /// read anymore.
  late String _referencesDir;

  /// Loaded from `references/master.md` on every turn (edit live, no rebuild);
  /// falls back to the compiled const seed when the file is absent.
  String _masterPrompt = masterPrompt;

  /// Loaded from `references/suggest.md` on every turn (edit live, no rebuild);
  /// the system prompt for the LLM-B suggestion chip. Falls back to the seed.
  String _suggestPrompt = suggestPrompt;

  /// Loaded from `references/translate.md` on every translate tap (edit live,
  /// no rebuild); the system prompt for the LLM-C hidden translate tool (the
  /// visual-only "Japanese parts → English" flip). Falls back to the seed.
  String _translatePrompt = translatePrompt;

  /// Loaded from `references/explain.md` on every turn (edit live, no rebuild);
  /// the system prompt for the LLM-E "explain" tool (per-word breakdown shown in
  /// its own minimizable bubble). Falls back to the seed.
  String _explainPrompt = explainPrompt;

  /// Loaded from `references/correct.md` on every turn (edit live, no
  /// rebuild); the system prompt for the LLM-D hidden corrections tool.
  /// Falls back to the seed.
  String _correctPrompt = correctPrompt;

  /// Lifecycle owner for the four hidden, per-turn tool calls (LLM-B chips,
  /// LLM-C translate, LLM-E explain, LLM-D corrections). One generation counter + one abort
  /// registry for all of them: [ToolHarness.cancelAll] invalidates every
  /// in-flight result AND aborts the HTTP requests, so a tool the user has moved
  /// past neither repaints stale UI nor keeps the server busy behind the next
  /// message. Fired at every turn boundary — new message, STT start, chip tap,
  /// reset everything, new session, session switch, dispose.
  final ToolHarness _tools = ToolHarness();

  /// Left navigation drawer. Holds the secondary destinations (Cards, Mistakes,
  /// Chats) that used to sit as a row of unlabelled icons in the app bar —
  /// they read far better as a vertical list with labels, and the app bar keeps
  /// only the title and the overflow menu.
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  /// Drawer page: false = the nav list, true = the chats list. Tapping "Chats"
  /// switches the drawer contents in place (with a back chevron) instead of
  /// pushing a second overlay, so the drawer never stacks on itself.
  bool _drawerShowsChats = false;

  /// Hides the always-visible minimized navigation rail. The menu button moves
  /// into the app bar, so chat content can use the recovered width.
  bool _hideNavigationRail = false;

  /// True until the user has picked how to start their first chat. Set on boot
  /// when there are no saved chats at all (first launch, or "Reset
  /// everything"), which is the one moment there is nothing to fall back on.
  ///
  /// It is NOT derived from "no transcript files exist": a brand-new chat has no
  /// file until its first message, so that test would send the user straight
  /// back to the chooser after they had already started talking.
  bool _needsStartChoice = false;

  /// Display labels for saved chats, keyed by session id: an explicit rename
  /// if present, otherwise the chat's first message. Purely cosmetic — the id
  /// stays the identity of the session everywhere else (switching, deleting,
  /// which chat a launch reopens).
  final Map<String, String> _sessionNames = {};

  /// The chat whose name is being edited in place (null = none), plus the single
  /// editor controller/focus node backing it. Only one row can be edited at a
  /// time, so one of each is enough.
  String? _editingChatId;
  TextEditingController? _renameController;
  FocusNode? _renameFocus;

  /// Rail badge counts (visual only). `_srsBadge` is words still to learn
  /// (new + learning + due), recomputed whenever the deck page closes;
  /// `_mistakesBadge` is banked mistakes the user has not opened yet and is
  /// cleared by visiting the Mistakes page. Both hide themselves at 0.
  int _srsBadge = 0;
  int _mistakesBadge = 0;

  /// Recomputes the deck count from the live store (cheap COUNT queries) and can
  /// seed the mistakes count the first time the store has been read.
  void _refreshBadges({bool seedMistakes = false}) {
    var srs = 0;
    final store = _srsStore;
    if (store != null) {
      try {
        final c = store.counts(DateTime.now().millisecondsSinceEpoch);
        srs = c.newCount + c.learnCount + c.dueCount;
      } catch (_) {
        srs = 0;
      }
    }
    final mistakes = seedMistakes
        ? (_mistakeStore?.entries.length ?? 0)
        : _mistakesBadge;
    if (!mounted) return;
    if (srs == _srsBadge && mistakes == _mistakesBadge) return;
    setState(() {
      _srsBadge = srs;
      _mistakesBadge = mistakes;
    });
  }

  /// LLM-C translate results keyed by assistant message id. The swap it drives
  /// is PURELY VISUAL — it never enters the session/brain context and never
  /// touches TTS.
  final Map<String, String> _translatedById = {};

  /// Id of the message whose bubble is currently showing its translated text
  /// (null → all bubbles show the original).
  String? _showingTranslatedId;

  /// Id of the message whose hidden translate call is in flight.
  String? _translateLoadingId;

  /// LLM-E explain results keyed by assistant message id. PURELY VISUAL — the
  /// breakdown never enters the session, the brain, TTS or the mistake bank.
  final Map<String, String> _explainedById = {};

  /// Ids whose explain bubble is HIDDEN. There is no minimized one-line state:
  /// hidden means zero space, the UI as if Explain had never been tapped. The
  /// result stays in [_explainedById], so showing it again never regenerates it.
  final Set<String> _hiddenExplanations = {};

  /// Id of the message whose hidden explain call is in flight.
  String? _explainLoadingId;

  /// Manual hint (LLM-B suggestion on demand): id of the message whose hint
  /// call is in flight (null → idle). The chip itself lives in
  /// [_cannedReplies] and is only ever populated by [_requestSuggestion].
  String? _suggestLoadingId;

  /// Id of the user message whose manual grammar check is in flight. Mirrors
  /// the translate/explain loading ids so the same spinner pattern applies.
  String? _grammarLoadingId;

  /// Phase 11 word-lookup (Yomitan-style). The dictionary store is opened once
  /// on a background isolate (first run imports the JMnedict zip into SQLite)
  /// and serves exact-key reads on the UI isolate via [_lookupStore].
  DictionaryStore? _lookupStore;
  LookupEngine? _lookupEngine;

  /// Read-only Jitendex lexicon opened for Japanese API pairs' word boundaries.
  DictionaryStore? _lexiconStore;
  GoogleLookupResolver? _apiResolver;

  /// Context-aware, locally generated lookup answers. Kept in its own cache
  /// file so Google and LLM answers never overwrite each other.
  LlmLookupResolver? _llmResolver;

  /// The user's choice for API-backed pairs: `google` (default) or `llm`.
  /// The notifier serves the settings UI; this mirror drives resolver choice.
  String _wordLookupSource = kWordLookupSourceGoogle;

  /// Reused for whole-reply online translation; one keep-alive HTTP client.
  HttpGoogleFetcher? _onlineTranslator;

  /// When true the Translate button calls Google on the whole reply instead of
  /// spending an LLM call. Off by default; [OnlineTranslationsController] is the
  /// notifier the menu switch listens to, this mirror drives the tap handler.
  bool _onlineTranslations = false;

  /// Optional online TTS. Off by default; the notifier serves the settings
  /// switch, this mirror is applied to [SpeechService] at boot and on change.
  bool _onlineTts = false;

  /// Whether the hidden proofreader runs after every reply. Off by default;
  /// with it off the last user bubble shows a manual "Check grammar" button.
  /// [AutoGrammarCheckController] serves the menu switch, this mirror gates
  /// the automatic call in `_sendText`.
  bool _autoGrammarCheck = false;

  /// Whether the "How to say that" tool runs its explanation call on its own
  /// after translating. Off reveals a manual "Explain translation" button in
  /// the popup. Mirrors [HowToSayAutoExplainController] and config.json.
  bool _howToSayAutoExplain = true;

  /// Online voice settings. Mirrors of the static notifiers, applied to the
  /// service at boot and on change so a reply never reads the config directly.
  String _onlineVoice = kEdgePersona;
  double _onlineSpeechSpeed = kDefaultSpeechSpeed;
  bool _lookupReady = false;

  /// What the tappable bubbles actually use: the local engine or the cached
  /// translation backend. Both implement [WordResolver].
  WordResolver? _lookupResolver;

  /// The term currently shown in the word popup (null → popup hidden), plus
  /// its anchor box in GLOBAL coordinates.
  LookupResult? _lookupActive;
  Rect? _lookupAnchorGlobal;

  /// Keys the open lookup popup so taps landing on it (e.g. its ✕) can be
  /// told apart from taps on the card text below it.
  final GlobalKey _popupKey = GlobalKey();
  OverlayEntry? _lookupOverlay;

  /// The "How to say that" window. Owns no page state: phase, results and the
  /// text field controller live here so the overlay can be rebuilt on every
  /// step of the two independent calls without losing what the user typed.
  OverlayEntry? _howToSayOverlay;
  bool _howToSayOpen = false;
  final TextEditingController _howToSayController = TextEditingController();
  final FocusNode _howToSayFocus = FocusNode();
  HowToSayPhase _howToSayPhase = HowToSayPhase.idle;
  String? _howToSayTranslation;
  String? _howToSayExplanation;
  bool _howToSayListening = false;

  /// The phrase the last translation/explanation was produced from. The manual
  /// explain button needs it as well as the translation.
  String _howToSayPhrase = '';

  /// Phase 12 SRS deck (Anki-style). Single SQLite file `srs.db`.
  SrsStore? _srsStore;

  /// Phase 13 mistakes bank. JSONL file `references/mistakes_log.jsonl`;
  /// created lazily once the references dir is known.
  MistakeStore? _mistakeStore;
  // Exact bubble text the current popup was opened from — for context sentence.
  String _lookupBubbleText = '';

  bool _brainReady = false;
  String _modelLoadStatus = 'Loading local model…';

  /// The online provider needs configuration before anything can be warmed up.
  /// This is separate from `_modelLoadStatus` because the loading screen has to
  /// offer a direct route to setup rather than acting as if a request were in
  /// flight.
  bool _onlineProviderMissing = false;

  /// Local AI was selected but NO GGUF from the catalogue is on disk. The
  /// mirror image of `_onlineProviderMissing`: the answer is the local model
  /// settings page (where a model can be chosen and downloaded), never a
  /// silent attempt to start the default model that was never fetched.
  bool _localModelsMissing = false;

  /// Provider names persisted in config.json. Default is local (offline).
  /// NOT `late`: the settings popup reads it to label the current choice, and
  /// reading an uninitialized `late` with a lazy initializer throws — a tap in
  /// the first instants of boot used to blank the menu.
  static const _providerOnline = 'online';
  static const _providerLocal = 'local';
  String _provider = _providerLocal;

  /// The local context window is FIXED at 8k — the model's native window, so no
  /// RoPE scaling and only ~32 KB of KV cache. The old 4k…32k settings slider is
  /// gone: a larger window costs nothing measurable, and the overflow it used
  /// to paper over is now handled properly by compaction (`context_budget.dart`).

  /// Which local GGUF is selected. Persisted in config.json as `localModel`;
  /// null until boot reads it. Selection and location are separate questions —
  /// this is the "which", `LocalModelCatalog.locate` is the "where".
  String? _localModelId;

  /// Where `llama-server` is looked for. Held as a field so `_boot` can update
  /// the directory once the paths are known, without deferring construction.
  final LlamaRuntimeLocator _llmRuntime = LlamaRuntimeLocator();

  /// Hugging Face token, for gated repositories. Empty by default, which is
  /// correct: two of the three chat models need no token at all, and a public
  /// download must not carry a credential.
  String _hfToken = '';

  /// Where a fetched model is written.
  ///
  /// `$AppPaths.modelsRoot/llm` — the same place a future downloader for STT and
  /// TTS will use, so "which directory holds the models" has one answer.
  String _localModelsDir() => p.join(_paths.llmDir, 'gguf');

  SpeakMode _speakMode = SpeakMode.idle;
  String _statusText = 'Tap to speak';
  bool _showHistory = false;

  /// When true, replies are shown as text but NEVER synthesized. The TTS step
  /// is skipped entirely (not merely silenced), so a reply lands as soon as the
  /// model finishes. Persisted in config.json; off by default.
  bool _ttsMuted = false;

  /// True while the type-to-talk field is open (opened by the small keyboard
  /// button beside the big speak button; only while the button is idle).
  bool _textInputOpen = false;

  /// Sentences currently shown in the subtitle box. Grows live as the reply
  /// streams, replaced with the final deterministic split when it completes.
  List<String> _subtitleSentences = const [];
  int _replyEpoch = 0;

  /// True while the user is recording/thinking and the previous user bubble
  /// must stay hidden (the whole old exchange clears until they speak again).
  bool _awaitingUserTurn = false;

  /// Suggested-reply chips for the last reply (tap → send as if spoken).
  List<String> _cannedReplies = const [];

  /// Conversation mode. Free is the default; roleplay activates ONLY through
  /// the ModeBar button — it is never auto-detected from user input.
  ChatMode _mode = ChatMode.free;

  /// Manual roleplay-mode state machine (random scenario intro → hidden tool
  /// calls → roleplay initiator into the real session).
  late final RoleplayModeController _roleplay;

  String? _replayingMessageId;
  bool _replayLoading = false;

  /// Whether the main-page replay of the last reply is currently playing.
  bool _replayingReply = false;

  late AnimationController _historyAnimCtrl;
  late Animation<Offset> _historySlide;

  @override
  void initState() {
    widget.onGlobalSettingsOpener?.call(_openGlobalSettingsPage);
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settingsEpoch = widget.settingsEpoch;
    _speech = SpeechService();
    _localLlm = LocalLlmService(runtime: _llmRuntime);
    _brain = Brain(client: LlmClient(online: true, streaming: false));
    // Published after the first frame: this callback lets the parent shell
    // build the sibling mini app, and calling setState on a parent during its
    // own build is illegal.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onServicesReady?.call(_brain.client, _speech);
    });
    _publishContentInset();
    _sessionId = 'main';
    // Roleplay controller, built HERE rather than at the end of the boot chain.
    // It used to be constructed in _initReferences, which left it `late final`
    // and uninitialised for the whole boot — so opening the Chats drawer and
    // tapping a chat (or New chat) during boot threw
    // `LateInitializationError: _roleplay`. Nothing it needs is unavailable
    // now: the tools take the client, and the scenario pool is read lazily
    // through the closure, by which time _referencesDir is set.
    _roleplay = RoleplayModeController(
      tools: RoleplayTools(_brain.client),
      // The PACK's scenarios, not the Japanese const: seeding the wrong
      // language's pool into a folder is worse than seeding nothing, because
      // the userOwned rule then protects it.
      scenarios: () => loadScenarios(_packDir, seed: _pack.topicSeedJsonl),
      // Both are set once boot has loaded the pack's files; until then they are
      // null and the shipped consts are used, which is the pre-Phase-21
      // behaviour. The roleplay flow cannot start before boot completes anyway.
      content: _content,
    );
    _historyAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _historySlide = Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
        .animate(
          CurvedAnimation(parent: _historyAnimCtrl, curve: Curves.easeOutCubic),
        );
    // Phase 21 Stage 4: the language pair is read from config BEFORE speech is
    // initialised. These two used to race — `_initSpeech` was unawaited and
    // installed a hardcoded ja/en, so a configured pair was lost for the first
    // turn and only recovered because `_sendText` re-applies it on every turn.
    // Reading config first and letting speech init APPLY the pair removes the
    // window instead of relying on the self-heal.
    _boot();
  }

  void _notifyOverlayChanged() {
    widget.onOverlayOpenChanged?.call(_drawerOpen || _settingsMenuOpen);
  }

  void _publishContentInset() {
    final inset = _hideNavigationRail ? 0.0 : _railWidth;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onContentInsetChanged?.call(inset);
    });
  }

  /// Boot order that matters: config, then speech, then the rest.
  Future<void> _boot() async {
    // Storage is resolved HERE, not in initState, because the data root now
    // comes from `path_provider` — an async call. Everything that reads
    // `_storage` is downstream of this line.
    _storage = AppStorage(
      widget.storageRoot ?? await AppStorage.systemDefaultRoot(),
    );
    // A missing path_provider implementation must not kill the boot chain. It
    // threw MissingPluginException here, the rest of `_boot` never ran, and the
    // app sat on "Loading local model…" forever with an uninitialized provider
    // state — in every widget test, and on any platform where the plugin fails.
    // Fall back to a directory next to the storage root, which is exactly what
    // the injected-root case wants anyway.
    AppPaths resolved;
    try {
      resolved = widget.paths ?? await appPathsSystemDefault();
    } catch (e) {
      DebugLog.log(
        'BOOT',
        'path_provider unavailable ($e), '
            'using storage root for models/runtime',
      );
      resolved = AppPaths(
        dataRoot: _storage.path,
        modelsRoot: '${_storage.path}/models',
        cacheRoot: '${_storage.path}/cache',
      );
    }
    _paths = resolved;
    // The runtime locator is what finds `llama-server`. It used to be absent
    // entirely, which left the service with nothing to search but an
    // environment variable the app never set -- so local AI reported "model
    // failed to load" on the machine that had a working Vulkan build.
    // Now that the paths are resolved, point the runtime at the app's own
    // directory. Until this runs, the adopted build directories are still
    // searched, so local AI works on a developer machine either way.
    _llmRuntime.runtimeRoot = _paths.runtimeDir;
    _paths.registerModelLocations();
    _providerStore = ProviderStore('${_storage.path}/config.json');
    _personalityStore = PersonalityStore(_storage.path);
    await _readPairFromConfig();
    _initSpeech();
    _initPersistence();
    // The dictionary is NOT opened here. It used to be, and that is why the pair
    // looked wrong: it needs the active pack, `_pack`, and at this point `_packs`
    // is still null because the resolver is built inside `_initReferences`. So
    // `_pack` fell back to eng-jp and EVERY launch opened the Japanese
    // dictionary -- including a ru-en launch whose settings read "English →
    // Russian" the whole time. Silent, and invisible from the UI: the pair
    // display was right and the dictionary was wrong.
    //
    // `_initReferences` opens it instead, after the pack is resolved and the
    // pair has been reconciled against it. Both paths now agree by construction.
    _ensureSrsStore();
  }

  /// Reads the language pair from config and hands it to the speech service, so
  /// STT is correct from the very first utterance.
  Future<void> _readPairFromConfig() async {
    try {
      final cfg = await _storage.readJson(_storage.configFile());
      final pair = configuredPair(cfg);
      _configuredPair = pair;
      _speech.setConfiguredLanguagePair(pair);
      // The PACK id is separate from the pair, and absent in every config
      // written before Phase 21. `PairRegistry.resolve` handles the absent case
      // and the conflated-pair-id case, so this is only the fast path.
      _configuredPackId = cfg?[kConfigPackId] is String
          ? cfg![kConfigPackId] as String
          : null;
      // A pack and its pair must agree: the pack decides which prompts load and
      // the pair decides which language STT expects. A config where they
      // disagree gives Japanese prompts with a Russian speech recogniser, and
      // nothing anywhere says so.
      //
      // Such a config was WRITTEN by the pair-switch bug where the new pair was
      // saved with the previous pack's id, so it is not hypothetical — it is what
      // that bug leaves behind on disk.
      //
      // The PAIR wins, because it is the user's actual selection and STT has
      // already been handed it, three lines above. Trusting the stale id instead
      // would silently undo the switch the user made and re-create the exact
      // confusion this file documents. `resolveConfigPackId` is where the rule
      // lives so it can be tested without a widget.
      _configuredPackId = resolveConfigPackId(
        configuredId: _configuredPackId,
        pair: pair,
      );
      // Read alongside the pair: how forgiving lookup should be is a property of
      // the user, not of the language, so it lives in the app config and not in a
      // pack.
      final thr = cfg?['lookupFuzzyThreshold'];
      if (thr is num) {
        _lookupFuzzyThreshold = thr.toDouble().clamp(0.5, 1.0);
      }
      DebugLog.log(
        'LANG',
        'configured pair ${pair.target}-${pair.native_} '
            'pack=${_configuredPackId ?? "(not set)"}',
      );
    } catch (e) {
      // A missing or unreadable config is the fresh-install case, which is
      // exactly the default pair.
      _configuredPair = const LanguagePair(target: 'ja', native_: 'en');
      _speech.setConfiguredLanguagePair(_configuredPair);
    }
  }

  /// Opens (first run: imports) the Yomitan-format dictionary into SQLite.
  ///
  /// Data lives next to the reference files: `<support>/dictionaries/`. The
  /// import (≈435k Jitendex terms, ~25s) runs entirely on a background
  /// isolate; only the resulting DB file is then opened on the UI isolate.
  /// Lookups stay inert until [_lookupReady] — taps simply resolve
  /// nothing while the dictionary is unavailable.
  /// A Japanese API pair has no dictionary of its own, but taps still need word
  /// boundaries. Reuse the eng-jp Jitendex archive as a read-only LEXICON for
  /// boundaries; translation goes straight to Google in the pair's own
  /// direction. The same archive is already bundled and built for eng-jp, so
  /// nothing extra ships and
  /// no second 600 MB database is created.
  Future<LookupEngine?> _japaneseBoundaryEngine(Directory support) async {
    const lexPackId = 'eng-jp';
    try {
      final dictDir = databaseDir(support, lexPackId);
      await dictDir.create(recursive: true);
      const suffix = '.zip';
      final bundled = await _bundledDictionaries(lexPackId, dictDir, suffix);
      final plan = planDictionary(
        packId: lexPackId,
        userFiles: _dictionaryFilesIn(
          userDictionaryDir(Directory(_referencesDir), lexPackId),
          suffix,
        ),
        bundledFiles: bundled,
      );
      final file = plan.filePath;
      if (file == null) {
        DebugLog.log(
          'DICT',
          'no Jitendex lexicon for word boundaries: ${plan.reason}',
        );
        return null;
      }
      final dbPath = '${dictDir.path}/${p.basenameWithoutExtension(file)}.db';
      if (!File(dbPath).existsSync()) {
        final partial = '$dbPath.partial';
        await importDictionaryInBackground(file, partial);
        DictionaryStore.removeDatabaseFiles(dbPath);
        for (final s in const ['-wal', '-shm', '-journal']) {
          final side = File('$partial$s');
          if (side.existsSync()) side.deleteSync();
        }
        File(partial).renameSync(dbPath);
      }
      _lexiconStore?.close();
      final store = DictionaryStore.open(dbPath);
      _lexiconStore = store;
      return LookupEngine(store);
    } catch (e) {
      DebugLog.log('DICT', 'could not open Japanese boundary lexicon: $e');
      return null;
    }
  }

  /// Reset ALL lookup state before any pair-specific setup.
  ///
  /// The API branch used to do this itself, but the dictionary branch had
  /// several early returns. A switch from an API pair to a dictionary pair could
  /// therefore leave the previous pair's resolver installed — a tap then got a
  /// "no definition in French" card on ru-en, or an LLM card on a pair that
  /// must always use its bundled dictionary. Every path now starts from null.
  void _clearLookupResolvers() {
    _apiResolver?.dispose();
    _llmResolver?.dispose();
    _apiResolver = null;
    _llmResolver = null;
    _lookupResolver = null;
    _lookupEngine = null;
    _lookupReady = false;
    try {
      _lookupStore?.close();
    } catch (_) {}
    _lookupStore = null;
    _publishLookupResolver();
  }

  void _publishLookupResolver() {
    if (!mounted) return;
    widget.onLookupResolverChanged?.call(_lookupResolver);
  }

  Future<void> _ensureDictionary() async {
    try {
      final support = await systemSupportDirectory();
      // Refuse rather than fall back. `_pack` returns eng-jp when the resolver is
      // not built yet, and that is exactly how a ru-en launch ended up with the
      // Japanese dictionary: nothing was wrong with the code below, it was
      // handed the wrong pack and had no way to say so. Falling back is the
      // failure; refusing is loud and cheap to fix.
      final packs = _packs;
      if (packs == null) {
        DebugLog.log('DICT', 'no resolver yet — not choosing a dictionary');
        return;
      }
      final packId = packs.pack.id;
      // A user-created pack has no Dart-side backend flag: it defaults to the
      // translation API. Dropping a Yomitan zip into its dictionaries folder is
      // the documented way to give it offline lookup, so the folder has to
      // take part in the decision. Shipped packs keep their declared backend —
      // a stray file must never silently change a built-in pair.
      final userDictFiles = _dictionaryFilesIn(
        userDictionaryDir(Directory(_referencesDir), packId),
        '.zip',
      );
      final backend = effectiveLookupBackend(
        declared: packs.pack.lookupBackend,
        hasLocalDictionary: !packs.pack.shipped && userDictFiles.isNotEmpty,
      );
      _clearLookupResolvers();

      // Pairs that ship no dictionary (and custom pairs) resolve taps through
      // one of two translation backends: the fast Google API, or the local
      // LLM's context-aware tool. Both are cached, and neither needs SQLite or
      // a bundled dictionary. The choice is a user setting, not a pack field.
      if (backend == LookupBackend.google || backend == LookupBackend.llm) {
        // Japanese has no spaces: without the lexicon a tap would send a whole
        // clause to the translator. Other API pairs keep the character-run rule.
        final japaneseLexicon = packs.pack.target == 'ja'
            ? await _japaneseBoundaryEngine(support)
            : null;
        final useLlm =
            backend == LookupBackend.llm ||
            _wordLookupSource == kWordLookupSourceLlm;
        if (useLlm) {
          final resolver = LlmLookupResolver(
            langPair: packs.pack.translationLangPair,
            languageName: LanguagePair.nameOf(packs.pack.target),
            // Separate from the Google cache: an LLM answer can be more
            // accurate but must never replace an API answer, or vice versa.
            cacheFile: File('${support.path}/llm_translation_cache.json'),
            boundaryEngine: japaneseLexicon,
            lookup: (word, sentence) async {
              final gen = _tools.generation;
              final token = _tools.start();
              try {
                final answer = await lookupWordInContext(
                  client: _brain.client,
                  systemPrompt: wordLookupPrompt,
                  word: word,
                  sentence: sentence,
                  nativeLang: packs.pack.native,
                  targetLang: packs.pack.target,
                  cancelToken: token,
                );
                if (_tools.isStale(gen)) throw LookupCancelled();
                return answer;
              } finally {
                _tools.done(token);
              }
            },
          );
          await resolver.loadCache();
          final seeds = await _seedsFor(packs.pack);
          if (seeds.isNotEmpty) {
            final added = await resolver.seedTranslations(
              seeds.map((k, v) => MapEntry(k, v.translations)),
            );
            DebugLog.log(
              'LLM-LOOKUP',
              'seeded $added curated words for $packId',
            );
          }
          _llmResolver = resolver;
          _lookupResolver = resolver;
          _lookupStore = null;
          _lookupEngine = null;
          _lookupReady = true;
          _publishLookupResolver();
          DebugLog.log(
            'LLM-LOOKUP',
            'pair $packId uses local context lookup (${resolver.langPair})',
          );
          return;
        }
        final resolver = GoogleLookupResolver(
          langPair: packs.pack.translationLangPair,
          languageName: LanguagePair.nameOf(packs.pack.target),
          cacheFile: File('${support.path}/translation_cache.json'),
          boundaryEngine: japaneseLexicon,
        );
        await resolver.loadCache();
        // Curated function-word answers ship with API pairs (particles,
        // articles, grammar words an API cannot explain). They are merged into
        // the device cache for missing keys only — never over user edits.
        final seeds = await _seedsFor(packs.pack);
        if (seeds.isNotEmpty) {
          final added = await resolver.seedTranslations(seeds);
          DebugLog.log('TRANSLATE', 'seeded $added curated words for $packId');
        }
        _apiResolver = resolver;
        _lookupResolver = resolver;
        _lookupStore = null;
        _lookupEngine = null;
        _lookupReady = true;
        _publishLookupResolver();
        DebugLog.log(
          'TRANSLATE',
          'pair $packId uses cached translation API (${resolver.langPair})',
        );
        return;
      }

      // Local Yomitan dictionary. Kept byte-for-byte for the shipped pairs.
      const suffix = '.zip';
      // Per pair. Dictionaries used to be one hardcoded file for the whole app,
      // so the Japanese dictionary answered every lookup in every pair -- and in a
      // pair whose headwords are Latin it answered nothing, because the scanner
      // only expanded through Japanese characters.
      //
      // A pair with no dictionary is a supported state, not an error: lookup is
      // simply inert and the tap does nothing.
      final dictDir = databaseDir(support, packId);
      await dictDir.create(recursive: true);

      // The decision -- which dictionary file, and whether the database on disk
      // is stale -- lives in dictionary_locator.dart, where it is tested. This
      // method only gathers the candidates (of the pair's format) and does IO.
      final bundled = await _bundledDictionaries(packId, dictDir, suffix);
      final plan = planDictionary(
        packId: packId,
        userFiles: userDictFiles,
        bundledFiles: bundled,
      );
      final dictFile = plan.filePath;
      if (dictFile == null) {
        DebugLog.log('DICT', plan.reason!);
        return;
      }
      if (plan.reason != null) DebugLog.log('DICT', plan.reason!);
      DebugLog.log(
        'DICT',
        'pair $packId uses '
            '${plan.source == DictionarySource.user ? "the learner's" : "a shipped"} '
            'Yomitan dictionary: ${p.basename(dictFile)}',
      );

      final base = p.basenameWithoutExtension(dictFile);
      final dbPath = '${dictDir.path}/$base.db';
      if (!plan.rebuild && File(dbPath).existsSync()) {
        // Always open once in a background isolate first, even when nothing looks
        // like it needs doing. Two reasons, both invisible from the UI:
        //
        //  * Building the case-insensitive indexes over Jitendex's 435,448 rows
        //    takes seconds, and it happens inside DictionaryStore.open. Doing
        //    that on the UI isolate is a visible stall at startup.
        //  * A database imported before the alphabet table existed looks up
        //    nothing, because nothing in it says which characters its headwords
        //    use -- and the same is true of one imported before case variants
        //    were recorded, where every capitalised word misses.
        //
        // So the isolate does the schema work and any repair; the UI's own open
        // then finds everything in place and does no DDL at all.
        final report = await inspectDictionaryInBackground(dbPath);
        if (report.chars > 0) {
          DebugLog.log(
            'DICT',
            'rebuilt alphabet for $base: ${report.chars} chars',
          );
        }
        if (report.rebuilt) {
          DebugLog.log('DICT', 'created case-insensitive indexes for $base');
        }
        if (report.complete) {
          if (!mounted) return;
          _openLookupStore(dbPath);
          return;
        }
        // The database exists but the import never finished: `dictionary_info`
        // is written LAST, so its absence means the import was interrupted (the
        // app was closed, or the process died, part-way through).
        //
        // **This is what made word lookup quietly wrong.** A half-imported
        // Jitendex held 24,000 of its 435,448 terms, and the staleness check
        // below only compares file timestamps, so the partial database was
        // accepted as the finished one, forever. The missing terms were the
        // COMPOUND words: "日本" was absent while "日" was present, so tapping a
        // character in "日本" answered "日 / nichi" instead of the word.
        DebugLog.log(
          'DICT',
          'dictionary import for $base was interrupted — re-importing',
        );
        // Fall through to the import, which replaces it atomically.
      }
      DebugLog.log('DICT', 'first run for $packId: importing $base');
      // **The import is atomic.** It is written to a side file and only takes
      // the place of the real database once every term bank is in, so an
      // interrupted import leaves the previous database untouched instead of a
      // partial one that looks complete.
      final partialDb = '$dbPath.partial';
      final result = await importDictionaryInBackground(
        dictFile,
        partialDb,
        label: base,
      );
      // The isolate is done with the file: swap it in. The sidecars of BOTH
      // databases go, or a stale `-wal`/`-shm` beside the new database would
      // be read as if it belonged to it.
      DictionaryStore.removeDatabaseFiles(dbPath);
      // Remove only the partial database's sidecar files before promoting it.
      // Deleting partialDb itself here (removeDatabaseFiles) was the bug: it
      // removed the just-imported database, so renameSync failed on every
      // platform and lookup stayed permanently unavailable.
      for (final suffix in const ['-wal', '-shm', '-journal']) {
        final sidecar = File('$partialDb$suffix');
        if (sidecar.existsSync()) sidecar.deleteSync();
      }
      File(partialDb).renameSync(dbPath);
      DebugLog.log('DICT', 'import complete: ${result.info}');
      if (!mounted) return;
      _openLookupStore(dbPath);
    } catch (e) {
      DebugLog.log('DICT', 'setup failed: $e');
    }
  }

  /// The reference folder for [packId] — where a learner edits the pack's
  /// prompts, and therefore where they add their own dictionaries.

  /// Every dictionary file of the pair's format in [dir], sorted by filename.
  List<String> _dictionaryFilesIn(Directory dir, String suffix) {
    if (!dir.existsSync()) return const <String>[];
    final out = <String>[];
    for (final e in dir.listSync()) {
      if (e is File && e.path.toLowerCase().endsWith(suffix)) {
        out.add(e.path);
      }
    }
    return out;
  }

  /// The shipped dictionary files for [packId], copied out of the bundle on
  /// first use.
  ///
  /// The source lexicon rather than the built SQLite: the database is an order
  /// of magnitude larger than the file it is built from (38 MB in, 617 MB out
  /// for Jitendex), so bundling the database would tax every install to make one
  /// lookup fast. [suffix] restricts discovery to the pair's format so a pack
  /// can never be handed the other format's dictionary.
  Future<List<String>> _bundledDictionaries(
    String packId,
    Directory dest,
    String suffix,
  ) async {
    final prefix = bundledAssetPrefix(packId);
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final names =
        manifest
            .listAssets()
            .where((a) => a.startsWith('$prefix/') && a.endsWith(suffix))
            .toList()
          ..sort();
    final out = <String>[];
    for (final name in names) {
      final file = File(p.join(dest.path, p.basename(name)));
      if (!file.existsSync()) {
        final data = await rootBundle.load(name);
        await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      }
      out.add(file.path);
    }
    return out;
  }

  void _openLookupStore(String path) {
    try {
      // One store at a time. Without this, switching pairs leaves the previous
      // dictionary open and answering lookups for a language it knows nothing
      // about -- and holding its SQLite handle open on disk.
      final previous = _lookupStore;
      _lookupStore = null;
      _lookupEngine = null;
      _lookupResolver = null;
      _lookupReady = false;
      try {
        previous?.close();
      } catch (_) {}

      final store = DictionaryStore.open(path);
      // A store with no alphabet resolves every tap to nothing, so claiming to be
      // ready would show the learner a tap gesture that silently does nothing --
      // the exact failure the dictionary was added to fix. Inert is the correct
      // state here, and it is the same state as having no dictionary at all.
      if (!store.hasAlphabet) {
        DebugLog.log(
          'DICT',
          '${p.basename(path)} has no alphabet — lookup inert',
        );
        store.close();
        return;
      }
      _lookupStore = store;
      // Fuzzy matching is for alphabetic scripts. The gate is the dictionary's
      // own word delimitation, never the language: Jitendex has no space in any
      // of its 435,448 expressions so it never qualifies, and Japanese keeps the
      // rule-based path it already had.
      //
      // Spelling distance is meaningless in a logographic script — 勉強 and 本質
      // are two characters apart and share nothing — so a near match there would
      // be noise, and Japanese already resolves correctly without it.
      final fuzzyOk = store.hasDelimitedWords;
      _lookupEngine = LookupEngine(
        store,
        fuzzyThreshold: _lookupFuzzyThreshold,
        fuzzyEnabled: fuzzyOk,
      );
      DebugLog.log(
        'DICT',
        'fuzzy ${fuzzyOk ? 'on' : 'off'} '
            '(threshold ${_lookupFuzzyThreshold.toStringAsFixed(2)})',
      );
      _lookupResolver = _lookupEngine;
      _lookupReady = true;
      DebugLog.log('DICT', 'ready: ${store.info}');
    } catch (e) {
      DebugLog.log('DICT', 'open failed: $e');
    } finally {
      _publishLookupResolver();
    }
  }

  Future<void> _ensureSrsStore() async {
    try {
      final support = await systemSupportDirectory();
      final path = '${support.path}/srs.db';
      _srsStore = SrsStore.open(path);
      DebugLog.log('SRS', 'ready: $path total=${_srsStore!.totalCount}');
      _refreshBadges();
    } catch (e) {
      DebugLog.log('SRS', 'open failed: $e');
    }
  }

  /// True once [_initReferences] assigned the references dir.
  bool _refsReady = false;

  /// Creates the mistakes store once the references dir is known. Called at
  /// the end of [_initReferences] and defensively before any correction save.
  Future<void> _ensureMistakeStore() async {
    if (_mistakeStore != null || !_refsReady) return;
    try {
      final store = MistakeStore('$_referencesDir/mistakes_log.jsonl');
      await store.load();
      _mistakeStore = store;
      DebugLog.log('MISTAKES', 'ready: ${store.entries.length} entries');
      // Seed the unseen badge from the freshly loaded bank.
      _refreshBadges(seedMistakes: true);
    } catch (e) {
      DebugLog.log('MISTAKES', 'open failed: $e');
    }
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

  Future<void> _initPersistence() async {
    try {
      await _storage.init();
      // Reopen where the user left off. Previously the id was hard-coded to
      // 'main' and the transcript was never even read, so every launch showed a
      // blank chat — and the first append then OVERWROTE main.json with a
      // single turn, silently destroying the conversation that was in it.
      final opened = await openLatestSession(storage: _storage, brain: _brain);
      if (opened != null) {
        _sessionId = opened.id;
        _sessionStore = opened;
      } else {
        // No saved chats at all: ask how the first one should start before any
        // chat UI is shown. `_sessionStore` is late, so it MUST be assigned
        // here too — otherwise the restore block below throws
        // LateInitializationError on every fresh install.
        _sessionStore = SessionStore(_storage, _sessionId)
          ..languagePairId = _configuredPair.id;
        _needsStartChoice = true;
      }
      // The reopened chat owns its pair. It wins over the global config: a chat
      // whose transcript is Japanese must not continue in the pair last picked
      // in settings. Legacy chats with no stored pair keep the config value.
      final storedPair = opened?.languagePairId;
      if (storedPair != null) {
        // The stored value may be a pack id (`eng-jp`) or the older pair id
        // (`en-ja`). Resolve it first and compare LANGUAGES, never strings —
        // those two spellings can never be equal even for the same pair.
        final pack = PairRegistry.resolve(storedPair);
        final storedAsPair = LanguagePair(
          target: pack.target,
          native_: pack.native,
        );
        if (storedAsPair == _configuredPair) {
          // Same languages: keep the configured pair and its id namespace.
          _configuredPackId = pack.id;
        } else {
          _configuredPair = storedAsPair;
          _configuredPackId = pack.id;
          _speech.setConfiguredLanguagePair(_configuredPair);
          DebugLog.log(
            'BOOT',
            'session pair $storedPair overrides global setting '
                '${_configuredPair.id}',
          );
        }
      }
      final cfg = await _storage.readJson(_storage.configFile());
      AppThemeController.setFromConfig(cfg?['themeMode'], cfg?['themePreset']);
      OnlineTranslationsController.setFromConfig(
        cfg?[kConfigOnlineTranslations],
      );
      _onlineTranslations = OnlineTranslationsController.enabled.value;
      WordLookupSourceController.setFromConfig(cfg?[kConfigWordLookupSource]);
      _wordLookupSource = WordLookupSourceController.source.value;
      OnlineTtsController.setFromConfig(cfg?[kConfigOnlineTts]);
      _onlineTts = OnlineTtsController.enabled.value;
      _speech.setOnlineTts(_onlineTts);
      AutoGrammarCheckController.setFromConfig(cfg?[kConfigAutoGrammarCheck]);
      _autoGrammarCheck = AutoGrammarCheckController.enabled.value;
      HowToSayAutoExplainController.setFromConfig(
        cfg?[kConfigHowToSayAutoExplain],
      );
      _howToSayAutoExplain = HowToSayAutoExplainController.enabled.value;
      OnlineTtsVoiceController.setFromConfig(cfg?[kConfigOnlineTtsVoice]);
      OnlineTtsSpeedController.setFromConfig(cfg?[kConfigOnlineTtsSpeed]);
      _onlineVoice = OnlineTtsVoiceController.persona.value;
      _onlineSpeechSpeed = OnlineTtsSpeedController.speed.value;
      _speech.setOnlineVoice(_onlineVoice);
      _speech.setOnlineSpeed(_onlineSpeechSpeed);
      // Both platforms now have a local engine: llama.cpp/GGUF on desktop,
      // LiteRT-LM on Android. A stored value outside those two still falls
      // back to local, so an unset config behaves as it always has.
      _provider =
          (cfg?['provider'] is String &&
              (cfg!['provider'] == _providerLocal ||
                  cfg['provider'] == _providerOnline))
          ? cfg['provider'] as String
          : _providerLocal;
      // Which local model to run. Android's catalogue has one entry; the
      // platform-aware resolver keeps a config written by the other platform
      // (or an old Android build) from selecting a file this one cannot run.
      _localModelId = LocalModelCatalog.resolveIdFor(
        cfg?['localModel'] as String?,
        android: AppPlatform.isAndroid,
      ).id;
      // The same rule as the online check below, at the same point: local AI
      // needs a GGUF that is ACTUALLY here. Deciding this before the
      // reference/asset work means a slow or broken pack load cannot strand
      // the user on a spinner when the honest screen is already known.
      _localModelsMissing =
          _provider == _providerLocal &&
          LocalModelCatalog.preferredInstalledFor(
                _localModelId,
                android: AppPlatform.isAndroid,
              ) ==
              null;
      // Load provider store and configure brain with active provider.
      await _providerStore.load();
      _personalityStore = PersonalityStore(_storage.path);
      await _personalityStore.load();
      if (mounted) setState(() => _settingsReady = true);
      final activeProv = _providerStore.activeProvider;
      if (activeProv != null && _provider == _providerOnline) {
        _brain.client.configureProvider(activeProv);
        DebugLog.log(
          'PROVIDER',
          'active: ${activeProv.name} (${activeProv.apiFormat.name})',
        );
      }
      _onlineProviderMissing =
          _provider == _providerOnline && activeProv == null;
      // Computed HERE but the frame must be repainted HERE, too: everything
      // below (references, levels, the prompt) can still throw on a machine
      // missing an optional path, and the setState at the end of boot then
      // never runs — leaving the setup screen decided but invisible.
      if (mounted && (_onlineProviderMissing || _localModelsMissing)) {
        setState(() {});
      }
      // Set up rate-limit rotation: when 429 is detected, rotate to next provider.
      _brain.client.onRateLimited = () {
        final next = _providerStore.rotateSync();
        if (next != null) {
          _brain.client.configureProvider(next);
          DebugLog.log('PROVIDER', 'auto-rotated to ${next.name}');
        }
      };
      await _initReferences();
      // Deliberately NOT building the system prompt yet. It used to be built
      // here, before _loadLevels and before _level were read, so the log showed
      // "NOT INJECTED: level=1 levelsLoaded=0" on every single launch and then a
      // second, correct line a few milliseconds later. Nothing was broken -- the
      // prompt was replaced before the first turn -- but a boot log that always
      // says "NOT INJECTED" is a log nobody reads, and the next real NOT
      // INJECTED would be invisible in it. One build, after the inputs exist.
      // Stashed now, applied after speech init: the bank is not extracted yet,
      // so the voice count (needed to clamp) is unknown at this point.
      _voiceId = cfg?['voiceId'] is int
          ? cfg!['voiceId'] as int
          : kDefaultVoiceId;
      _speechSpeed = cfg?['ttsSpeed'] is num
          ? clampSpeechSpeed((cfg!['ttsSpeed'] as num).toDouble())
          : kDefaultSpeechSpeed;
      _hideNavigationRail = cfg?['hideNavigationRail'] == true;
      _publishContentInset();
      // Absent (or non-bool) means the default audible behaviour. Only an
      // explicit true persists a mute across launches.
      _ttsMuted = cfg?['ttsMuted'] is bool ? cfg!['ttsMuted'] as bool : false;
      // Absent means a fresh install, which has them on. Only an explicit false
      // turns them off, so an old config.json that predates the setting keeps
      // the default rather than silently disabling a feature.
      // Levels first: the system prompt is built below and must already know
      // which one to inject, or the first turn would go out with no level.
      await _loadLevels();
      _level = cfg?['level'] is int
          ? clampLevel(cfg!['level'] as int)
          : kDefaultLevel;
      // Now the prompt can be built for real: references, levels and level are
      // all in place, so the {level} slot is filled on the first attempt.
      _brain.setSystemPrompt(_buildSystemPrompt());
      DebugLog.log(
        'BOOT',
        'root=${_storage.path} provider=$_provider '
            'session=«$_sessionId» refs=«$_referencesDir»',
      );
      if (!mounted) return;
      setState(() {
        // Indexed, because undo needs to know where each bubble's turn lives and
        // the UI list is not in lockstep with the transcript.
        for (var i = 0; i < _sessionStore.turns.length; i++) {
          _messages.add(_messageFromTurn(_sessionStore.turns[i], i));
        }
      });
    } catch (e) {
      DebugLog.log('BOOT', 'persistence init failed: $e');
    }
    if (widget.bootLlm) _initLlm();
  }

  /// Merge-safe config writer: reads the current config.json, applies the given
  /// overrides, and writes it back atomically.
  Future<void> _writeConfig({
    String? provider,
    int? voiceId,
    double? ttsSpeed,
    bool? ttsMuted,
    bool? hideNavigationRail,
    bool? autoGrammarCheck,
    bool? howToSayAutoExplain,
    String? themeMode,
    String? themePreset,
    bool? onlineTranslations,
    bool? onlineTts,
    String? onlineTtsVoice,
    double? onlineTtsSpeed,
    String? wordLookupSource,
    int? level,
    LanguagePair? languagePair,
    String? packId,
    double? lookupFuzzyThreshold,
    String? localModel,
  }) async {
    final cfg = (await _storage.readJson(_storage.configFile())) ?? {};
    if (provider != null) cfg['provider'] = provider;
    if (localModel != null) cfg['localModel'] = localModel;
    if (voiceId != null) cfg['voiceId'] = voiceId;
    if (ttsSpeed != null) cfg['ttsSpeed'] = ttsSpeed;
    if (ttsMuted != null) cfg['ttsMuted'] = ttsMuted;
    if (hideNavigationRail != null) {
      cfg['hideNavigationRail'] = hideNavigationRail;
    }
    if (autoGrammarCheck != null) {
      cfg[kConfigAutoGrammarCheck] = autoGrammarCheck;
    }
    if (howToSayAutoExplain != null) {
      cfg[kConfigHowToSayAutoExplain] = howToSayAutoExplain;
    }
    if (themeMode != null) cfg['themeMode'] = themeMode;
    if (themePreset != null) cfg['themePreset'] = themePreset;
    if (onlineTranslations != null) {
      cfg[kConfigOnlineTranslations] = onlineTranslations;
    }
    if (wordLookupSource != null) {
      cfg[kConfigWordLookupSource] = wordLookupSource;
    }
    if (onlineTts != null) cfg[kConfigOnlineTts] = onlineTts;
    if (onlineTtsVoice != null) cfg[kConfigOnlineTtsVoice] = onlineTtsVoice;
    if (onlineTtsSpeed != null) cfg[kConfigOnlineTtsSpeed] = onlineTtsSpeed;
    if (level != null) cfg['level'] = level;
    if (lookupFuzzyThreshold != null) {
      cfg['lookupFuzzyThreshold'] = lookupFuzzyThreshold;
    }
    if (languagePair != null) {
      cfg[kConfigTargetLang] = languagePair.target;
      cfg[kConfigNativeLang] = languagePair.native_;
      // The PACK id alongside the pair. They are different strings for the same
      // thing -- `eng-jp` vs `ja-en` -- and conflating them once already made the
      // app load a different pack than the user was on. See kConfigPackId.
      //
      // Taken as an ARGUMENT, not read from `_pack`. `_pack` is derived from the
      // resolver (`_packs?.pack`), and `_applyPack` calls this BEFORE
      // `packs.select(newPack)`, so reading the resolver here wrote the OLD pack
      // id. The pair changed, the pack id did not, and on the next launch the app
      // silently reverted to the previous pair -- the switch looked like it had
      // been undone.
      cfg[kConfigPackId] = packId ?? _pack.id;
    }
    await _storage.writeJson(_storage.configFile(), cfg);
  }

  /// Selected TTS voice (an index into the bank). Read once at boot; the bank
  /// is only available after speech init, so the id is stored and applied then.
  int _voiceId = kDefaultVoiceId;

  /// Speaking rate, applied as soon as the service exists.
  double _speechSpeed = kDefaultSpeechSpeed;

  /// How alike a word must be to its nearest dictionary entry before a near match
  /// is shown instead of nothing.
  ///
  /// Persisted as `lookupFuzzyThreshold`, per app rather than per pair, because
  /// it is a statement about how forgiving the user wants lookup to be and not
  /// about any language. 1.0 switches near matching off entirely.
  double _lookupFuzzyThreshold = kDefaultFuzzyThreshold;

  /// Exposed so a change can be applied without waiting for a relaunch.
  set lookupFuzzyThreshold(double v) {
    final clamped = v.clamp(0.5, 1.0).toDouble();
    if (clamped == _lookupFuzzyThreshold) return;
    _lookupFuzzyThreshold = clamped;
    final engine = _lookupEngine;
    final store = _lookupStore;
    if (engine != null && store != null) {
      _lookupEngine = LookupEngine(
        store,
        fuzzyThreshold: clamped,
        fuzzyEnabled: store.hasDelimitedWords,
      );
      _lookupResolver = _lookupEngine;
      _publishLookupResolver();
    }
    _writeConfig(lookupFuzzyThreshold: clamped);
  }

  /// The player's level, 1–5, persisted as `level`. Injected into the `{level}`
  /// placeholder of the master prompt on every system-prompt build.
  int _level = kDefaultLevel;

  /// The single choke point for language-specific reads. Every prompt, the level
  /// rules and the content seeds come through here, so a second call site cannot
  /// quietly make the routing incomplete — the same mistake the Phase 19b
  /// double-clean made, where two call sites each transformed and the second
  /// undid the first.
  PackResolver? _packs;

  /// Every language-specific string in the pack, loaded once at boot and again
  /// after a pair switch.
  ///
  /// Separate from [_packs] because the two answer different questions: the
  /// resolver says WHERE the pack is and which prompts it holds, this says what
  /// the rest of the pack's files say. Before this existed the roleplay texts,
  /// the tool prompts and the voice pools were Dart consts, so a second language
  /// got translated prompts and an English roleplay.
  PackContent? _content;

  /// The language pair from config, read before speech init. Stage 6b changes
  /// this when a pack is selected; until then it only ever holds the shipped
  /// pair, so the STT path is provably unchanged.
  LanguagePair _configuredPair = const LanguagePair(
    target: 'ja',
    native_: 'en',
  );

  /// The pack id from config, or null on any config written before this key
  /// existed — which is every existing install. The pack is then derived from
  /// the pair, and `PairRegistry.resolve` reconciles the two spellings.
  String? _configuredPackId;

  /// The active pack, or the shipped one before the resolver exists.
  LanguagePack get _pack => _packs?.pack ?? LanguagePack.engJp;

  /// The pack's behavioural rules, from `checks.json`.
  ///
  /// Falls back to the shipped rules for the pair, which is what every caller
  /// used before Phase 21. Cached because it is read per turn by the translate
  /// and corrections gates.
  PackChecks get _checks => _checksCache ??=
      _content?.checks() ??
      PackChecks.forTarget(_configuredPair.target, _configuredPair.native_);

  PackChecks? _checksCache;

  /// The name of the language the user already speaks, for the translate chip's
  /// label. Derived from the pair so a Russian learner is not offered
  /// "Translate to English" by a hardcoded string — clicking that would send
  /// Japanese through an English-only prompt and produce nothing.
  String get _nativeLanguageName =>
      LanguagePair.nameOf(_configuredPair.native_);

  /// The pack folder, or null before boot. Topics and scenarios are loaded from
  /// here; a pack with no folder falls back to the references root so a
  /// half-installed pack still finds a pre-Phase-21 seed.
  String get _packDir => _packs?.contentDir ?? _referencesDir;

  /// The five level descriptions. From Phase 21 they live in the pack folder as
  /// `levels.json`, so each language pair can have its own and the user can edit
  /// them. Empty means the file could not be read or parsed, in which case
  /// nothing is injected and the log says so — a silently missing level would be
  /// indistinguishable from a level that simply does not matter.
  List<LevelInfo> _levels = const [];

  /// Name of the current level for the menu, e.g. " — Total beginner". Empty
  /// when the asset did not load, so the menu never shows a dangling name.
  String _levelNameSuffix() {
    for (final l in _levels) {
      if (l.level == _level) return ' — ${l.name}';
    }
    return '';
  }

  /// Loads the level rules into [_levels].
  ///
  /// The pack folder first, so a pair can ship its own and the user can edit
  /// them; the bundled asset is the seed for a fresh install and the fallback
  /// when the file is missing or unparseable. Never throws: a broken file must
  /// not stop the app from booting, it should just mean no level is injected,
  /// loudly.
  Future<void> _loadLevels({
    Future<String?> Function(String)? bundleSeed,
  }) async {
    final fromPack = await _packs?.levels() ?? const <LevelInfo>[];
    if (fromPack.isNotEmpty) {
      _levels = fromPack;
      return;
    }
    // The pack had nothing usable, so fall back to the bundled seed. This matters
    // on a pack SWITCH, not only on a fresh install: the new pack may have no
    // levels file yet, and without the fallback the previous pack's level block
    // would be injected into a conversation in the wrong language.
    final seed =
        await _packs?.bundleSeed(kLevelsFile, bundleSeed) ??
        await _tryBundleLevels();
    try {
      if (seed == null) throw const FormatException('no level text found');
      _levels = parseLevels(seed);
      DebugLog.log(
        'LEVEL',
        'loaded ${_levels.length} from asset: '
            '${_levels.join(", ")}',
      );
    } catch (e) {
      _levels = const [];
      DebugLog.log(
        'LEVEL',
        'FAILED to load levels: $e — '
            'the {level} slot will be left unfilled',
      );
    }
  }

  /// Reads a pack's seed file from the bundle, or null when it cannot.
  ///
  /// Non-null only for an ASSET-backed pack (`ru-en`), whose content ships as
  /// bundled files rather than Dart consts — see `LanguagePack.assetsDir` for why
  /// there is exactly one copy of the text. This is what writes the pack folder
  /// on first launch; after that the folder is the source and this is irrelevant.
  ///
  /// Returns null on ANY read failure rather than throwing, because the caller is
  /// boot: a missing asset must leave the pack on its per-file fallbacks with a
  /// log line, not stop the app starting. An EMPTY file is rejected too, since
  /// seeding an empty prompt over a real one is worse than not seeding at all.
  Future<String?> Function(String)? _bundleSeederFor(LanguagePack pack) {
    final dir = pack.assetsDir;
    if (dir == null) return null;
    return (file) async {
      try {
        final raw = await rootBundle.loadString('$dir/$file');
        if (raw.trim().isEmpty) {
          DebugLog.log(
            'LANGPACK',
            'bundled seed $dir/$file is EMPTY — skipped',
          );
          return null;
        }
        return raw;
      } catch (e) {
        DebugLog.log('LANGPACK', 'bundled seed $dir/$file unreadable ($e)');
        return null;
      }
    };
  }

  /// A small optional seed file, bundled for shipped packs and read from the
  /// pack's own folder for user-created ones. See [readPackSeed].
  Future<String?> _seedForPackFile(LanguagePack pack, String file) =>
      readPackSeed(
        pack: pack,
        file: file,
        refsDir: _referencesDir,
        bundle: _bundleSeederFor(pack),
      );

  /// Curated function-word answers for [pack]. A malformed user-written file
  /// is skipped with a log rather than breaking lookup activation: the whole
  /// point of a custom pack is that the user edits these files by hand.
  Future<Map<String, TranslationSeed>> _seedsFor(LanguagePack pack) async {
    final raw = await _seedForPackFile(pack, 'translation_seed.json');
    if (raw == null) return const {};
    try {
      return parseTranslationSeed(jsonDecode(raw));
    } catch (e) {
      DebugLog.log(
        'LANGPACK',
        '${pack.id}/translation_seed.json invalid ($e) — ignored',
      );
      return const {};
    }
  }

  /// The bundled `assets/levels.json`, or null when it cannot be read.
  ///
  /// Null for a DISCOVERED pack, which has no asset of its own: falling back to
  /// the Japanese levels here would inject Japanese level wording into a Russian
  /// session, and that failure is invisible in the reply.
  Future<String?> _tryBundleLevels() async {
    if (!_pack.shipped) return null;
    try {
      return await rootBundle.loadString(_pack.levelsAsset);
    } catch (e) {
      DebugLog.log('LEVEL', 'bundled levels seed unreadable: $e');
      return null;
    }
  }

  /// Switches the language pair.
  ///
  /// The order here is not arbitrary, and each step is something the previous one
  /// makes possible:
  ///
  ///  1. **Persist first.** A crash between the write and the reload would
  ///     leave the app running the old pair with the new one stored; the reverse
  ///     leaves the new pair stored but not applied, which self-heals on the
  ///     next launch. Failing closed is the recoverable direction.
  ///  2. **Then the config pair, then the resolver.** STT's script check reads
  ///     the config pair, and the resolver is what every prompt read goes
  ///     through. Swapping the resolver before the folder is attached would make
  ///     the first read fall back to the new pack's (empty) shipped text.
  ///
  ///     Because the resolver is deliberately updated AFTER the config write,
  ///     `_writeConfig` cannot derive the pack id from `_pack` — it still points
  ///     at the old pack at that moment. It did, and the switch wrote the previous
  ///     pair's id into `packId`, so the pair changed but the pack did not, and
  ///     the next launch silently reverted. The id is therefore passed in as an
  ///     argument; `pair_config_test.dart` gates that every call site does.
  ///  3. **Then re-attach and re-read the prompts and levels.** This is what
  ///     actually loads the other language's files.
  ///  4. **Then the system prompt**, so the very next reply uses them.
  ///  5. **Then the profile's language lines**, so a wiped references folder
  ///     does not re-seed a Japanese profile under a Russian session.
  /// Applies a pair to the app's global state only: config, resolver, prompts,
  /// levels, profile and dictionary. Does NOT touch the current chat — callers
  /// decide whether a chat should be retagged or replaced.
  Future<void> _applyPairToApp(LanguagePack pack) async {
    final pair = LanguagePair(target: pack.target, native_: pack.native);
    DebugLog.log('LANGPACK', 'switching to ${pack.id}');

    _configuredPackId = pack.id;
    await _writeConfig(languagePair: pair, packId: pack.id);
    setState(() => _configuredPair = pair);
    _speech.applyConfiguredLanguagePair(pair);
    // Mini apps (CustomDrill, TextTutor) reload their config/pair on epoch
    // changes. Without this bump they kept the old pair until an app restart.
    _settingsEpoch?.value++;

    final packs = _packs;
    if (packs == null) {
      DebugLog.log(
        'LANGPACK',
        'no resolver yet; ${pack.id} takes effect on '
            'the next launch',
      );
      return;
    }
    packs.select(pack);
    packs.fallbackPackFor(pack);
    // A DISCOVERED pack has no seed text, so nothing is written into its folder
    // beyond the placeholders `createCustom` already made. An ASSET-backed
    // shipped pack (ru-en) has no Dart consts either, so the bundle IS the seed
    // and it has to be handed over here exactly as it is at boot.
    //
    // Passing neither is what made selecting ru-en do nothing: the folder was
    // created, every file was left absent, and every read then fell back to
    // eng-jp. So a Russian learner got the Japanese prompts, the Japanese topics
    // (self-seeded by `loadTopics` from the Japanese const) and the Japanese
    // levels. The ONLY symptom was a log line, and the picker showed the pair
    // as selected.
    // All disk work goes through ONE function, which boot also uses. The boot
    // path and the switch path had drifted — boot passed the bundle seeder and
    // the switch did not — and only boot was covered by a test, so selecting
    // ru-en created an empty folder and silently kept using English.
    final activation = PackActivation(
      resolver: packs,
      refsDir: _referencesDir,
      seedFromBundle: _bundleSeederFor(pack),
    );
    final content = await activation.run(pack);
    _content = content;
    // The roleplay controller is built long before any pack is loaded, so it
    // held a permanently null content and used the eng-jp consts for the intro,
    // the initiator and the approval words. Re-point it on every switch.
    _roleplay.setContent(content);
    _checksCache =
        null; // derived from _content, so it must not survive a switch
    _speech.setConfiguredChecks(_checks);

    final p = await activation.prompts();
    _masterPrompt = p['master']!;
    _suggestPrompt = p['suggest']!;
    _translatePrompt = p['translate']!;
    _explainPrompt = p['explain']!;
    _correctPrompt = p['correct']!;
    await _loadLevels(bundleSeed: _bundleSeederFor(pack));
    _brain.setSystemPrompt(_buildSystemPrompt());

    // The profile is what STT's cascade and the memory block read, so it has to
    // agree with the pair or the app describes the user as a Japanese speaker
    // while conversing in Russian.
    await _profile.setLanguagePair(pair);

    // Dictionaries are per pair, so the one open has to be the new pair's. Left
    // alone, switching to ru-en kept the Japanese dictionary answering -- and
    // with it, taps on Cyrillic that a Japanese dictionary cannot resolve and the
    // learner's English words it never had.
    await _ensureDictionary();

    if (mounted) setState(() {});
    DebugLog.log('LANGPACK', 'now running ${pack.id}');
  }

  /// Pair changed from the picker/settings. A chat is tied to the pair it was
  /// created with: retagging a transcript that is full of another language's
  /// context would make the next reply silently continue in the wrong language.
  /// An empty chat has nothing to corrupt, so it is simply retagged; a chat with
  /// history gets a NEW chat with the selected pair.
  Future<void> _applyPack(LanguagePack pack) async {
    if (_pack.id == pack.id) return;
    await _applyPairToApp(pack);
    if (!mounted) return;
    final store = _sessionStore;
    if (store.turns.isEmpty) {
      await store.setLanguagePair(pack.id);
      return;
    }
    DebugLog.log(
      'SESSION-PAIR',
      'pair changed to ${pack.id} — starting a new chat '
          'instead of retagging «${_sessionId}»',
    );
    // _resetSession tags the new chat with the new pack id and persists it
    // with a current timestamp. A second setLanguagePair here would write it
    // back with touchUpdatedAt:false and could race that save.
    _resetSession();
  }

  /// Opens the pair picker. A pack with a missing prompt file cannot be chosen
  /// there, and this method trusts that: selecting one is not a recoverable
  /// state, so the check belongs where the choice is made.
  Future<void> _openPairPicker() async {
    if (!mounted) return;
    final registry = PairRegistry(_referencesDir);
    final pairs = await registry.discover();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PairPickerPage(
          pairs: pairs,
          currentId: _pack.id,
          onSelected: _applyPack,
          onCreateCustom: (t, n) => registry.createCustom(target: t, native: n),
          onPacksChanged: () => registry.discover(),
          referencesDir: _referencesDir,
        ),
      ),
    );
    // A pack created inside the picker is not in the list we passed in, so
    // rebuild it: the new pair should be there, marked incomplete, next time.
    if (mounted) setState(() {});
  }

  /// Opens the level picker. Applies to the next reply, not retroactively.
  Future<void> _openLevelPicker() async {
    if (!mounted) return;
    final chosen = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => LevelPickerPage(
          level: _level,
          levels: _levels,
          onLevelChanged: _applyLevel,
        ),
      ),
    );
    if (chosen == null) return;
    // The page already called back, but setting it again from the route result
    // means the value is correct even if a host pushes the page without wiring
    // the callback.
    if (chosen != _level) _applyLevel(chosen);
  }

  /// Persists [v] and rebuilds the system prompt so the change takes effect on
  /// the next reply rather than the next launch.
  void _applyLevel(int v) {
    final c = clampLevel(v);
    _level = c;
    _brain.setSystemPrompt(_buildSystemPrompt());
    unawaited(_writeConfig(level: c));
    if (mounted) setState(() {});
  }

  /// Name shown in the ⋯ menu. Falls back to the id so the row never reads
  /// "Voice: " with nothing after it when the bank is unreadable.
  String get _currentVoiceName => voiceById(_voiceId)?.name ?? '$_voiceId';

  /// Opens the ONE TTS settings page. The Local/Online cards at the top switch
  /// providers (the same choice the hub's "Online voice" toggle makes); the
  /// body below is the matching voice picker + speed control. Every change is
  /// applied immediately, so it is heard on the next reply without a restart.
  Future<void> _openVoiceSettings() async {
    _speechSpeed = _speech.speed;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TtsSettingsPage(
          online: _onlineTts,
          onOnlineChanged: _setOnlineTts,
          voiceId: _voiceId,
          speed: _speechSpeed,
          voiceCount: _speech.voiceCount,
          localPlayerFactory: VoicePreviewPlayer.new,
          onVoiceChanged: (id) {
            _voiceId = _speech.setVoice(id);
            unawaited(_writeConfig(voiceId: _voiceId));
            setState(() {});
          },
          onSpeedChanged: (v) {
            _speechSpeed = _speech.setSpeed(v);
            unawaited(_writeConfig(ttsSpeed: _speechSpeed));
            setState(() {});
          },
          onlineVoice: _onlineVoice,
          onlineSpeed: _onlineSpeechSpeed,
          onlinePlayerFactory: OnlineVoicePreviewPlayer.new,
          onOnlineVoiceChanged: _setOnlineTtsVoice,
          onOnlineSpeedChanged: _setOnlineTtsSpeed,
          // Auditioning over a live reply would be two voices at once.
          onBeforePreview: _speech.stopPlayback,
          // Onboarding may have skipped the offline voice. Install it here
          // with the same verified downloader that fetched it before.
          paths: _paths,
          ttsDownloader: TtsModelCatalog.downloaderFor(_paths),
          onLocalTtsDownloaded: () async {
            final ok = await _speech.reloadLocalVoice();
            if (ok) unawaited(_generateVoicePreviews());
            if (mounted) setState(() {});
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _openDictationSettings() async {
    final missing = [
      for (final a in SttModelCatalog.all)
        if (!_paths.artifactExistsWithSize(
          SttModelCatalog.localPath(_paths, a),
          a.localSizeBytes,
        ))
          a,
    ];
    final neededBytes = missing.fold<int>(0, (s, a) => s + a.sizeBytes);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DictationSettingsPage(
          pair: _configuredPair,
          missing: missing,
          neededBytes: neededBytes,
          downloader: SttModelCatalog.downloaderFor(_paths),
          onDownloaded: () async {
            await _speech.reloadStt();
            if (mounted) setState(() {});
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _initSpeech() async {
    try {
      await _speech.init();
      // Now the bank is loaded, so its voice count is known and the stored
      // choice can be clamped into range.
      _voiceId = _speech.setVoice(_voiceId);
      _speechSpeed = _speech.setSpeed(_speechSpeed);
      // Generate voice preview clips if missing. This runs on every launch
      // but only synthesizes clips that don't already exist. The first launch
      // (right after onboarding) generates all of them.
      unawaited(_generateVoicePreviews());
    } catch (e) {
      if (mounted) {
        setState(() => _statusText = 'Speech init failed');
      }
    }
  }

  /// Syncs the four shipped prompts (`references/master.md`, `suggest.md`,
  /// `translate.md`, `correct.md`) from the dart consts and loads them, plus
  /// loads `references/user.md`. user.md is used ONLY for the target/native
  /// language pair that the STT script-check cascade needs — nothing from it
  /// is injected into the system prompt anymore, and it is NEVER rewritten
  /// here.
  ///
  /// Sync rule, Phase 21: the four prompts and the rest of the pack content live
  /// in `references/<pair>/`, one file each, and each is hash-tracked
  /// INDEPENDENTLY in that folder's `meta.json`.
  ///
  /// This replaced a single `promptHash` in config.json covering all four
  /// prompts at once, where any edit to any of them rewrote all four from the
  /// Dart consts and silently discarded every hand edit. That was the intended
  /// behaviour then and is actively harmful now, because a language pack is a
  /// folder the user is meant to adapt.
  ///
  /// The rule now: a file matching the shipped text follows the build; a file
  /// that differs belongs to the user and is never touched again; a missing file
  /// is restored. `PackMeta.decide` is the whole rule and has its own tests.
  Future<void> _initReferences() async {
    try {
      final support = await systemSupportDirectory();
      _referencesDir = '${support.path}/references';
      final dir = Directory(_referencesDir);
      if (!await dir.exists()) await dir.create(recursive: true);
      // The four vestigial subdirectories (curriculum/, modes/, scenarios/,
      // skills/) are DELETED here, guarded on being empty.
      //
      // They are from an abandoned earlier attempt at a per-language-pack layout
      // and have zero code references -- `curriculum.dart` and `modes.dart` are
      // stubs whose functions are called by nothing, and `scenarios/` is
      // superseded by `scenarios.jsonl`, which IS read. `scenarios/` sitting next
      // to `scenarios.jsonl` looked like a pack folder that was somehow broken.
      //
      // The emptiness guard is the point, and it is not paranoia. These folders
      // were recorded as EMPTY during planning and turned out to hold 13 files
      // of real content (~9 KB) from that earlier attempt. A deletion that
      // assumed they were empty would have thrown them away.
      for (final stale in LanguagePack.kVestigialReferenceDirs) {
        final d = Directory('$_referencesDir/$stale');
        try {
          if (!await d.exists()) continue;
          if (await d.list().isEmpty) {
            await d.delete();
            DebugLog.log('BOOT', 'removed empty vestigial dir $stale/');
          } else {
            DebugLog.log(
              'BOOT',
              'kept $stale/ — it has content, not vestigial',
            );
          }
        } catch (e) {
          // Locked or unreadable: leave it. Failing to tidy up is never worth
          // risking data over.
          DebugLog.log('BOOT', 'could not remove $stale/: $e');
        }
      }

      // Phase 21: the references live in a per-language-pair FOLDER, so a second
      // pair is a folder rather than a branch in the code. Migration runs FIRST
      // — seed first and the fresh seed would overwrite the file the migration
      // was about to move in, and the user's hand edits would be lost either way.
      //
      // The pack comes from CONFIG, not from a hardcoded constant. This is the
      // line that makes the pair real: before Stage 6b the config pair was read
      // and used only for STT's script check, so a user could be configured for
      // Russian and still be given the Japanese prompts from the Japanese folder.
      final pack = PairRegistry.resolve(
        _configuredPackId ?? _configuredPair.id,
      );
      // Compare LANGUAGES: a pack id (`eng-jp`) and a pair id (`en-ja`) can
      // never be string-equal even when they describe the same pair.
      if (LanguagePair(target: pack.target, native_: pack.native) !=
          _configuredPair) {
        DebugLog.log(
          'BOOT',
          'config pair ${_configuredPair.id} has no pack; '
              'using ${pack.id}',
        );
        _configuredPair = LanguagePair(
          target: pack.target,
          native_: pack.native,
        );
        _speech.setConfiguredLanguagePair(_configuredPair);
      }

      // Migration moves the pre-Phase-21 top-level files into the SHIPPED
      // pack's folder. A configured non-shipped pack has no legacy files to
      // move, and running it against a discovered folder would be a no-op at
      // best and a surprise at worst.
      if (pack.shipped) {
        await migrateLegacyFiles(
          refsDir: _referencesDir,
          packId: pack.id,
          files: LanguagePack.fileOrder,
        );
      }

      // The resolver is the ONE place language-specific files are read. It also
      // does the seeding and the migration bookkeeping, so this boot step stays
      // a sequence of named steps rather than a pile of file writes.
      // A DISCOVERED pack falls back to the shipped one per file, so a
      // half-written custom pack still produces a working conversation while
      // the user fills it in. The shipped pack is also its levels fallback, and
      // the skeleton predicate stops "TODO — not written yet" being sent to the
      // model as a system prompt. Every fallback logs.
      final packs = PackResolver(
        _referencesDir,
        pack: pack,
        fallbackPack: pack.shipped ? null : LanguagePack.fallback,
      );
      if (!pack.shipped) {
        // So a skeleton stub is never sent to the model as a system prompt.
        packs.useSkeletonPredicate(PairRegistry.isSkeleton);
      }
      // The SAME function the pair switch uses, so the two cannot drift. They
      // did, once, and only the boot path had a test.
      _packs = packs;
      final activation = PackActivation(
        resolver: packs,
        refsDir: _referencesDir,
        seedFromBundle: _bundleSeederFor(pack),
      );
      _content = await activation.run(pack);
      // Same reason as the switch path: the controller was constructed in
      // initState with `_content` still null, so a Russian learner's roleplay
      // intro and initiator came from the Japanese pack.
      _roleplay.setContent(_content);
      _checksCache = null;
      _speech.setConfiguredChecks(_checks);

      // The prompts keep their own async path (the resolver reads them per
      // turn, so a hand edit applies without a restart). Everything else is read
      // once, because it is only consulted when a feature is used.
      _masterPrompt = await packs.prompt('master');
      _suggestPrompt = await packs.prompt('suggest');
      _translatePrompt = await packs.prompt('translate');
      _explainPrompt = await packs.prompt('explain');
      _correctPrompt = await packs.prompt('correct');

      // User profile — language pair only (STT cascade).
      final userFile = File('$_referencesDir/user.md');
      if (!await userFile.exists()) {
        await userFile.writeAsString(UserProfileFile.defaultTemplate);
      }
      _profile = UserProfileFile('$_referencesDir/user.md');
      await _profile.load();
      // At boot the reopened CHAT's pair wins over the profile's saved lines:
      // the latter track the pair last used, which may belong to another chat.
      await _profile.setLanguagePair(_configuredPair);
      _speech.updateLanguagePair(_configuredPair);
      _refsReady = true;

      // The pack is resolved and the pair reconciled above, so this is the first
      // point at which "which dictionary" has an answer that is not a default.
      // Logged with both ids, because the failure this fixes was two parts
      // disagreeing with nothing to say so.
      DebugLog.log(
        'DICT',
        'pair ${_configuredPair.id} '
            'pack=${_pack.id} refsReady=$_refsReady',
      );
      await _ensureDictionary();

      await _ensureMistakeStore();
    } catch (e) {
      DebugLog.log('BOOT', 'init failed: $e');
    }
  }

  /// The system prompt: the editable master prompt with `{level}` resolved.
  ///
  /// The result is logged on every build, including the failure cases, so the
  /// level can be verified from the log rather than inferred from the model's
  /// behaviour. A build that resolved nothing is the case that matters: it means
  /// the user's `master.md` has no `{level}` in it, which is invisible from the
  /// outside.
  String _buildSystemPrompt() {
    final p = _masterPrompt.trim();
    final result = BrainContext.levelInjection(
      levels: _levels,
      level: _level,
      masterPromptOverride: p.isEmpty ? null : _masterPrompt,
      personalityText: _personalityStore.activeFor(_configuredPair.id).prompt,
    );
    final personality = _personalityStore.activeFor(_configuredPair.id);
    DebugLog.log(
      'PERSONALITY',
      'active=${personality.id} (${personality.name}) '
          'scope=${personality.scope.isEmpty ? "global" : personality.scope.join(",")} '
          'placeholderPresent=${p.contains(kPersonalityPlaceholder)} '
          'injected=${result.prompt.contains(personality.prompt.trim())}',
    );
    if (!result.applied) {
      DebugLog.log(
        'LEVEL',
        'NOT INJECTED: level=${_level} '
            'levelsLoaded=${_levels.length} '
            'placeholderPresent=${p.contains(kLevelPlaceholder)}',
      );
    } else {
      // The line the model actually receives, so the log shows the substituted
      // sentence rather than just the fact that something happened.
      final line = result.prompt
          .split('\n')
          .firstWhere(
            (l) => l.contains(
              _levels.isEmpty
                  ? kLevelPlaceholder
                  : (levelTextFor(_levels, _level) ?? kLevelPlaceholder),
            ),
            orElse: () => '',
          );
      DebugLog.log(
        'LEVEL',
        'level=${_level} replaced=${result.replaced} '
            '«${line.length > 160 ? "${line.substring(0, 160)}…" : line}»',
      );
    }
    return result.prompt;
  }

  /// Boots the selected provider. The stored provider (default online) decides
  /// whether to use the cloud or start the local llama-server. A selected
  /// online provider with no configuration is not warmed up at all.
  Future<void> _initLlm() async {
    if (_provider == _providerLocal) {
      await _startLocalProvider();
    } else if (!_onlineProviderMissing) {
      await _useOnlineProvider();
    }
  }

  /// One throwaway pre-warm request for the ACTIVE provider so the first real
  /// message doesn't pay model-init / kernel warmup + a full system-prompt
  /// prefill (and the online connection/TLS is already established). Uses the
  /// REAL assembled system prompt so llama-server can reuse that prefill on
  /// the first actual turn. Goes straight through the client — never touches
  /// the conversation session; the reply is discarded.
  Future<bool> _warmupBrain({bool local = false}) async {
    DebugLog.log('WARMUP', '«$_provider» start');
    // The local model is CPU/Metal-bound and the reply is discarded, so the
    // warmup uses a tiny prompt and a short cap: on a slow machine the full
    // system prompt could take minutes to prefill, which the user sees as
    // "warming up" forever. Online keeps the real prompt and the full token
    // budget — a reasoning model needs it to finish its thinking.
    if (local) {
      return warmupBrain(
        _brain.client,
        'You are a helpful assistant.',
        probe: 'Hello.',
        maxTokens: 64,
      );
    }
    return warmupBrain(
      _brain.client,
      _buildSystemPrompt(),
      probe: _content?.warmupProbe() ?? '今日は。',
    );
  }

  /// Finishes provider boot: points the client at the fresh provider, warms it
  /// up, and only THEN marks the app ready (the big button stays in its
  /// disabled loading state until warmup completes). For the online cloud a
  /// transient warmup failure still proceeds; for the local model the app stays
  /// blocked so the user can switch.
  Future<void> _finishProviderReady({
    required bool isLocal,
    required String baseUrl,
    String? localModelName,
  }) async {
    if (mounted) {
      final activeProv = _providerStore.activeProvider;
      // The model label must reflect reality: online → the active provider's
      // selected model; local → the GGUF actually loaded by llama-server.
      final model = isLocal
          ? (localModelName?.isNotEmpty == true ? localModelName! : 'local')
          : (activeProv?.activeModel ?? 'big-pickle');
      final onlineKey = isLocal ? null : activeProv?.apiKey;
      setState(() {
        _brain.client
          ..online = !isLocal
          ..baseUrl = baseUrl
          ..model = model
          ..apiKey = onlineKey
          ..streaming = false;
        // Compaction budget follows the ACTIVE window: the local server's fixed
        // 8k, or a much larger budget online so a cloud model is not forced to
        // forget context it could still have used.
        _brain.contextLimit = isLocal
            ? (AppPlatform.isAndroid
                  ? kAndroidLocalContextTokens
                  : kLocalContextTokens)
            : kOnlineContextTokens;
        _modelLoadStatus = isLocal
            ? 'Warming up local model…'
            : 'Connecting to AI…';
      });
    }
    final warmed = await _warmupBrain(local: isLocal);
    if (!mounted) return;
    final ready = warmed || !isLocal;
    setState(() {
      _brainReady = ready;
      _modelLoadStatus = ready
          ? (isLocal ? 'Ready' : 'Online AI ready')
          : 'Warmup failed — switch AI in settings or retry';
    });
  }

  /// Points the brain at the online provider (cloud).
  Future<void> _useOnlineProvider() {
    final activeProv = _providerStore.activeProvider;
    if (activeProv == null) {
      DebugLog.log('WARMUP', 'skipped: no online provider configured');
      if (mounted) {
        setState(() {
          _brainReady = false;
          _onlineProviderMissing = true;
          _modelLoadStatus = 'Online AI is not set up yet.';
        });
      }
      return Future.value();
    }
    _brain.client.configureProvider(activeProv);
    DebugLog.log(
      'PROVIDER-SWITCH',
      'online (${activeProv.name} → ${activeProv.baseUrl})',
    );
    return _finishProviderReady(isLocal: false, baseUrl: activeProv.baseUrl);
  }

  /// Starts the local llama-server on the SELECTED model and points the brain at
  /// it.
  ///
  /// A selected model whose file is absent is a stated failure naming the file
  /// and the directories searched, never a silent fall back to another model —
  /// falling back would mean answering in a model the user did not choose, which
  /// is worse than not answering.
  Future<void> _startLocalProvider() async {
    LocalModel? model;
    try {
      if (mounted) {
        setState(() {
          _modelLoadStatus = 'Preparing local model…';
        });
      }

      // The remembered selection wins ONLY when its file is actually here;
      // otherwise the first installed model runs and the switch is persisted.
      // Nothing installed is not a failed load — it is the download page,
      // reached through `_localModelsMissing`. What stays forbidden is trying
      // to run an uninstalled file, which used to "select" the default Gemma
      // on machines that never downloaded it and die on a bare Model-not-found.
      model = LocalModelCatalog.preferredInstalledFor(
        _localModelId,
        android: AppPlatform.isAndroid,
      );
      if (model == null) {
        DebugLog.log(
          'LLM-ENGINE',
          'local start skipped: no installed GGUF '
              'in ${LocalModelCatalog.searchedPaths().join(', ')}',
        );
        if (mounted) {
          setState(() {
            _localModelsMissing = true;
            _brainReady = false;
            _modelLoadStatus = 'No local model is installed.';
          });
        }
        return;
      }
      final chosen = model; // non-null after the guard above
      final modelPath = LocalModelCatalog.locate(chosen)!;
      if (chosen.id != _localModelId) {
        DebugLog.log(
          'LLM-ENGINE',
          'selection ${_localModelId ?? "(unset)"} '
              'is not installed -> running ${chosen.id}',
        );
        _localModelId = chosen.id;
        await _writeConfig(localModel: chosen.id);
      }
      _localModelsMissing = false;

      if (mounted) {
        setState(() => _modelLoadStatus = 'Starting ${chosen.displayName}…');
      }

      // Tell the user when the file they have is not the model they picked, so
      // a stale selection is visible rather than mysterious.
      DebugLog.log(
        'LLM-ENGINE',
        'local model=${chosen.id} (${chosen.displayName}) at $modelPath',
      );

      if (mounted) {
        setState(() => _modelLoadStatus = 'Loading model into memory…');
      }
      // Android uses LiteRT-LM in-process; desktop still spawns llama-server.
      // The returned URL is the same contract either way, so warmup and the
      // brain do not know which runtime is behind it.
      final String baseUrl;
      if (AppPlatform.isAndroid) {
        baseUrl = await _androidLlm.start(
          modelPath: modelPath,
          contextSize: kAndroidLocalContextTokens,
        );
      } else {
        final cores = Platform.numberOfProcessors;
        final threads = cores > 4 ? cores - 2 : cores;
        baseUrl = await _localLlm.start(
          modelPath: modelPath,
          contextSize: kLocalContextTokens,
          threads: threads,
        );
      }
      DebugLog.log(
        'PROVIDER-SWITCH',
        'local url=$baseUrl '
            'ctx=${AppPlatform.isAndroid ? kAndroidLocalContextTokens : kLocalContextTokens} '
            'engine=${AppPlatform.isAndroid ? 'litertlm' : 'llama.cpp'}',
      );
      final localName = modelPath
          .split('/')
          .last
          .replaceAll('.gguf', '')
          .replaceAll('.litertlm', '');
      await _finishProviderReady(
        isLocal: true,
        baseUrl: baseUrl,
        localModelName: localName,
      );
    } catch (e) {
      DebugLog.log('LLM-ENGINE', 'local init failed: $e');
      if (mounted) {
        // Hoisted before the closure: `model` is a captured write-from-outside
        // variable and would not promote inside the setState callback.
        final attempted = model?.displayName;
        setState(() {
          // Name the model that was attempted — "Model failed to load" with
          // no subject made a stub or corrupt GGUF indistinguishable from a
          // missing runtime, and left the user guessing which file to blame.
          _modelLoadStatus = attempted == null
              ? 'Model failed to load'
              : 'Model failed to load: $attempted';
          _brainReady = false;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Kill the LLM server synchronously on close. On Windows, SIGTERM is not
    // supported and the async _kill() may not complete before the process exits,
    // leaving orphan llama-server instances consuming RAM.
    _localLlm.stop();
    _androidLlm.stop();
    // Abort any in-flight hidden tool before the client/socket goes away.
    _tools.cancelAll();
    _lookupOverlay?.remove();
    _howToSayOverlay?.remove();
    _inputController.dispose();
    _inputFocus.dispose();
    _howToSayController.dispose();
    _howToSayFocus.dispose();
    _disposeRenameEditor();
    _brain.client.dispose();
    _speech.dispose();
    _lookupStore?.close();
    _lexiconStore?.close();
    _apiResolver?.dispose();
    _llmResolver?.dispose();
    _onlineTranslator?.dispose();
    _srsStore?.close();
    _historyAnimCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached ||
        state == AppLifecycleState.paused) {
      // Kill the LLM server when the app is backgrounded or closed. On
      // Windows, orphan processes accumulate otherwise.
      _localLlm.stop();
    }
  }

  Future<void> _generateVoicePreviews() async {
    // Android starts on the online voice; the local voice bank is not
    // downloaded, so there is nothing to preview.
    if (AppPlatform.isAndroid || !_speech.initialized) return;
    try {
      final present = await voicePreviewsPresent(_speech.voiceCount);
      if (present) return;
      await generateVoicePreviews(_speech, _speech.voiceCount);
    } catch (e) {
      DebugLog.log('TTS-PREVIEW', 'generation failed: $e');
    }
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
    // The old reply audio is no longer the current file — remove it so the
    // replay button disappears.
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
      _textInputOpen = false;
      _inputFocus.unfocus();
      // The user is starting their reply: clear the previous exchange so the
      // screen is clean until their new words + the reply land.
      _subtitleSentences = const [];
      _killSuggest();
      _awaitingUserTurn = true;
      // Kill the visual-only translate state too — same seam as the chips.
      _killTranslate();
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
      DebugLog.log('STT', 'transcription failed: $e');
      if (mounted) {
        // Keep the real error on screen long enough to be read/reported;
        // resetting immediately made STT failures look like "nothing happened".
        setState(() => _statusText = 'Speech error: $e');
        unawaited(
          Future<void>.delayed(const Duration(seconds: 5), () {
            if (mounted) _resetToIdle();
          }),
        );
      }
    }
  }

  /// Sends [text] through the normal pipeline (spoken, typed, or chip input).
  ///
  /// [displayText] is what the user SEES in their bubble, when it differs from
  /// what the model receives. Exactly one caller uses it: the roleplay
  /// initiator, where the user typed "yes" (or their own setting) and the model
  /// gets the generated roleplay instruction instead. The transcript records
  /// both halves, so a reload shows the same bubble AND restores the same
  /// model memory. Everything else — the model, TTS, the correction tool — sees
  /// [text] exactly as before.
  Future<void> _sendText(
    String text, {
    bool hidden = false,
    String? displayText,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final shown = (displayText ?? text).trim();
    if (shown.isEmpty) return;

    // Roleplay mode: while awaiting the user's choice after the intro, the
    // message is consumed by the hidden tool calls; the resulting roleplay
    // initiator becomes the REAL first user message of the session (see
    // _handleRoleplayChoice — which then re-enters _sendText with it).
    if (_mode == ChatMode.roleplay && _roleplay.awaitingChoice) {
      await _handleRoleplayChoice(trimmed);
      return;
    }

    // Fresh turn: the previous reply's chips + subtitles belong to the turn
    // that just ended — take them down (hint button returns for the new turn).
    // _killSuggest/_killTranslate both cancel ALL in-flight hidden tools
    // (LLM-B/C/D) — result invalidated AND request aborted.
    _killSuggest();
    _subtitleSentences = const [];
    _replyEpoch++;
    // Kill the visual-only translate state + any in-flight LLM-C call — same
    // seam as the chips: the user is starting a new turn.
    _killTranslate();
    _awaitingUserTurn = false;

    _inputController.clear();
    _textInputOpen = false;
    _inputFocus.unfocus();

    // 1. Add user message immediately so user sees it
    ChatMessage? addedUserMsg;
    setState(() {
      if (!hidden) {
        addedUserMsg = ChatMessage(role: MessageRole.user, text: shown);
        _messages.add(addedUserMsg!);
      }
      _speakMode = SpeakMode.thinking;
      _statusText = 'Thinking...';
    });
    // The transcript keeps both halves: `text` is the bubble, `contextText` is
    // what the model was given. Identical turns store only one.
    final turn = userTurnText(sent: trimmed, display: shown);
    // Captured BEFORE the append, so undo knows exactly where this turn lives in
    // the transcript. Reading it positionally later would be wrong: a roleplay
    // initiation stores a turn it never shows as a bubble.
    final myTurnIndex = _sessionStore.turns.length;
    unawaited(
      _sessionStore.append(
        StoredTurn(
          role: 'user',
          text: turn.text,
          contextText: turn.contextText,
        ),
      ),
    );
    addedUserMsg?.turnIndex = myTurnIndex;

    // 2. Create empty assistant message placeholder
    final assistantMsg = ChatMessage(role: MessageRole.assistant, text: '');
    setState(() => _messages.add(assistantMsg));

    // 2. LLM-A runs FIRST (blocks until reply is ready)
    try {
      // Fresh context every turn: re-read the four prompts (hand-edits apply on
      // the next message) and refresh the STT pair.
      //
      // Through the RESOLVER, not `File('$_referencesDir/master.md')`. That read
      // was left pointing at the top-level path by the move to per-pair folders,
      // where the file no longer exists — so it threw every turn, `catch (_) {}`
      // swallowed it, and the prompt silently kept its boot value. Nothing looked
      // broken, because the boot value is correct; edit-live was simply gone.
      // A test now pins the path, because "silently reads nothing" is the one
      // failure shape this whole phase keeps producing.
      _masterPrompt = await _packs?.prompt('master') ?? _masterPrompt;
      _suggestPrompt = await _packs?.prompt('suggest') ?? _suggestPrompt;
      _translatePrompt = await _packs?.prompt('translate') ?? _translatePrompt;
      _explainPrompt = await _packs?.prompt('explain') ?? _explainPrompt;
      _correctPrompt = await _packs?.prompt('correct') ?? _correctPrompt;
      await _profile.load();
      _speech.updateLanguagePair(_profile.languagePair);
      _brain.setSystemPrompt(_buildSystemPrompt());

      // The generation is captured BEFORE the await, because undo bumps it. If
      // the user hits undo while the model is still thinking, this turn must be
      // discarded when it lands -- otherwise the reply they just cancelled
      // arrives afterwards and rebuilds the conversation they undid.
      final gen = _tools.generation;
      final AssistantTurn turn;
      try {
        turn = await _brain.send(
          trimmed,
          onSpeak: _handleSpeak,
          // Checked inside `send`, so an undone turn is abandoned before it is
          // spoken, shown, or written into the model's memory.
          isStale: () => _tools.isStale(gen),
        );
      } on StaleTurnException catch (e) {
        // Expected whenever the user undoes a message that was still generating.
        // Not an error: the reply is discarded, the context was rolled back, and
        // this turn contributes nothing to anything.
        DebugLog.log(
          'UNDO-LATE',
          'discarded a reply for a turn the user had undone (${e.why})',
        );
        if (mounted) setState(() {});
        return;
      }

      if (!mounted || _tools.isStale(gen)) {
        DebugLog.log('UNDO-LATE', 'the turn finished after being undone');
        return;
      }

      final fullText = turn.speakText;
      final raw = turn.raw ?? '';

      // Suggestion chips are NOT automatic anymore: LLM-B only runs when the
      // user taps the hint (lightbulb) button — see [_requestSuggestion].
      // Nothing to do here; the next round starts back at the hint button
      // because [_killSuggest] cleared the chip at the top of this turn.
      final turnStructured = StructuredReply(
        speechText: turn.speakText,
        hasCorrection: turn.hasCorrection,
        suggestedReplies: const [],
      );

      ChatMessage? assistantDone;
      if (mounted) {
        assistantDone = ChatMessage(
          role: MessageRole.assistant,
          text: fullText,
          structured: turnStructured,
          sentences: SentenceSplitter.split(fullText),
        );
        final done = assistantDone;
        // The correction metadata describes what the user just said — attach it
        // to their message so UserTurnCard can animate it.
        final userIdx = _messages.lastIndexWhere((m) => m.isUser);
        final userMsg = userIdx >= 0 ? _messages[userIdx] : null;
        setState(() {
          _messages.last = done;
          if (userMsg != null) {
            _messages[userIdx] = ChatMessage(
              role: MessageRole.user,
              text: userMsg.text,
              structured: turnStructured,
              timestamp: userMsg.timestamp,
              correction: userMsg.correction,
              // Carried over explicitly. Without this the user's bubble is
              // rebuilt with no transcript reference the moment the reply lands,
              // undo has nothing to cut, and the button disappears -- which is
              // precisely backwards: the moment you most want to take a message
              // back is right after the app has answered it.
              turnIndex: userMsg.turnIndex,
              id: userMsg.id,
            );
          }
          _statusText = 'Speaking...';
        });

        // 3. Correction runs AFTER assistant bubble is shown (no flickering).
        // Roleplay sends the initiator as `text` while the user only sees
        // `shown`: that hidden, model-facing line is NOT user input and must
        // never be proofread. Use the display text and skip when they differ.
        if (_autoGrammarCheck &&
            shouldCorrectUserTurn(
              hidden: hidden,
              sent: trimmed,
              shown: shown,
            ) &&
            addedUserMsg != null) {
          final userMsgId = addedUserMsg!.id;
          final userText = shown;
          final gen = _tools.generation;
          unawaited(
            _checkCorrection(
              userMsgId: userMsgId,
              userText: userText,
              generation: gen,
            ),
          );
        }
      }

      // Muted: skip synthesis entirely. No network request to the TTS engine,
      // no audio encode/playback — the reply is already on screen as a bubble,
      // and we show its sentences in the card so the full text is readable.
      // This is the whole point of the mute switch: the reply lands as soon as
      // the model finishes instead of waiting for a voice it will never use.
      if (_ttsMuted) {
        if (mounted) {
          setState(() {
            _subtitleSentences =
                assistantDone?.sentences ?? SentenceSplitter.split(fullText);
            _speakMode = SpeakMode.idle;
            _statusText = 'Tap to speak';
          });
        }
        // No new audio, so drop any stale replay from an earlier reply — the
        // replay button must never offer a previous turn's voice.
        unawaited(_speech.clearReplayAudio());
        // Persist the completed assistant turn exactly once, same as the
        // spoken path — skipping TTS must not lose the turn from the session.
        unawaited(
          _sessionStore.append(
            StoredTurn(
              role: 'assistant',
              text: fullText,
              id: assistantMsg.id,
              raw: raw,
            ),
          ),
        );
        DebugLog.log(
          'TTS',
          'muted — skipped synthesis for '
              '${fullText.length}c reply',
        );
      } else if (fullText.isNotEmpty && mounted) {
        // The full <speech> block is available: synthesize it as ONE unit — a
        // single continuous synthesis reads the whole reply with no dropped
        // words. PCM streams back via callback, so first audio still lands
        // ~0.5–1 s after this. Subtitles populate only on the real audio start.
        try {
          await _speech.speakStreamed(
            fullText,
            onFirstAudio: () {
              if (!mounted) return;
              setState(() {
                _subtitleSentences = assistantDone?.sentences ?? const [];
                _speakMode = SpeakMode.playing;
                _statusText = 'Playing...';
              });
            },
          );
          if (mounted) {
            setState(() {
              _speakMode = SpeakMode.idle;
              _statusText = 'Tap to speak';
              // Phase 9: chips come EXCLUSIVELY from the flip tool (LLM-B)
              // that ran during TTS and already set _cannedReplies. The
              // structured turn carries no suggestions — never overwrite.
            });
          }
          // Persist the completed assistant turn exactly once.
          unawaited(
            _sessionStore.append(
              StoredTurn(
                role: 'assistant',
                text: fullText,
                id: assistantMsg.id,
                raw: raw,
              ),
            ),
          );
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
        unawaited(
          _sessionStore.append(
            StoredTurn(
              role: 'assistant',
              text: fullText,
              id: assistantMsg.id,
              raw: raw,
            ),
          ),
        );
        _resetToIdle();
      }
    } catch (e) {
      // Errors (including a local model failure) and unmarked model output must
      // NEVER reach the user or the TTS. Only the special "Sorry" message is
      // shown, and never read aloud.
      await _speech.stopStreaming();
      final isFreeTier = _isFreeTierError(e);
      if (mounted) {
        if (isFreeTier && _provider == _providerOnline) {
          setState(() {
            _messages.last = ChatMessage(
              role: MessageRole.assistant,
              text:
                  'Free tier blocked. Pick a working model or switch to '
                  'Local in ⋯ → AI Settings.',
            );
          });
          showAppToast(
            context,
            'Free tier blocked — try another model or Local.',
            icon: Icons.cloud_off_rounded,
            duration: const Duration(seconds: 8),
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

  void _handleSpeak(String speak) {
    if (!mounted) return;
    setState(() {
      _messages.last = ChatMessage(role: MessageRole.assistant, text: speak);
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
        // Kill visual-only translate state (same seam as the chips).
        _killTranslate();
      });
    }
  }

  /// Deterministic fallback chip when the flip tool (LLM-B) fails or returns
  /// unusable text. Roleplay turns draw from the Japanese user-voice pool,
  /// free mode from the language-neutral pool. Rotated by epoch so repeats
  /// across turns don't loop on one line.
  String _fallbackSuggestion() {
    // From the pack's `user-voice.json`, not the consts. Roleplay chips are
    // written as lines the USER would say in the target language, so an English
    // pool under a Russian lesson offers chips the user cannot use.
    final pool = _mode == ChatMode.roleplay
        ? (_content?.userVoicePool() ?? userVoicePool)
        : (_content?.genericFallbackPool() ?? genericFallbackPool);
    return pool[_replyEpoch % pool.length];
  }

  /// Kills any in-flight hidden tool call and resets the visual-only tool
  /// state (translate flip and explain bubbles). Fired at the same seams as the
  /// LLM-B suggestion flip: STT start, a newly typed user message, reset, and
  /// new session. Mutates fields only — call inside an existing setState (or a
  /// new one) as needed.
  void _killTranslate() {
    // Kills ALL hidden tools, not just translate: every seam that calls this is
    // a turn boundary, and the server has one generation slot, so an abandoned
    // tool call would otherwise sit in front of the user's next message.
    _tools.cancelAll();
    _showingTranslatedId = null;
    _translateLoadingId = null;
    _translatedById.clear();
    _explainLoadingId = null;
    _explainedById.clear();
    _hiddenExplanations.clear();
    _resetHowToSayState();
  }

  /// Kills any in-flight hint (LLM-B) call and clears the suggestion chip.
  /// Fired at the same seams as [_killTranslate]: STT start, a newly typed
  /// user message, chip tap, reset, and new session. The next round therefore
  /// always starts back at the hint button — a chip is only ever visible for
  /// the LLM-A message it was explicitly requested for.
  void _killSuggest() {
    _tools.cancelAll();
    _suggestLoadingId = null;
    _grammarLoadingId = null;
    _cannedReplies = const [];
    _resetHowToSayState();
  }

  /// Speaks one dictionary word in the language being learned. A lookup result
  /// carries no language code, so the active pair's target is the only honest
  /// choice; the forced code skips the pair-restricted labeler for this single
  /// word.
  Future<void> _speakLookupWord(String word) =>
      _speakWordWithLanguage(word, _configuredPair.target);

  /// Cards remember the language they were created in, which can differ from
  /// the pair active now — so use the card's own code here.
  Future<void> _speakWordWithLanguage(String word, String languageCode) async {
    final text = word.trim();
    if (text.isEmpty || languageCode.isEmpty) return;
    try {
      await _speech.speak(text, lang: languageCode);
    } catch (e) {
      DebugLog.log('TTS-WORD', 'card word failed: $e');
      if (mounted) {
        showAppToast(
          context,
          'Could not speak that word',
          icon: Icons.error_outline_rounded,
        );
      }
    }
  }

  /// Hide the word-lookup popup (no-op when already hidden).
  void _dismissLookup() {
    _lookupOverlay?.remove();
    _lookupOverlay = null;
    if (_lookupActive == null && _lookupAnchorGlobal == null) return;
    setState(() {
      _lookupActive = null;
      _lookupAnchorGlobal = null;
    });
  }

  /// A network-backed tap: open the card immediately with a spinner, then let
  /// [_handleLookup] replace it with the answer when it arrives.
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

  /// A bubble tap resolved a word → show the popup anchored above it.
  ///
  /// Taps that land inside the CURRENTLY OPEN popup (e.g. its ✕ button) are
  /// ignored here: the tap also reaches the card's opaque GestureDetector, and
  /// re-showing would race the popup's own close handling and make ✕ look
  /// dead. The ✕ InkWell dismisses via [onClose]; body taps on the popup are
  /// no-ops.
  void _handleLookup(
    LookupResult result,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  ) {
    final popupBox = _popupKey.currentContext?.findRenderObject() as RenderBox?;
    // An in-flight answer must always replace its own loading/status card.
    // The guard is only for taps that land on a finished card's ✕ button.
    final finishedCardOpen =
        _lookupActive?.presentation == LookupCardPresentation.definition;
    if (popupBox != null && popupBox.attached && finishedCardOpen) {
      if (popupBox.paintBounds.contains(popupBox.globalToLocal(tapGlobal))) {
        return;
      }
    }
    setState(() {
      _lookupActive = result;
      _lookupAnchorGlobal = anchorGlobal;
      _lookupBubbleText = bubbleText;
    });
    _refreshLookupOverlay();
  }

  /// Hosts the word popup in the app [Overlay] (NOT in the card Stack): the
  /// popup can grow beyond the card, and taps outside a Stack's own bounds
  /// never hit-test — which is exactly why the ✕ button was dead. The Overlay
  /// covers the whole screen so every pixel of the popup is tappable.
  ///
  /// The card is placed by [PopupPlacement] at its full size: above the word
  /// when there is room, below it near the top edge, and always clamped inside
  /// the safe area so the whole card is visible regardless of where the word
  /// sits. On a window too small for the full card, [PopupPlacement.fitScale]
  /// reduces it uniformly. Scaling the whole widget (not just its width) keeps
  /// all proportions.
  void _refreshLookupOverlay() {
    _lookupOverlay?.remove();
    _lookupOverlay = null;
    final result = _lookupActive;
    final anchor = _lookupAnchorGlobal;
    if (result == null || anchor == null || !_lookupReady) return;
    if (!mounted) return;
    final media = MediaQuery.of(context);
    final naturalSize = const Size(
      kWordLookupPopupWidth,
      kWordLookupPopupHeight,
    );
    final effectiveScale = PopupPlacement.fitScale(
      screen: media.size,
      padding: media.padding,
      naturalSize: naturalSize,
      scale: kWordLookupPopupScale,
    );
    final pos = PopupPlacement.place(
      anchor: anchor,
      screen: media.size,
      padding: media.padding,
      naturalSize: naturalSize,
      scale: effectiveScale,
    );
    // Loading / "no definition" / offline cards have no entry and cannot be
    // added to the deck. Only a real definition gets the button.
    final isDefinition =
        result.presentation == LookupCardPresentation.definition &&
        result.entries.isNotEmpty;
    final alreadyInDeck =
        isDefinition &&
        _srsStore?.findByExpression(result.primary.expression) != null;
    final bubbleText = _lookupBubbleText;
    _lookupOverlay = OverlayEntry(
      builder: (_) => Stack(
        children: [
          // Tapping anywhere outside the popup closes it.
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
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.96, end: 1),
              duration: AppMotion.durationFor(context, AppMotion.quick),
              curve: AppMotion.enter,
              builder: (context, scale, child) => Opacity(
                opacity: scale.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: effectiveScale * scale,
                  alignment: Alignment.topLeft,
                  child: child,
                ),
              ),
              child: GestureDetector(
                onTap: () {},
                child: WordLookupPopup(
                  key: _popupKey,
                  result: result,
                  onClose: _dismissLookup,
                  onSpeak: isDefinition
                      ? () => _speakLookupWord(result.primary.expression)
                      : null,
                  alreadyInDeck: alreadyInDeck,
                  onAddToDeck: !isDefinition || alreadyInDeck
                      ? null
                      : () {
                          final srs = _srsStore;
                          if (srs == null) return;
                          final primary = result.primary;
                          final groups = parseJitendexGroups(primary.glossary);
                          String glosses;
                          if (groups.isNotEmpty) {
                            final first = groups.first;
                            final gl = first.senses.isNotEmpty
                                ? first.senses.first.glosses.join(', ')
                                : '';
                            glosses = gl.isNotEmpty
                                ? gl
                                : primary.glossTexts.join(' | ');
                            if (first.senses.length > 1) {
                              glosses +=
                                  ' | ${first.senses.skip(1).map((s) => s.glosses.join(', ')).join(' | ')}';
                            }
                          } else {
                            glosses = primary.glossTexts.join(' | ');
                          }
                          final sentence = _contextSentenceFor(
                            bubbleText,
                            result.start,
                          );
                          final now = DateTime.now().millisecondsSinceEpoch;
                          if (srs.findByExpression(primary.expression) !=
                              null) {
                            showAppToast(
                              context,
                              'Already in deck',
                              icon: Icons.info_outline_rounded,
                            );
                            return;
                          }
                          srs.insertCard(
                            expression: primary.expression,
                            reading: primary.reading,
                            glossesJson: glosses,
                            contextSentence: sentence,
                            nowMs: now,
                            languageCode: _configuredPair.target,
                          );
                          showAppToast(
                            context,
                            'Added ${primary.expression} to deck',
                          );
                          _refreshLookupOverlay();
                          // One more word waiting to be learned.
                          _refreshBadges();
                        },
                ),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_lookupOverlay!);
  }

  /// A bubble tap resolved nothing → hide any open popup. Also called at kill
  /// seams via [_killTranslate] so swaps don't leave stale popups hanging.
  void _handleLookupMiss() => _dismissLookup();

  // ------------------------------------------------------- How to say that

  /// Opens the small "How to say that" window over the chat. The page stays
  /// visible behind it; only the overlay is inserted, no route is pushed.
  void _openHowToSay() {
    _dismissLookup();
    _killSuggest();
    setState(() {
      _howToSayController.clear();
      _howToSayPhrase = '';
      _howToSayTranslation = null;
      _howToSayExplanation = null;
      _howToSayPhase = HowToSayPhase.idle;
      _howToSayListening = false;
      _howToSayOpen = true;
    });
    _refreshHowToSayOverlay();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _howToSayFocus.requestFocus();
    });
  }

  /// Rebuilds the window with the current phase/results. Called on every state
  /// change so "Translating…" → translation → "Explaining…" is visible.
  void _refreshHowToSayOverlay() {
    _howToSayOverlay?.remove();
    _howToSayOverlay = null;
    // Only ever rebuild a window the user actually opened. Without this flag a
    // settings switch (or any other state change that calls through here) would
    // insert the overlay and make it look like the tool had been launched.
    if (!_howToSayOpen || !mounted) return;
    final media = MediaQuery.of(context);
    final cs = Theme.of(context).colorScheme;
    final nativeName = LanguagePair.nameOf(_configuredPair.native_);
    final targetName = LanguagePair.nameOf(_configuredPair.target);
    _howToSayOverlay = OverlayEntry(
      builder: (_) => Stack(
        children: [
          // Outside taps close and force-stop, exactly like the ✕.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closeHowToSay,
              child: Container(color: cs.scrim.withValues(alpha: 0.32)),
            ),
          ),
          Positioned.fill(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16 + media.padding.top,
                  16,
                  16 + media.padding.bottom,
                ),
                child: GestureDetector(
                  onTap: () {},
                  child: HowToSayPopup(
                    nativeLanguageName: nativeName,
                    targetLanguageName: targetName,
                    controller: _howToSayController,
                    focusNode: _howToSayFocus,
                    phase: _howToSayPhase,
                    autoExplain: _howToSayAutoExplain,
                    listening: _howToSayListening,
                    translation: _howToSayTranslation,
                    explanation: _howToSayExplanation,
                    lookupEngine: _lookupResolver,
                    onLookup: _handleLookup,
                    onMissedTap: _handleLookupMiss,
                    onLookupPending: _handleLookupPending,
                    onClose: _closeHowToSay,
                    onTranslate: _runHowToSayTranslate,
                    onExplain: _runHowToSayExplain,
                    onUse: _useHowToSayTranslation,
                    onMic: _toggleHowToSayListening,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_howToSayOverlay!);
  }

  /// Closes the window and force-stops ANY work it started, including both LLM
  /// calls and the native-language microphone. Same cancel seam as Undo.
  Future<void> _closeHowToSay() async {
    _howToSayOverlay?.remove();
    _howToSayOverlay = null;
    _tools.cancelAll();
    if (_speech.isRecording) {
      try {
        await _speech.stopRecordingAndTranscribe(
          forcedLanguage: _configuredPair.native_,
        );
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _howToSayPhase = HowToSayPhase.idle;
      _howToSayListening = false;
    });
    _howToSayFocus.unfocus();
  }

  /// Drop the visual state at a turn boundary. Cancellation itself is already
  /// done by [_killSuggest]/[_killTranslate], which call cancelAll().
  void _resetHowToSayState() {
    _howToSayOverlay?.remove();
    _howToSayOverlay = null;
    _howToSayPhase = HowToSayPhase.idle;
    _howToSayTranslation = null;
    _howToSayExplanation = null;
    _howToSayListening = false;
  }

  /// Push-to-talk for the tool: exactly ONE language is considered. The forced
  /// language is the active pair's native one, so neither LID nor the
  /// target-first cascade can pull in the language being learned.
  Future<void> _toggleHowToSayListening() async {
    if (_howToSayListening || _speech.isRecording) {
      if (!_speech.isRecording) {
        if (mounted) {
          setState(() {
            _howToSayListening = false;
            _refreshHowToSayOverlay();
          });
        }
        return;
      }
      final text = await _speech.stopRecordingAndTranscribe(
        forcedLanguage: _configuredPair.native_,
      );
      DebugLog.log(
        'HOWTO-MIC',
        'stopped: «$text» forced=${_configuredPair.native_}',
      );
      if (!mounted) return;
      setState(() {
        _howToSayListening = false;
        if (text.trim().isNotEmpty) {
          _howToSayController.text = text.trim();
        }
        // Rebuild the overlay so the mic icon and the transcribed text update;
        // without this the window looked frozen even though recording worked.
        _refreshHowToSayOverlay();
      });
      return;
    }
    // Same interruption as the main Speak button: a running reply must not
    // hold the microphone or leak into this tool's recording.
    try {
      await _speech.stopStreaming();
    } catch (_) {}
    try {
      await _speech.stopPlayback();
    } catch (_) {}
    final started = await _speech.startRecording();
    DebugLog.log('HOWTO-MIC', 'start=$started');
    if (!started) {
      if (mounted) {
        showAppToast(context, 'Mic permission denied', icon: Icons.mic_off);
      }
      return;
    }
    unawaited(_speech.prewarmStt());
    if (!mounted) return;
    setState(() {
      _howToSayListening = true;
      _refreshHowToSayOverlay();
    });
  }

  /// Call 1, then — when auto-explain is on — call 2, with ONE harness token
  /// and generation across both. The UI is updated between the calls so the
  /// translation appears while "Explaining…" runs.
  Future<void> _runHowToSayTranslate() async {
    final phrase = _howToSayController.text.trim();
    if (phrase.isEmpty || _howToSayPhase == HowToSayPhase.translating) return;
    final gen = _tools.generation;
    setState(() {
      _howToSayPhrase = phrase;
      _howToSayTranslation = null;
      _howToSayExplanation = null;
      _howToSayPhase = HowToSayPhase.translating;
      _refreshHowToSayOverlay();
    });
    final token = _tools.start();
    String? translation;
    try {
      translation = await translateHowToSayPhrase(
        client: _brain.client,
        phrase: phrase,
        systemPrompt: howToSayTranslatePrompt,
        nativeLang: _configuredPair.native_,
        targetLang: _configuredPair.target,
        cancelToken: token,
      );
    } finally {
      _tools.done(token);
    }
    if (!mounted || _tools.isStale(gen)) return;
    if (translation == null) {
      setState(() {
        _howToSayPhase = HowToSayPhase.error;
        _refreshHowToSayOverlay();
      });
      return;
    }
    setState(() {
      _howToSayTranslation = translation;
      _howToSayPhase = _howToSayAutoExplain
          ? HowToSayPhase.explaining
          : HowToSayPhase.translated;
      _refreshHowToSayOverlay();
    });
    _saveHowToSayCard(phrase, translation);
    if (_howToSayAutoExplain) {
      await _runHowToSayExplain();
    }
  }

  /// Every "How to say" result becomes a review-only card: front is the
  /// native phrase the learner typed, back is the target-language translation.
  /// It never enters Study All or a language's card list — only the dedicated
  /// "Review how to say it" queue on the Cards page.
  void _saveHowToSayCard(String phrase, String translation) {
    final store = _srsStore;
    if (store == null || phrase.isEmpty || translation.isEmpty) return;
    if (store.findByExpressionAndCategory(phrase, SrsCardCategory.howToSay) !=
        null) {
      return;
    }
    store.insertCard(
      expression: phrase,
      reading: '',
      glossesJson: translation,
      contextSentence: '',
      nowMs: DateTime.now().millisecondsSinceEpoch,
      // The back of the card is the target-language translation; the speaker
      // button voices the back, so store the target language code.
      languageCode: _configuredPair.target,
      category: SrsCardCategory.howToSay,
    );
    if (mounted) {
      showAppToast(context, 'Saved to “Review how to say it”');
    }
  }

  /// Call 2 on its own. Reached automatically after translating, or manually
  /// from the "Explain translation" button when auto-explain is off.
  Future<void> _runHowToSayExplain() async {
    final translation = _howToSayTranslation?.trim();
    // No phase guard here: the automatic path sets `explaining` immediately
    // before calling this method, so a guard on that phase would silently skip
    // the second call. The manual button is only offered in the states where a
    // new explanation actually makes sense.
    if (translation == null || translation.isEmpty) return;
    final gen = _tools.generation;
    setState(() {
      _howToSayExplanation = null;
      _howToSayPhase = HowToSayPhase.explaining;
      _refreshHowToSayOverlay();
    });
    final token = _tools.start();
    String? explanation;
    try {
      explanation = await explainHowToSayTranslation(
        client: _brain.client,
        phrase: _howToSayPhrase,
        translation: translation,
        systemPrompt: howToSayExplainPrompt,
        nativeLang: _configuredPair.native_,
        targetLang: _configuredPair.target,
        cancelToken: token,
      );
    } finally {
      _tools.done(token);
    }
    if (!mounted || _tools.isStale(gen)) return;
    setState(() {
      _howToSayExplanation = explanation;
      _howToSayPhase = HowToSayPhase.explained;
      _refreshHowToSayOverlay();
    });
  }

  /// The translation becomes an ordinary user turn — the exact same pipeline
  /// a typed or spoken reply uses. The window closes first.
  Future<void> _useHowToSayTranslation() async {
    final translation = _howToSayTranslation?.trim();
    if (translation == null || translation.isEmpty) return;
    await _closeHowToSay();
    if (!mounted) return;
    await _sendText(translation);
  }

  /// Toggle button on an LLM-A bubble (VISUAL ONLY — never touches TTS,
  /// session context, or the spoken reply).
  ///
  /// First tap: if the message contains Japanese, run the hidden LLM-C
  /// translate call and, when it finishes, swap the bubble's displayed text
  /// to the all-English version. Second tap: show the original mixed text
  /// again. Bubbles with no Japanese show no button and never make a call.
  Future<void> _toggleTranslate(ChatMessage message) async {
    final id = message.id;
    // A popup anchored to the old card text would be stale after the swap.
    _dismissLookup();
    // Tap while already showing the translation → back to the original.
    if (_showingTranslatedId == id) {
      setState(() => _showingTranslatedId = null);
      return;
    }
    // Already translated this turn → just swap the display back on.
    if (_translatedById.containsKey(id)) {
      setState(() => _showingTranslatedId = id);
      return;
    }
    // App-side gate. A same-script pair cannot use "contains a Latin letter"
    // here: an all-English reply must not be sent to either provider.
    if (!hasTargetLanguageText(
      text: message.text,
      target: _configuredPair.target,
      native: _configuredPair.native_,
    )) {
      return;
    }
    final gen = _tools.generation;
    setState(() => _translateLoadingId = id);
    final token = _tools.start();
    String? translated;
    try {
      if (_onlineTranslations) {
        // Whole reply in one call, no LLM tokens, no thinking. The parser
        // returns ONLY dt=t — no dictionary senses or notes reach the user.
        final translator = _onlineTranslator ??= HttpGoogleFetcher();
        final result = await translator.fetch(
          message.text,
          '${_configuredPair.target}|${_configuredPair.native_}',
        );
        final text = result.primary.trim();
        // Google echoes a reply that is already in the native language.
        // No echo means no card, exactly like the LLM tool's behaviour.
        translated = text.isEmpty || text == message.text.trim() ? null : text;
      } else {
        translated = await translateToEnglish(
          client: _brain.client,
          message: message.text,
          systemPrompt: _translatePrompt,
          targetLang: _configuredPair.target,
          nativeLang: _configuredPair.native_,
          cancelToken: token,
        );
      }
    } catch (e) {
      DebugLog.log('TRANSLATE', 'online translation failed: $e');
      translated = null;
    } finally {
      _tools.done(token);
    }
    if (!mounted || _tools.isStale(gen)) return;
    setState(() {
      _translateLoadingId = null;
      if (translated != null) {
        _translatedById[id] = translated;
        _showingTranslatedId = id;
      }
    });
  }

  /// Translate toggle on the MAIN page's reply card (the LLM-A text the user
  /// actually reads while chatting). Reuses the exact same visual-only flip as
  /// the history bubbles (`_toggleTranslate`): the displayed sentences are
  /// derived from translate state at build time, so the swap is guaranteed.
  Future<void> _toggleMainTranslate(ChatMessage message) =>
      _toggleTranslate(message);

  /// LLM-E explain: first tap runs the contextless breakdown of this assistant
  /// message and shows it in its own bubble; later taps minimize/expand that
  /// bubble. The result is visual-only state keyed by message id — it never
  /// enters the session, TTS, or the mistake bank.
  Future<void> _toggleExplain(ChatMessage message) async {
    final id = message.id;
    if (_explainedById.containsKey(id)) {
      // Result is cached: only flip visibility. No LLM call, no regeneration.
      setState(() {
        if (_hiddenExplanations.contains(id)) {
          _hiddenExplanations.remove(id);
        } else {
          _hiddenExplanations.add(id);
        }
      });
      return;
    }
    if (_explainLoadingId == id) return;
    final gen = _tools.generation;
    setState(() => _explainLoadingId = id);
    final token = _tools.start();
    final String? explained;
    try {
      explained = await explainMessage(
        client: _brain.client,
        message: message.text,
        systemPrompt: _explainPrompt,
        targetLang: _configuredPair.target,
        nativeLang: _configuredPair.native_,
        cancelToken: token,
      );
    } finally {
      _tools.done(token);
    }
    if (!mounted || _tools.isStale(gen)) return;
    setState(() {
      _explainLoadingId = null;
      if (explained != null) {
        _explainedById[id] = explained;
        _hiddenExplanations.remove(id);
      }
    });
  }

  /// Same handler for the main reply card's Explain button.
  Future<void> _toggleMainExplain(ChatMessage message) =>
      _toggleExplain(message);

  Future<void> _handleReplay(
    String? path,
    String text,
    String messageId,
  ) async {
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

  /// Builds a UI message from a stored turn. Assistant turns are enriched with
  /// the parsed structured metadata (re-parsed from `raw`) when it matches the
  /// stored spoken text; otherwise they render as plain text (graceful degrade).
  ChatMessage _messageFromTurn(StoredTurn t, int turnIndex) {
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
      sentences: SentenceSplitter.split(t.text),
      timestamp: t.timestamp,
      turnIndex: turnIndex,
    );
  }

  void _resetSession() {
    _brain.reset();
    _roleplay.cancel();
    _sessionId = 's${DateTime.now().millisecondsSinceEpoch}';
    DebugLog.log('SESSION-NEW', '«$_sessionId»');
    _sessionStore = SessionStore(_storage, _sessionId)
      // Which PACK produced this transcript. The pair id (`en-ja`) and the pack
      // id (`eng-jp`) are different strings; storing the wrong one makes boot
      // reconcile against a value that can never match and reopen an old chat.
      ..languagePairId = _pack.id;
    // A fresh session must be written with a current updatedAt, otherwise
    // latestSessionId() reopens the previous chat on the next launch — the
    // literal "new chat still in the previous pair" bug.
    unawaited(_sessionStore.save());
    // Opening/creating another chat retires any abandoned zero-message chats,
    // including the one we just left, while keeping the new current chat.
    _storage.deleteEmptySessions(keepId: _sessionId);
    unawaited(_speech.clearReplayAudio());
    setState(() {
      _mode = ChatMode.free;
      _messages.clear();
      _speakMode = SpeakMode.idle;
      _statusText = 'Tap to speak';
      _showHistory = false;
      _replayingReply = false;
      _killSuggest();
      _subtitleSentences = const [];
      _awaitingUserTurn = false;
      _textInputOpen = false;
      // New session: kill visual-only translate state too (matches the
      // suggestion-flip seam).
      _killTranslate();
    });
    _historyAnimCtrl.reverse();
  }

  /// Flush the user: deletes all memory and session files, keeps config +
  /// master prompt + models, and starts fresh as if the app just launched.
  /// Bumped when settings that the startup gate reads change, so `Startup`
  /// re-runs its check instead of waiting for the next launch.
  ValueNotifier<int>? _settingsEpoch;

  Future<void> _flushUser() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset everything?'),
        content: const Text(
          'Deletes all chats, your mistakes and your review cards, and '
          'returns the app to first-launch setup.\n\n'
          'Downloaded models are kept, so you will not have to fetch them '
          'again.',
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
      DebugLog.log('FLUSH-START', 'root=${_storage.path} (sessions)');
      await _storage.flushUser();
      // Reset user.md to the fresh template. The master prompt is untouched.
      await _profile.reset();
      // Mistakes and review cards.
      //
      // A reset that leaves a full deck behind is a reset the user does not
      // believe: they press it, see the same cards due, and conclude it did
      // nothing. Both stores are optional — they are null in some test setups —
      // so both are guarded.
      await _mistakeStore?.clear();
      const mistakesCleared = true;
      final srs = _srsStore;
      var cardsCleared = 0;
      if (srs != null) {
        cardsCleared = srs.totalCount;
        srs.clearAll();
      }
      DebugLog.log(
        'FLUSH-RESET',
        'mistakes cleared=$mistakesCleared  cards cleared=$cardsCleared',
      );
      // Clear the onboarding marker.
      //
      // The dialog above promises "returns the app to a fresh first-launch
      // state", and it did not: `onboarded` stayed true, so the next launch went
      // straight to the chat screen with no setup and no way to see it. The
      // promise is now kept — and Reset is also how onboarding gets re-opened for
      // testing, which is why it has to clear this and not just the chats.
      final cfg = (await _storage.readJson(_storage.configFile())) ?? {};
      cfg.remove('onboarded');
      await _storage.writeJson(_storage.configFile(), cfg);
      // Tell whoever owns the startup gate, so it re-evaluates NOW instead of at
      // the next launch.
      _settingsEpoch?.value++;

      // Phase 21 Stage 4: the pair now lives in config.json as well, and
      // _flushUser never touched config. Without this, Reset leaves user.md
      // saying "Target language: Japanese" while the app behaves as whatever
      // pair was configured — the two disagreeing with no indication why.
      await _writeConfig(
        provider: _providerLocal,
        languagePair: const LanguagePair(
          target: LanguagePair.engJpFallbackTarget,
          native_: LanguagePair.engJpFallbackNative,
        ),
        // Reset returns the pair to eng-jp, so the pack id must return with it.
        // Without this the default was `_pack.id` — the pack in use BEFORE the
        // reset — so a Russian session would be left configured `en`/`ru` with
        // `packId: ru-en`, and the next launch would load ru-en's prompts under a
        // pair that claims to be the Japanese one. Exactly the mismatch
        // `pair_switch_config_test.dart` gates against.
        packId: LanguagePack.fallback.id,
      );
      _provider = _providerLocal;
      _configuredPair = const LanguagePair(
        target: LanguagePair.engJpFallbackTarget,
        native_: LanguagePair.engJpFallbackNative,
      );
      _configuredPackId = LanguagePack.fallback.id;
      _speech.setConfiguredLanguagePair(_configuredPair);
      _brain.reset();
      _roleplay.cancel();
      _brain.setSystemPrompt(_buildSystemPrompt());
      _sessionId = 'main';
      _sessionStore = await openSessionInto(
        storage: _storage,
        id: _sessionId,
        brain: _brain,
      );
      await _speech.clearReplayAudio();
      if (mounted) {
        setState(() {
          _mode = ChatMode.free;
          // Every chat is gone, so there is nothing to resume: the start menu
          // becomes the page again, exactly like a first launch.
          _needsStartChoice = true;
          _messages.clear();
          _speakMode = SpeakMode.idle;
          _statusText = 'Tap to speak';
          _showHistory = false;
          _replayingReply = false;
          _killSuggest();
          _subtitleSentences = const [];
          _awaitingUserTurn = false;
          _textInputOpen = false;
          // Reset-everything also retires the translate tool: it used to
          // survive a full wipe.
          _killTranslate();
        });
        _historyAnimCtrl.reverse();
      }
      if (!mounted) return;
      DebugLog.log('FLUSH-DONE', 'fresh session=«$_sessionId»');
      showAppToast(
        context,
        'Everything reset to a fresh start.',
        icon: Icons.restart_alt_rounded,
        duration: const Duration(seconds: 4),
      );
    } catch (e) {
      DebugLog.log('FLUSH-ERR', '$e');
    }
  }

  Future<void> _openGlobalSettingsPage() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SettingsEntriesPage(
          title: 'Global settings',
          entries: _settingsEntries(
            _configuredPair,
            false,
            includeSpecific: false,
          ),
          onSelected: _onMenuSelected,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  List<SettingsEntry> _settingsEntries(
    LanguagePair shownPair,
    bool packStale, {
    bool includeSpecific = true,
  }) {
    return [
      SettingsEntry(
        height: 56,
        child: ThemeModeSwitch(
          onChanged: (mode) => unawaited(_setThemeMode(mode)),
        ),
      ),
      SettingsEntry(
        height: 56,
        child: OnlineTranslationsSwitch(
          onChanged: (value) => unawaited(_setOnlineTranslations(value)),
        ),
      ),
      // Off by default. With it off the last user bubble keeps a
      // manual "Check grammar" button; with it on the proofreader
      // runs after every reply and the button is hidden.
      if (includeSpecific) ...[
        SettingsEntry(
          height: 56,
          child: AutoGrammarCheckSwitch(
            onChanged: (value) => unawaited(_setAutoGrammarCheck(value)),
          ),
        ),
      ],
      if (includeSpecific) ...[
        SettingsEntry(
          height: 56,
          child: HowToSayAutoExplainSwitch(
            onChanged: (value) => unawaited(_setHowToSayAutoExplain(value)),
          ),
        ),
      ],
      // Online voice is deliberately independent of the pair: the
      // labeler picks a native voice per chunk for ANY built-in or
      // custom pair, so there is nothing to configure per pair.
      SettingsEntry(
        height: 56,
        child: OnlineTtsSwitch(
          onChanged: (value) => unawaited(_setOnlineTts(value)),
        ),
      ),
      // Always available: dictionary pairs keep using their dictionary
      // whatever this says, but hiding a persisted setting based on the
      // currently open pair made it impossible to find or change.
      SettingsEntry(
        height: 56,
        child: WordLookupSourceSwitch(
          onChanged: (value) => unawaited(_setWordLookupSource(value)),
        ),
      ),
      if (!_settingsReady)
        const SettingsEntry(child: ListTile(title: Text('Loading settings…')))
      else ...[
        SettingsEntry(
          value: 'appearance',
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.palette_outlined, size: 20),
            title: const Text('Appearance'),
            subtitle: Text(AppThemeController.preset.value.label),
          ),
        ),
        // One destination for every AI setting: the hub has the
        // Local/Online choice at the top and both sets of settings
        // inline below, with links from all the old empty states.
        SettingsEntry(
          value: 'llm',
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.tune, size: 20),
            title: const Text('AI Settings'),
            subtitle: Text(
              _provider == _providerOnline
                  ? (_providerStore.activeProvider?.name ??
                        'Online · not set up')
                  : (LocalModelCatalog.preferredInstalledFor(
                              _localModelId,
                              android: AppPlatform.isAndroid,
                            ) ??
                            LocalModelCatalog.resolveIdFor(
                              _localModelId,
                              android: AppPlatform.isAndroid,
                            ))
                        .displayName,
              style: const TextStyle(fontSize: 11),
            ),
          ),
        ),
        SettingsEntry(
          value: 'voice',
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.record_voice_over_outlined, size: 20),
            title: Text(
              'Voice: ${_onlineTts ? edgePersonaDisplayName(_onlineVoice) : _currentVoiceName}',
            ),
          ),
        ),
        SettingsEntry(
          value: 'dictation',
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.mic_none_rounded, size: 20),
            title: const Text('Dictation'),
            subtitle: Text(
              SttModelCatalog.isComplete(_paths)
                  ? 'TinyASR models installed'
                  : 'TinyASR models not downloaded',
              style: const TextStyle(fontSize: 11),
            ),
          ),
        ),
        // Level sits next to Voice: both are per-reply settings, and both
        // are read fresh when a reply is built rather than baked into the
        // session.
        if (includeSpecific) ...[
          SettingsEntry(
            value: 'level',
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.trending_up_rounded, size: 20),
              title: Text(
                'Level: $_level'
                '${_levelNameSuffix()}',
              ),
            ),
          ),
        ],
        // The pair, shown as its two languages rather than its id, because
        // the id is a folder name and nobody thinks in folder names.
        //
        // Shown from the ACTIVE pack, not from the configured pair, and that
        // distinction is the whole point: these two disagreed, the
        // dictionary followed one of them and the display followed the
        // other, and the user was told one pair while the app used another.
        // Reading the resolver makes the line incapable of lying -- whatever
        // the prompts, the dictionary and STT are actually running on is
        // what gets printed.
        // The pair, shown as its two languages rather than its id, because
        // the id is a folder name and nobody thinks in folder names. Which
        // pair it shows is decided in _buildAppBar, from the active pack.
        SettingsEntry(
          value: 'pair',
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.translate_rounded, size: 20),
            title: Text(
              '${LanguagePair.nameOf(shownPair.native_)} → '
              '${LanguagePair.nameOf(shownPair.target)}',
            ),
            subtitle: packStale
                ? Text(
                    'configured: ${_configuredPair.id}',
                    style: const TextStyle(fontSize: 11),
                  )
                : null,
          ),
        ),
        // Personality: editable character traits, injected into the
        // master prompt in place of {personality}.
        if (includeSpecific) ...[
          SettingsEntry(
            value: 'personality',
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.psychology_outlined, size: 20),
              title: Text(
                'Personality: ${_personalityStore.activeFor(_configuredPair.id).name}',
              ),
            ),
          ),
        ],
        const SettingsEntry(
          value: 'reset',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.delete_sweep_outlined),
            title: Text('Reset everything'),
          ),
        ),
        // Data attribution (JMnedict / EDRDG, CC BY-SA 4.0) — always
        // reachable so the license acknowledgment is never hidden.
        const SettingsEntry(
          value: 'about',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.info_outline_rounded),
            title: Text('About & Sources'),
          ),
        ),
      ],
    ];
  }

  Future<void> _onMenuSelected(String value) async {
    switch (value) {
      case 'appearance':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AppearanceSettingsPage(
              preset: AppThemeController.preset.value,
              mode: AppThemeController.themeMode.value,
              onPresetChanged: (preset) async {
                AppThemeController.preset.value = preset;
                await _writeConfig(themePreset: preset.id);
              },
              onModeChanged: (mode) => _setThemeMode(mode),
            ),
          ),
        );
        if (mounted) setState(() {});
      case 'llm':
        await _openLlmSettings();
      case 'personality':
        final registry = PairRegistry(_referencesDir);
        final pairs = await registry.discover();
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PersonalitySettingsPage(
              store: _personalityStore,
              availablePairs: pairs.map((p) => p.id).toList(),
            ),
          ),
        );
        if (mounted) setState(() {});
      case 'voice':
        await _openVoiceSettings();
      case 'dictation':
        await _openDictationSettings();
      case 'level':
        await _openLevelPicker();
      case 'pair':
        await _openPairPicker();
      case 'reset':
        await _flushUser();
      case 'about':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => AboutPage(store: _lookupStore)),
        );
    }
  }

  bool _isFreeTierError(Object e) {
    final s = e.toString();
    return s.contains('FreeTierError') ||
        s.contains('can only be used from within OpenCode') ||
        s.contains('Free usage exceeded');
  }

  /// Offers setup instead of entering a loading state for an unconfigured online
  /// provider. Choosing local AI keeps its usual warmup path.
  void _showProviderSetupDialog() {
    if (!mounted) return;
    showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Online AI is not set up'),
        content: Text(
          'No online provider is configured, so there is nothing to warm up. '
          'Add a provider to use online AI, or continue with the local model.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Configure online provider'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Use local AI'),
          ),
        ],
      ),
    ).then((useLocal) {
      if (!mounted) return;
      if (useLocal == true) {
        _switchProvider(_providerLocal);
      } else if (useLocal == false) {
        // One settings destination: preselect the Online section so the user
        // lands straight on the provider list that was missing.
        _openLlmSettings(section: llmModeOnline);
      }
    });
  }

  /// The single entry point for all AI settings.
  ///
  /// [section] preselects Local or Online when an empty-state button sent the
  /// user here ("no provider configured" → Online, "no model installed" →
  /// Local). The hub itself embeds the same bodies the old standalone pages
  /// used, and still exposes them as dedicated full pages.
  Future<void> _openLlmSettings({String? section}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LlmSettingsPage(
          mode: _provider,
          initialSection: section,
          providerStore: _providerStore,
          selectedModel: LocalModelCatalog.resolveIdFor(
            _localModelId,
            android: AppPlatform.isAndroid,
          ).id,
          // A downloader rooted at the app's own models directory, so a fetched
          // GGUF lands where `LocalModelCatalog.locate` will find it.
          downloader: ModelDownloader(
            destinationDir: Directory(_localModelsDir()),
            hfToken: _hfToken,
          ),
          hfToken: _hfToken,
          onSelectModel: (model) async {
            await _writeConfig(localModel: model.id);
            _localModelId = model.id;
            if (_provider == _providerLocal) {
              _brainReady = false;
              if (mounted) setState(() {});
              // `LocalLlmService.start` sees a different model path and
              // respawns rather than returning the running server's URL.
              await _startLocalProvider();
            }
          },
          onModeChanged: (mode) => _switchProvider(mode),
          onProvidersChanged: _reloadAfterLlmSettings,
          wordLookupSource: _wordLookupSource,
          onWordLookupSourceChanged: _setWordLookupSource,
        ),
      ),
    );
    if (!mounted) return;
    await _reloadAfterLlmSettings();
  }

  /// Shared reload after visiting AI settings, used both when the hub closes
  /// and while it is open (after a provider add/edit/remove/set-active).
  Future<void> _reloadAfterLlmSettings() async {
    await _providerStore.load();
    final activeProv = _providerStore.activeProvider;
    final wasMissing = _onlineProviderMissing;
    _onlineProviderMissing = _provider == _providerOnline && activeProv == null;
    if (activeProv != null && _provider == _providerOnline) {
      _brain.client.configureProvider(activeProv);
      // Warm up only when a provider that had nothing before now has one, or
      // the brain never got ready — editing a working provider must not fire a
      // second paid warmup request on every visit.
      if (wasMissing || !_brainReady) await _useOnlineProvider();
    }
    // A model downloaded in the hub while nothing was installed deserves a
    // second look even if "use" was never pressed.
    if (_provider == _providerLocal &&
        _localModelsMissing &&
        LocalModelCatalog.preferredInstalledFor(
              _localModelId,
              android: AppPlatform.isAndroid,
            ) !=
            null) {
      await _startLocalProvider();
    }
    if (mounted) setState(() {});
  }

  Future<void> _switchProvider(String next) async {
    if (next == _providerOnline && _providerStore.activeProvider == null) {
      _showProviderSetupDialog();
      return;
    }

    _provider = next;
    await _writeConfig(provider: next);
    if (next == _providerOnline) {
      _localLlm.stop();
      _androidLlm.stop();
      _brainReady = false;
      _onlineProviderMissing = _providerStore.activeProvider == null;
      _localModelsMissing = false;
      if (mounted) setState(() {});
      await _useOnlineProvider();
      if (mounted) {
        showAppToast(
          context,
          'Switched to Online AI.',
          icon: Icons.cloud_done_rounded,
        );
      }
    } else {
      _brainReady = false;
      _onlineProviderMissing = false;
      // Cleared here, set honestly by the attempt: `_startLocalProvider`
      // decides between running a GGUF and declaring that none is installed.
      _localModelsMissing = false;
      if (mounted) setState(() {});
      await _startLocalProvider();
      if (mounted) {
        showAppToast(
          context,
          'Switched to Local AI.',
          icon: Icons.memory_rounded,
        );
      }
    }
  }

  Future<void> _openSrs() async {
    final srs = _srsStore;
    if (srs == null) {
      if (mounted) {
        showAppToast(
          context,
          'SRS not ready yet',
          icon: Icons.hourglass_empty_rounded,
        );
      }
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DeckPage(
          store: srs,
          languageCode: _configuredPair.target,
          onSpeakWord: _speakWordWithLanguage,
          lookupResolver: _lookupResolver,
        ),
      ),
    );
    // Words may have been learned/deleted in there — recount the badge.
    if (mounted) _refreshBadges();
  }

  Future<void> _openMistakes() async {
    final store = _mistakeStore;
    if (store == null) {
      if (mounted) {
        showAppToast(
          context,
          'Mistakes not ready yet',
          icon: Icons.hourglass_empty_rounded,
        );
      }
      return;
    }
    await store.load();
    if (!mounted) return;
    // The user is looking at them now, so the "unseen" badge is satisfied.
    setState(() => _mistakesBadge = 0);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MistakesPage(store: store, pair: _configuredPair.id),
      ),
    );
    // They may have deleted some while in there.
    if (mounted) _refreshBadges();
  }

  Future<void> _deleteSession(String id) async {
    try {
      final f = _storage.sessionTranscript(id);
      if (await f.exists()) await f.delete();
      final cf = _storage.sessionContextFile(id);
      if (await cf.exists()) await cf.delete();
      DebugLog.log('SESSION-DELETE', '«$id»');
      _sessionNames.remove(id);
      if (id == _sessionId) _resetSession();
    } catch (e) {
      DebugLog.log('SESSION-ERR', 'delete: $e');
    }
  }

  Future<void> _switchToSession(String id) async {
    _sessionId = id;
    _roleplay.cancel();
    // Opening another chat silently deletes every zero-message chat (including
    // the one we are leaving), so they never pile up in the Chats list.
    _storage.deleteEmptySessions(keepId: id);
    // Loads the transcript AND seeds the brain with it. Resetting the brain
    // alone left the model with an empty history, so switching chats looked
    // fine — the transcript was on screen — while every reply was generated as
    // a brand-new conversation.
    _sessionStore = await openSessionInto(
      storage: _storage,
      id: id,
      brain: _brain,
    );
    // A chat owns its pair. Reapply the stored one BEFORE rebuilding the bubbles
    // so the translate/explain gates, prompts and dictionary all match this
    // transcript. Legacy chats with no stored pair keep the global setting.
    final storedPair = _sessionStore.languagePairId;
    if (storedPair != null && storedPair != _pack.id) {
      final pack = PairRegistry.resolve(storedPair);
      DebugLog.log(
        'SESSION-PAIR',
        '«$id» stored pair $storedPair — reapplying ${pack.id}',
      );
      await _applyPairToApp(pack);
    }
    DebugLog.log(
      'SESSION-SWITCH',
      '«$id» turns=${_sessionStore.turns.length} '
          'pair=${_sessionStore.languagePairId ?? "(legacy)"} '
          'context=${_brain.contextUsage.messageCount}',
    );

    final msgs = <ChatMessage>[];
    // Indexed so a session opened from disk still knows where each bubble's turn
    // lives -- otherwise undo is unavailable for the whole session until it is
    // closed, which is the second half of the same bug.
    for (var i = 0; i < _sessionStore.turns.length; i++) {
      msgs.add(_messageFromTurn(_sessionStore.turns[i], i));
    }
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
        // Switching sessions retires every hidden tool. This seam used to clear
        // the chip list WITHOUT bumping the suggestion guard, so an in-flight
        // LLM-B from the OLD conversation could land a chip over the NEW one.
        _killSuggest();
        _killTranslate();
        _mode = ChatMode.free;
        _messages
          ..clear()
          ..addAll(msgs);
        _showHistory = false;
        _replayingReply = false;
        _subtitleSentences = lastAssistant?.sentences ?? const [];
        _awaitingUserTurn = false;
        _textInputOpen = false;
      });
      _historyAnimCtrl.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      key: _scaffoldKey,
      drawer: _buildDrawer(cs),
      onDrawerChanged: (open) {
        _drawerOpen = open;
        _notifyOverlayChanged();
      },
      resizeToAvoidBottomInset: true,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [cs.surfaceContainerLow, cs.surface],
          ),
        ),
        child: SafeArea(
          child: Row(
            children: [
              // The minimized nav rail is optional. When hidden, the menu
              // button lives in the app bar and this row gives all width back
              // to the actual chat.
              if (!_hideNavigationRail) _buildLeftRail(cs),
              Expanded(
                child: Stack(
                  children: [
                    Column(
                      children: [
                        _buildHeaderBar(cs),
                        Expanded(child: _buildMainContent(cs)),
                        const SizedBox(height: 10),
                      ],
                    ),
                    if (_showHistory)
                      SlideTransition(
                        position: _historySlide,
                        child: GestureDetector(
                          onVerticalDragEnd: (d) {
                            if (d.primaryVelocity != null &&
                                d.primaryVelocity! > 300) {
                              _toggleHistory();
                            }
                          },
                          child: ChatHistoryView(
                            messages: _messages,
                            onReplay: _handleReplay,
                            onClose: _toggleHistory,
                            replayingMessageId: _replayingMessageId,
                            replayLoading: _replayLoading,
                            translatedById: _translatedById,
                            showingTranslatedId: _showingTranslatedId,
                            translateLoadingId: _translateLoadingId,
                            onTranslateToggle: _toggleTranslate,
                            explainedById: _explainedById,
                            hiddenExplanations: _hiddenExplanations,
                            explainLoadingId: _explainLoadingId,
                            onExplainToggle: _toggleExplain,
                            targetLang: _configuredPair.target,
                            nativeLang: _configuredPair.native_,
                            lookupEngine: _lookupResolver,
                            onLookup: _handleLookup,
                            onMissedTap: _handleLookupMiss,
                            onLookupPending: _handleLookupPending,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Left drawer: ~25% of the screen (clamped so labels never get squeezed on
  /// narrow windows), holding the nav list or the chats list.
  Widget _buildDrawer(ColorScheme cs) {
    final w = MediaQuery.of(context).size.width;
    return Drawer(
      width: (w * 0.25).clamp(220.0, 320.0),
      backgroundColor: cs.surface,
      child: SafeArea(
        child: _drawerShowsChats ? _buildChatsDrawer(cs) : _buildNavDrawer(cs),
      ),
    );
  }

  /// Nav page: the three secondary destinations, labelled.
  Widget _buildNavDrawer(ColorScheme cs) {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
          child: Row(
            children: [
              Icon(Icons.forum_rounded, color: cs.primary, size: 22),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Kotobashu',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                    letterSpacing: -0.5,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        _drawerNavItem(
          cs,
          Icons.style_rounded,
          'Cards',
          _openSrs,
          badge: _srsBadge,
        ),
        _drawerNavItem(
          cs,
          Icons.spellcheck_rounded,
          'Mistakes',
          _openMistakes,
          badge: _mistakesBadge,
        ),
        // Stays open and swaps the drawer's page — the chats list lives in the
        // same left sidebar.
        _drawerNavItem(
          cs,
          Icons.forum_outlined,
          'Chats',
          _showChatsPage,
          keepOpen: true,
        ),
        SwitchListTile(
          key: const ValueKey('drawer-mute-toggle'),
          dense: true,
          visualDensity: VisualDensity.compact,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          minLeadingWidth: 24,
          horizontalTitleGap: 8,
          secondary: Icon(
            _ttsMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            color: cs.primary,
          ),
          title: const Text(
            'Mute voice lines',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
          value: _ttsMuted,
          onChanged: (value) => unawaited(_setMuted(value)),
        ),
        CheckboxListTile(
          key: const ValueKey('hide-navigation-rail-toggle'),
          dense: true,
          visualDensity: VisualDensity.compact,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          minLeadingWidth: 24,
          horizontalTitleGap: 8,
          secondary: Icon(Icons.space_dashboard_outlined, color: cs.primary),
          title: const Text(
            'Hide this panel',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
          value: _hideNavigationRail,
          controlAffinity: ListTileControlAffinity.trailing,
          onChanged: (value) {
            if (value != null) unawaited(_setHideNavigationRail(value));
          },
        ),
      ],
    );
  }

  Widget _drawerNavItem(
    ColorScheme cs,
    IconData icon,
    String label,
    VoidCallback onTap, {
    bool keepOpen = false,
    int badge = 0,
  }) {
    return ListTile(
      // Same badge component as the rail, so the two never drift apart.
      leading: BadgedIcon(
        count: badge,
        child: Icon(icon, size: 22, color: cs.primary),
      ),
      title: Text(
        label,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
      onTap: () {
        if (!keepOpen) _closeDrawer();
        onTap();
      },
    );
  }

  /// Opens the drawer's chats page, refreshing the saved names on the way in.
  /// The single entry point so the rail shortcut, the drawer nav item and a
  /// post-rename rebuild can never show a stale list.
  void _showChatsPage() {
    setState(() => _drawerShowsChats = true);
    _refreshSessionNames();
  }

  /// Re-reads chat labels from disk. Cheap enough to do on every visit to the
  /// list (it is the same read [latestSessionId] already does), and it means a
  /// new first message or a rename is reflected the moment it is saved.
  void _refreshSessionNames() {
    final names = _storage.loadSessionNames();
    if (!mounted) return;
    setState(() {
      _sessionNames
        ..clear()
        ..addAll(names);
    });
  }

  /// The label shown for a chat: the user's rename if they gave one, otherwise
  /// the chat's first message. Duplicate first messages are fine — the id, not
  /// the label, identifies a session. Zero-message chats have no first message
  /// and are normally removed as soon as another chat is opened.
  String _chatNameFor(String id) => _sessionNames[id] ?? 'Empty chat';

  /// Renames a chat. Writes only the `name` field of its transcript: the id, the
  /// turns, and the file's `updatedAt` are all left alone, so renaming cannot
  /// change which chat is current or which one a launch reopens.
  Future<void> _renameSession(String id, String current) async {
    // The row is edited IN PLACE rather than through a dialog. A route-based
    // dialog is the wrong tool here: dismissing a dialog over an open Scaffold
    // drawer closes that drawer (verified), which would eject the user from the
    // very list they are renaming in. Editing the row also matches the "New
    // chat" row, which has always edited in place.
    _disposeRenameEditor();
    final controller = TextEditingController(text: current);
    final focus = FocusNode();
    _renameController = controller;
    _renameFocus = focus;
    setState(() => _editingChatId = id);
    // Focus after the row has actually been built, otherwise the TextField does
    // not exist yet to take the focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editingChatId == id) focus.requestFocus();
    });
  }

  void _disposeRenameEditor() {
    _renameController?.dispose();
    _renameFocus?.dispose();
    _renameController = null;
    _renameFocus = null;
    _editingChatId = null;
  }

  /// Commits the inline rename. An empty value clears the custom name, so the
  /// chat falls back to its first-message label.
  Future<void> _commitRename(String id) async {
    final value = _renameController?.text ?? '';
    final done = _editingChatId;
    _disposeRenameEditor();
    if (!mounted) return;
    setState(() {});
    if (done == null) return;

    final store = id == _sessionId ? _sessionStore : SessionStore(_storage, id);
    await store.setName(value);
    if (!mounted) return;
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _sessionNames.remove(id);
    } else {
      _sessionNames[id] = trimmed;
    }
    setState(() {});
  }

  /// Chats page inside the drawer: the saved chats plus "New chat" and
  /// "Reset everything" (both previously only reachable from the bottom sheet).
  Widget _buildChatsDrawer(ColorScheme cs) {
    final ids = _storage.sessionIds();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header with a back chevron back to the nav list.
        Row(
          children: [
            IconButton(
              onPressed: () => setState(() => _drawerShowsChats = false),
              icon: const Icon(Icons.arrow_back_rounded, size: 20),
              tooltip: 'Back',
            ),
            const SizedBox(width: 4),
            Text(
              'Chats',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
          ],
        ),
        const Divider(height: 1),
        // Always enabled, same as the main-page button: it opens the start menu
        // rather than resetting straight away, so an empty chat is not a dead
        // end.
        ListTile(
          leading: Icon(
            Icons.add_comment_outlined,
            size: 22,
            color: cs.primary,
          ),
          title: Text(
            'New chat',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          ),
          onTap: () => _promptNewChat(),
        ),
        const Divider(height: 1),
        Expanded(
          child: ids.isEmpty
              ? Center(
                  child: Text(
                    'No saved chats yet.',
                    style: TextStyle(color: cs.outline, fontSize: 13),
                  ),
                )
              : ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    for (var i = 0; i < ids.length; i++)
                      _buildChatTile(cs, ids[i]),
                  ],
                ),
        ),
        const Divider(height: 1),
        // Chats only. "Reset everything" lives in the settings menu, where the
        // whole app is already in view; having it here too meant the same
        // destructive action sat in two places with different surroundings, and
        // someone cleared their review schedule by accident from a chat list.
        ListTile(
          leading: Icon(Icons.delete_sweep_outlined, color: cs.error),
          title: Text(
            'Clear all chats',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 15,
              color: cs.error,
            ),
          ),
          onTap: () {
            _closeDrawer();
            _clearChats();
          },
        ),
      ],
    );
  }

  /// Deletes every conversation and nothing else.
  ///
  /// Deliberately narrower than `_flushUser`: no profile reset, no mistakes, no
  /// review cards, no return to first-launch setup. Someone clearing a chat list
  /// wants a clean list, not a clean app.
  Future<void> _clearChats() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all chats?'),
        content: const Text(
          'This deletes every conversation. Your mistakes, review cards and '
          'settings are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _storage.flushUser();
      if (mounted) {
        showAppToast(
          context,
          'All chats cleared.',
          icon: Icons.delete_sweep_outlined,
          duration: const Duration(seconds: 3),
        );
      }
    } catch (e) {
      if (!mounted) return;
      showAppToast(
        context,
        'Could not clear chats: $e',
        icon: Icons.error_outline_rounded,
        duration: const Duration(seconds: 5),
      );
    }
  }

  void _openDrawer() => _scaffoldKey.currentState?.openDrawer();

  /// One row in the chats list: the display name, a pencil to rename it and a
  /// bin to delete it, both on the trailing side of the name. While renaming,
  /// the name is replaced by a text field in place and the pencil becomes a
  /// tick to save.
  Widget _buildChatTile(ColorScheme cs, String id) {
    final name = _chatNameFor(id);
    final editing = _editingChatId == id;

    // The chats drawer has a hard minimum width. A stock ListTile reserves too
    // much of it for the leading icon and trailing buttons, which squeezed the
    // name/subtitle into a single letter per line on narrow windows. This row
    // gives the text an Expanded slice first and keeps the two icon buttons
    // compact, so the label stays horizontal and readable at any drawer width.
    Widget action({
      required IconData icon,
      required String tooltip,
      required VoidCallback onPressed,
    }) {
      return SizedBox(
        width: 30,
        height: 36,
        child: IconButton(
          icon: Icon(icon, size: 18),
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          alignment: Alignment.center,
          visualDensity: VisualDensity.compact,
          onPressed: onPressed,
        ),
      );
    }

    return InkWell(
      onTap: editing
          ? null
          : () {
              _closeDrawer();
              _switchToSession(id);
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            Icon(Icons.forum_outlined, size: 18, color: cs.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  editing
                      ? TextField(
                          key: ValueKey('rename-field-$id'),
                          controller: _renameController,
                          focusNode: _renameFocus,
                          autofocus: true,
                          textInputAction: TextInputAction.done,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 6,
                            ),
                            border: OutlineInputBorder(),
                          ),
                          onSubmitted: (_) => _commitRename(id),
                        )
                      : Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                  const SizedBox(height: 2),
                  Text(
                    _sessionId == id ? 'Current chat' : 'Tap to switch',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: cs.outline),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            action(
              icon: editing ? Icons.check_rounded : Icons.edit_outlined,
              tooltip: editing ? 'Save name' : 'Rename chat',
              onPressed: editing
                  ? () => _commitRename(id)
                  : () => _renameSession(id, name),
            ),
            action(
              icon: Icons.delete_outline,
              tooltip: 'Delete chat',
              onPressed: () {
                _closeDrawer();
                _deleteSession(id);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _closeDrawer() {
    final state = _scaffoldKey.currentState;
    if (state != null && state.isDrawerOpen) state.closeDrawer();
    // Leave the drawer on the nav page so the next open starts from the top.
    if (_drawerShowsChats) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _drawerShowsChats = false);
      });
    }
  }

  /// Toggle reply TTS. The change is applied immediately (future replies skip
  /// synthesis) and persisted, so it survives a restart. When muting mid-speech
  /// the current playback is stopped; no new synthesis will start.
  Future<void> _toggleMute() async {
    await _setMuted(!_ttsMuted);
  }

  Future<void> _setMuted(bool next) async {
    setState(() => _ttsMuted = next);
    if (next) {
      // Stop anything already playing/streaming so a mute takes effect at once,
      // and drop the saved audio so no stale replay button is offered.
      try {
        await _speech.stopStreaming();
        await _speech.stopPlayback();
        await _speech.clearReplayAudio();
      } catch (_) {}
    }
    await _writeConfig(ttsMuted: next);
    DebugLog.log(
      'TTS',
      'mute ${next ? 'ON' : 'OFF'} — replies will '
          '${next ? 'skip synthesis' : 'be spoken'}',
    );
  }

  Future<void> _setHideNavigationRail(bool value) async {
    setState(() => _hideNavigationRail = value);
    _publishContentInset();
    await _writeConfig(hideNavigationRail: value);
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    AppThemeController.themeMode.value = mode;
    await _writeConfig(themeMode: mode == ThemeMode.dark ? 'dark' : 'light');
    if (!mounted) return;
    showAppToast(
      context,
      mode == ThemeMode.dark ? 'Dark theme enabled.' : 'Light theme enabled.',
      icon: mode == ThemeMode.dark
          ? Icons.dark_mode_rounded
          : Icons.light_mode_rounded,
    );
  }

  Future<void> _setOnlineTranslations(bool value) async {
    // Set the notifier FIRST: the switch lives in the open popup route, which
    // this page cannot rebuild. This is the same fix as the dark theme switch.
    OnlineTranslationsController.enabled.value = value;
    _onlineTranslations = value;
    setState(() {});
    await _writeConfig(onlineTranslations: value);
    if (!mounted) return;
    showAppToast(
      context,
      value
          ? 'Online translations on — faster, but needs internet and can be less accurate.'
          : 'Online translations off — more accurate, but takes longer on older hardware.',
      icon: Icons.translate_rounded,
    );
  }

  /// Turns the automatic grammar proofreader on or off. The notifier is set
  /// first so the switch flips inside the open settings menu; the mirror
  /// decides whether the next reply fires LLM-D or leaves the manual button
  /// on the last user bubble.
  Future<void> _setAutoGrammarCheck(bool value) async {
    AutoGrammarCheckController.enabled.value = value;
    _autoGrammarCheck = value;
    setState(() {});
    await _writeConfig(autoGrammarCheck: value);
    if (!mounted) return;
    showAppToast(
      context,
      value ? 'Auto grammar check on — replies will be proofread.' : 'Auto grammar check off — use Check grammar under your last message.',
      icon: Icons.spellcheck_rounded,
    );
  }

  /// Turns automatic explanation of "How to say that" on or off. The notifier
  /// flips the switch inside the open settings menu; with it off the popup
  /// shows a manual "Explain translation" button instead of making the second
  /// LLM call by itself.
  Future<void> _setHowToSayAutoExplain(bool value) async {
    HowToSayAutoExplainController.enabled.value = value;
    _howToSayAutoExplain = value;
    setState(() => _refreshHowToSayOverlay());
    await _writeConfig(howToSayAutoExplain: value);
    if (!mounted) return;
    showAppToast(
      context,
      value
          ? 'Auto-explain on — translations are explained right away.'
          : 'Auto-explain off — use Explain translation in the popup.',
      icon: Icons.auto_stories_outlined,
    );
  }

  /// Switches between the bundled voice and Microsoft Edge's online neural
  /// voices. The notifier is set first so the switch flips inside the open
  /// settings menu; the mirror is applied to the service immediately, so the
  /// next reply uses the new provider without a restart.
  Future<void> _setOnlineTts(bool value) async {
    OnlineTtsController.enabled.value = value;
    _onlineTts = value;
    _speech.setOnlineTts(value);
    setState(() {});
    await _writeConfig(onlineTts: value);
    if (!mounted) return;
    showAppToast(
      context,
      value
          ? 'Online voice on — natural voices, needs internet. Replies and '
                'replays work offline once generated.'
          : 'Online voice off — using the voice model on this device.',
      icon: Icons.cloud_outlined,
    );
  }

  /// Changes the Edge persona used for ALL online languages. The next reply
  /// picks it up; an already-playing reply keeps its original speaker.
  Future<void> _setOnlineTtsVoice(String persona) async {
    final value = edgePersonaFromConfig(persona);
    OnlineTtsVoiceController.persona.value = value;
    _onlineVoice = _speech.setOnlineVoice(value);
    await _writeConfig(onlineTtsVoice: _onlineVoice);
    if (!mounted) return;
    showAppToast(
      context,
      'Online voice: ${edgePersonaDisplayName(_onlineVoice)}.',
      icon: Icons.record_voice_over_outlined,
    );
  }

  /// Changes the online speaking rate without touching the local model's speed.
  Future<void> _setOnlineTtsSpeed(double v) async {
    OnlineTtsSpeedController.speed.value = clampSpeechSpeed(v);
    _onlineSpeechSpeed = _speech.setOnlineSpeed(
      OnlineTtsSpeedController.speed.value,
    );
    await _writeConfig(onlineTtsSpeed: _onlineSpeechSpeed);
  }

  /// Changes the tap-to-translate backend for API-backed pairs and rebuilds the
  /// resolver immediately — no restart. The notifier is set first so a switch
  /// living in an open settings surface flips in place.
  Future<void> _setWordLookupSource(String source) async {
    final value = wordLookupSourceFromConfig(source);
    if (value == _wordLookupSource) return;
    WordLookupSourceController.source.value = value;
    _wordLookupSource = value;
    setState(() {});
    await _writeConfig(wordLookupSource: value);
    // Dictionary-backed pairs always use their dictionary; the choice is
    // persisted for API-backed pairs and must not disturb a dictionary session.
    final backend = _packs?.pack.lookupBackend;
    if (backend == LookupBackend.google || backend == LookupBackend.llm) {
      await _ensureDictionary();
      // The bubbles hold the resolver as a WIDGET PROP, captured at their last
      // build. Without a rebuild after the swap they keep the old (just
      // disposed) resolver, so every tap in this chat silently does nothing
      // until the chat is reopened. Rebuild now, with the new resolver.
      if (mounted) setState(() {});
    }
    if (!mounted) return;
    showAppToast(
      context,
      value == kWordLookupSourceLlm
          ? 'Word lookup: LLM — context-aware and accurate, but slower.'
          : 'Word lookup: online translation — fast and cached.',
      icon: Icons.translate_outlined,
    );
  }

  /// Optional minimized vertical navigation rail: the hamburger (which opens
  /// the labelled side menu) plus the three destinations, which can be tapped
  /// directly WITHOUT opening anything. The user can hide the rail entirely
  /// from the expanded drawer; the menu button then lives in the app bar.
  Widget _buildLeftRail(ColorScheme cs) {
    return Container(
      key: const ValueKey('left-rail'),
      width: _railWidth,
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.96),
        border: Border(right: BorderSide(color: cs.outlineVariant)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 6),
          IconButton(
            onPressed: _openDrawer,
            tooltip: 'Menu',
            icon: const Icon(Icons.menu_rounded, size: 22),
          ),
          // Mute sits right under the hamburger. It skips TTS for replies
          // entirely — the reply is shown as text and returns faster.
          IconButton(
            key: const ValueKey('mute-button'),
            onPressed: _toggleMute,
            tooltip: _ttsMuted
                ? 'Unmute (speak replies)'
                : 'Mute (skip speech)',
            icon: Icon(
              _ttsMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
              size: 20,
              color: _ttsMuted ? cs.primary : cs.onSurfaceVariant,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Divider(height: 1, color: cs.outlineVariant),
          ),
          _railItem(
            cs,
            Icons.style_rounded,
            'Cards',
            _openSrs,
            badge: _srsBadge,
          ),
          _railItem(
            cs,
            Icons.spellcheck_rounded,
            'Mistakes',
            _openMistakes,
            badge: _mistakesBadge,
          ),
          _railItem(cs, Icons.forum_outlined, 'Chats', () {
            // Direct tap: open the drawer straight onto the chats page.
            _showChatsPage();
            _openDrawer();
          }),
        ],
      ),
    );
  }

  Widget _railItem(
    ColorScheme cs,
    IconData icon,
    String label,
    VoidCallback onTap, {
    int badge = 0,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: IconButton(
        onPressed: onTap,
        tooltip: label,
        iconSize: 20,
        // Badge sits on the icon's top-right corner; hidden at 0.
        icon: BadgedIcon(
          count: badge,
          child: Icon(icon, color: cs.primary),
        ),
      ),
    );
  }

  /// Unified top bar of the main pane: sits on the central column axis, has a
  /// consistent surface/border and holds the app title plus Messages and
  /// Settings actions (the floating Chat | TextTutor switch lives above it).
  Widget _buildHeaderBar(ColorScheme cs) {
    return Container(
      height: 56,
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.88),
        border: Border(
          bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.45)),
        ),
      ),
      child: _buildAppBar(cs),
    );
  }

  Widget _buildAppBar(ColorScheme cs) {
    // Which pair the app is ACTUALLY running, for the menu line.
    //
    // Read from the resolver rather than from the configured pair, because those
    // two disagreed and the user was told one pair while the app used another:
    // the prompts and the dictionary follow the resolver, so the line has to as
    // well or it is describing something that is not running. When they do
    // disagree the configured id is shown underneath, because a silent
    // correction would be the same bug wearing a hat.
    final activePack = _packs?.pack;
    final shownPair = activePack != null
        ? LanguagePair(target: activePack.target, native_: activePack.native)
        : _configuredPair;
    final packStale =
        activePack != null &&
        LanguagePair(target: activePack.target, native_: activePack.native) !=
            _configuredPair;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          if (_hideNavigationRail) ...[
            IconButton(
              key: const ValueKey('show-navigation-drawer'),
              onPressed: _openDrawer,
              tooltip: 'Menu',
              icon: const Icon(Icons.menu_rounded, size: 22),
            ),
            const SizedBox(width: 4),
          ],
          // No title label here: the floating mode switcher sits at the top
          // centre and the phone-width header stays uncluttered.
          const Spacer(),
          IconButton(
            key: const ValueKey('messages-history-button'),
            onPressed: _toggleHistory,
            tooltip: 'Messages',
            icon: const Icon(Icons.history_rounded, size: 20),
          ),
          PopupMenuButton<String>(
            // This opens the settings hub, so show a gear rather than a generic
            // overflow icon. A tooltip gives widget tests a stable handle.
            tooltip: 'Settings',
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
              _onMenuSelected(value);
            },
            itemBuilder: (context) => [
              for (final entry in _settingsEntries(shownPair, packStale))
                if (entry.value == null)
                  PopupMenuItem<String>(
                    enabled: false,
                    height: entry.height ?? kMinInteractiveDimension,
                    child: entry.child,
                  )
                else
                  PopupMenuItem<String>(
                    value: entry.value!,
                    child: entry.child,
                  ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMainContent(ColorScheme cs) {
    if (_onlineProviderMissing) {
      return _buildProviderSetup(cs);
    }
    if (_localModelsMissing) {
      return _buildLocalModelSetup(cs);
    }
    if (!_brainReady) {
      return _buildModelLoading(cs);
    }

    // Nothing saved anywhere (first launch / after a reset): the start menu IS
    // the page. There is no chat to talk in yet, so there is no talk button and
    // no mode indicator — the user picks how this chat begins.
    if (_needsStartChoice) {
      return _buildStartChooser(cs);
    }

    final showIdleStatus =
        _speakMode != SpeakMode.idle || _statusText != 'Tap to speak';
    if (_messages.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: FixedBottomChatLayout(
          scrollKey: const ValueKey('main-chat-scroll'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 16),
              if (_speakMode == SpeakMode.thinking) ...[
                _buildFirstReplyHint(cs),
                const SizedBox(height: 8),
              ],
              if (showIdleStatus) _buildStatusPill(cs),
              const SizedBox(height: 16),
            ],
          ),
          bottom: Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 8),
            child: _buildBottomControls(cs),
          ),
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
    final canUndoLast =
        lastUser != null &&
        canUndoMessage(
          _messages,
          _messages.lastIndexWhere((m) => m.id == lastUser!.id),
        );
    // The action stays visible after a check, as a disabled "Checked" button.
    // Hiding it made the bubble look broken: the verdict is there, so the
    // control should say so instead of vanishing.
    final showGrammarButton = !_autoGrammarCheck && lastUser != null;
    final grammarChecked = lastUser?.correction != null;
    final grammarChecking =
        lastUser != null && _grammarLoadingId == lastUser.id;
    // The most recent assistant reply is what the subtitle card is showing.
    ChatMessage? lastAssistant;
    for (final m in _messages.reversed) {
      if (m.isAssistant) {
        lastAssistant = m;
        break;
      }
    }
    // The chips are a stable part of the reply card. They used to be gated by
    // hasTargetLanguageText, which for same-script pairs relies on a finite
    // word list: a reply without one of those words lost both chips, so the
    // card changed shape between turns. The gate still guards the LLM calls
    // inside translateToEnglish/explainMessage; visibility must not depend on
    // how a particular reply happened to be worded.
    final showMainTools =
        lastAssistant != null &&
        !_awaitingUserTurn &&
        lastAssistant.text.trim().isNotEmpty;
    final showMainTranslate = showMainTools;
    final showMainExplain = showMainTools;
    // Card text is DERIVED from translate state at build time — when this
    // reply is showing its translation, the card displays the all-English
    // version; otherwise the original sentences. This is what makes the
    // chip's flip guaranteed-visible (no mutation needed).
    final mainCardShowingTranslated =
        lastAssistant != null &&
        _showingTranslatedId == lastAssistant.id &&
        _translatedById[lastAssistant.id] != null;
    // Text source priority: translated version (flip active) → live subtitle
    // sentences → the raw reply text (covers loaded sessions / pre-audio
    // thinking, where _subtitleSentences is still empty).
    final mainCardSentences = mainCardShowingTranslated
        ? [_translatedById[lastAssistant.id]!]
        : (_subtitleSentences.isNotEmpty
              ? _subtitleSentences
              : (lastAssistant != null && lastAssistant.text.trim().isNotEmpty
                    ? [lastAssistant.text]
                    : _subtitleSentences));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: FixedBottomChatLayout(
        scrollKey: const ValueKey('main-chat-scroll'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          // Centered while the reply group fits; once content grows past the
          // viewport the Column starts at the top and the page scrolls, with
          // no blank strip above the user bubble (viewport min-height is exact
          // and scrolling is clamped).
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            if (_speakMode == SpeakMode.thinking) ...[
              _buildFirstReplyHint(cs),
              const SizedBox(height: 6),
            ],
            if (showIdleStatus) ...[
              _buildStatusPill(cs),
              const SizedBox(height: 12),
            ],
            if (lastUser != null && !_awaitingUserTurn) ...[
              const SizedBox(height: 4),
              Center(
                child: UserTurnCard(
                  key: ValueKey('user-${lastUser.id}'),
                  text: lastUser.text,
                  correction: lastUser.correction,
                  lookupEngine: _lookupResolver,
                  onLookup: _handleLookup,
                  onMissedTap: _handleLookupMiss,
                  onLookupPending: _handleLookupPending,
                ),
              ),
              const SizedBox(height: 6),
              // With automatic proofreading off, the bubble still needs a way to
              // trigger it. Both actions are small, centred buttons under the
              // bubble. The grammar button stays after a check but becomes a
              // disabled "Checked" chip, so the user can see it was done.
              if (showGrammarButton || canUndoLast)
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showGrammarButton)
                        TextButton.icon(
                          key: const ValueKey('check-grammar-button'),
                          // Disabled while the call is in flight (no duplicate
                          // LLM-D request) and once a verdict is attached.
                          onPressed: grammarChecking || grammarChecked
                              ? null
                              : () {
                                  final userMsgId = lastUser!.id;
                                  final userText = lastUser.text;
                                  final gen = _tools.generation;
                                  setState(() => _grammarLoadingId = userMsgId);
                                  unawaited(
                                    _checkCorrection(
                                      userMsgId: userMsgId,
                                      userText: userText,
                                      generation: gen,
                                    ),
                                  );
                                },
                          icon: AnimatedSwitcher(
                            duration: AppMotion.durationFor(
                              context,
                              AppMotion.quick,
                            ),
                            child: grammarChecking
                                ? SizedBox(
                                    key: const ValueKey('grammar-loading'),
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: cs.primary.withValues(alpha: 0.55),
                                    ),
                                  )
                                : grammarChecked
                                ? const Icon(
                                    Icons.check_circle_rounded,
                                    key: ValueKey('grammar-checked'),
                                    size: 16,
                                  )
                                : const Icon(
                                    Icons.spellcheck_rounded,
                                    key: ValueKey('grammar-idle'),
                                    size: 16,
                                  ),
                          ),
                          label: AnimatedSwitcher(
                            duration: AppMotion.durationFor(
                              context,
                              AppMotion.quick,
                            ),
                            child: Text(
                              grammarChecking
                                  ? 'Checking…'
                                  : (grammarChecked
                                        ? 'Checked'
                                        : 'Check for mistakes'),
                              key: ValueKey(
                                grammarChecking ? 2 : (grammarChecked ? 1 : 0),
                              ),
                            ),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: cs.primary.withValues(alpha: 0.55),
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            textStyle: const TextStyle(fontSize: 13),
                          ),
                        ),
                      if (showGrammarButton && canUndoLast)
                        const SizedBox(width: 8),
                      // Undo stays only when there is a stored turn to take back.
                      if (canUndoLast)
                        TextButton.icon(
                          onPressed: () => _undoMessage(
                            _messages.lastIndexWhere(
                              (m) => m.id == lastUser!.id,
                            ),
                          ),
                          icon: const Icon(Icons.undo_rounded, size: 16),
                          label: const Text('Undo'),
                          style: TextButton.styleFrom(
                            foregroundColor: cs.primary.withValues(alpha: 0.55),
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            textStyle: const TextStyle(fontSize: 13),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
            ],
            // [speaker] [LLM-A card] glued together and centred as a unit.
            //
            // LayoutBuilder + an explicit TIGHT width is required, not optional:
            // ReplySubtitles wraps its card in an internal `Center`, which expands
            // to any LOOSE max width and then centres the 0.72-width card inside
            // itself. Given only a loose constraint (Expanded or Flexible) the
            // card therefore floats centred while the button stays pinned to the
            // row's left edge, leaving a big gap — which is exactly the bug this
            // replaces. A tight width leaves the internal Centre nothing to
            // distribute, so the card fills its box and sits against the button.
            // The width is also capped by what is actually free, so the pair can
            // never overflow a narrow window.
            LayoutBuilder(
              builder: (context, constraints) {
                // Only when there is something to replay AND nothing else is
                // happening.
                //
                // `hasReplayAudio` alone was wrong. It is cleared in beginReply,
                // which runs AFTER the model has answered, so for the whole of the
                // "thinking" stage the button was still up offering the PREVIOUS
                // reply's audio -- clicking it during your own turn played the last
                // thing the app said. And because the bubble is empty while the
                // model is thinking, a lone button in a centred row left the thing
                // parked in the middle of the screen.
                //
                // The user asked for it to appear only once the new TTS is ready
                // and before they reply, which is precisely SpeakMode.idle: not
                // thinking, not recording, not speaking.
                final hasReplay =
                    _speech.hasReplayAudio && _speakMode == SpeakMode.idle;
                const buttonW = 44.0;
                // 0 on purpose: ReplySubtitles carries its own 20px horizontal
                // gutter inside its box, and that gutter is what visually
                // separates the round button from the bubble. An explicit gap on
                // top of it only reads as a stray gap.
                const gap = 0.0;
                final reserved = hasReplay ? buttonW + gap : 0.0;
                // Ceiling only: short replies must not get a wide empty bubble,
                // long ones still wrap at a comfortable measure. Reserve the
                // replay-button width on BOTH sides so the bubble itself stays
                // on the central axis instead of drifting right.
                final maxBoxW = math.max(
                  0.0,
                  math.min(
                    MediaQuery.of(context).size.width * 0.72,
                    constraints.maxWidth - reserved * 2,
                  ),
                );
                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (hasReplay) _buildReplayButton(cs),
                    if (hasReplay) const SizedBox(width: gap),
                    // Shrink-to-fit. ReplySubtitles fills whatever width it is
                    // given (its internal Container is width: infinity), so a
                    // plain box would make a two-word reply as wide as a
                    // paragraph. IntrinsicWidth measures the text instead and
                    // ConstrainedBox caps it at maxBoxW — which also keeps the
                    // tight width the button-gluing fix depends on.
                    IntrinsicWidth(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxBoxW),
                        child: ReplySubtitles(
                          sentences: mainCardSentences,
                          maxWidth: double.infinity,
                          fontSize: 22,
                          minHeight: 110,
                          lookupEngine: _lookupResolver,
                          onLookup: _handleLookup,
                          onMissedTap: _handleLookupMiss,
                          onLookupPending: _handleLookupPending,
                        ),
                      ),
                    ),
                    // Mirror the replay button on the right so the bubble's
                    // own centre sits on the column axis.
                    if (hasReplay) const SizedBox(width: buttonW + gap),
                  ],
                );
              },
            ),
            if (showMainTranslate || showMainExplain) ...[
              const SizedBox(height: 8),
              Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (showMainTranslate)
                      _MainTranslateChip(
                        isActive: _showingTranslatedId == lastAssistant.id,
                        isLoading: _translateLoadingId == lastAssistant.id,
                        onTap: () => _toggleMainTranslate(lastAssistant!),
                        nativeLanguageName: _nativeLanguageName,
                      ),
                    if (showMainExplain)
                      _MainExplainChip(
                        isLoading: _explainLoadingId == lastAssistant.id,
                        isVisible:
                            _explainedById.containsKey(lastAssistant.id) &&
                            !_hiddenExplanations.contains(lastAssistant.id),
                        onTap: () => _toggleMainExplain(lastAssistant!),
                      ),
                  ],
                ),
              ),
              if (_explainedById[lastAssistant?.id] != null)
                ExplainBubble(
                  text: _explainedById[lastAssistant!.id]!,
                  minimized: _hiddenExplanations.contains(lastAssistant.id),
                  onToggleMinimize: () => _toggleMainExplain(lastAssistant!),
                ),
            ],
            if (showMainTranslate || showMainExplain)
              const SizedBox(height: 12),
            if (_cannedReplies.isNotEmpty) ...[
              Center(
                child: SuggestedReplies(
                  replies: _cannedReplies,
                  onSelect: _handleSuggestionTap,
                ),
              ),
              const SizedBox(height: 10),
            ] else if (lastAssistant != null &&
                lastAssistant.text.trim().isNotEmpty &&
                !_awaitingUserTurn) ...[
              Center(
                child: _HintChip(
                  isLoading: _suggestLoadingId == lastAssistant.id,
                  onTap: _requestSuggestion,
                ),
              ),
              const SizedBox(height: 10),
            ],
            const SizedBox(height: 16),
          ],
        ),
        bottom: Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 8),
          child: _buildBottomControls(cs),
        ),
      ),
    );
  }

  /// "New chat" was tapped (main page or the Chats list): show the start menu
  /// so the user can pick how the new chat begins. Dismissing it leaves the
  /// current chat untouched — nothing is created until a card is chosen.
  Future<void> _promptNewChat() async {
    // Close the Chats drawer first. A dialog opened over an open Scaffold
    // drawer gets the drawer closed on dismissal anyway, and the list has no
    // business being visible behind the chooser.
    if (_drawerShowsChats) _closeDrawer();
    final choice = await showModeChooser(context);
    if (!mounted || choice == null) return;
    _startNewChat(choice);
  }

  /// Creates a new chat and, for roleplay, immediately begins the roleplay
  /// setup inside it.
  ///
  /// The order matters: the session is created FIRST, so the roleplay intro and
  /// everything that follows land in a fresh chat. The old flow ran the roleplay
  /// setup inside whichever chat happened to be open, which meant a roleplay
  /// could be started in the middle of an existing conversation.
  void _startNewChat(ChatMode choice) {
    _needsStartChoice = false;
    _resetSession();
    if (choice == ChatMode.roleplay) {
      if (!_brainReady) {
        // Reachable only from the Chats drawer while the model is still loading
        // (the drawer is not gated on it). Be honest instead of failing silently.
        DebugLog.log('RP', 'skipped: model not ready');
        showAppToast(
          context,
          'Still loading the model — start roleplay once it’s ready.',
          icon: Icons.hourglass_empty_rounded,
          duration: const Duration(seconds: 4),
        );
        return;
      }
      setState(() => _mode = ChatMode.roleplay);
      unawaited(_startRoleplayMode());
      return;
    }
    if (choice == ChatMode.topic) {
      if (!_brainReady) {
        DebugLog.log('TOPIC', 'skipped: model not ready');
        showAppToast(
          context,
          'Still loading the model — try a random topic once it’s ready.',
          icon: Icons.hourglass_empty_rounded,
          duration: const Duration(seconds: 4),
        );
        return;
      }
      setState(() => _mode = ChatMode.topic);
      unawaited(_startRandomTopic());
    }
  }

  /// Random topic: pick one question and ask it AS IF THE MODEL HAD.
  ///
  /// No LLM and no hidden tools, unlike roleplay — there is nothing for the user
  /// to approve. The difference that makes it work is one line: the question is
  /// recorded in the brain's history as an ASSISTANT turn, so when the user
  /// answers, the model sees "I asked this, they answered that" and replies to
  /// their answer instead of starting cold.
  Future<void> _startRandomTopic() async {
    // Read the pool every time, exactly like the roleplay scenario pool: the
    // file is user-editable, so an edit must take effect on the next topic chat
    // without restarting the app.
    final pool = await loadTopics(_packDir, seed: _pack.topicSeedJsonl);
    if (!mounted) return;
    if (pool.isEmpty) {
      DebugLog.log('TOPIC', 'no topics available');
      showAppToast(
        context,
        'No topics available.',
        icon: Icons.error_outline_rounded,
        duration: const Duration(seconds: 4),
      );
      return;
    }
    final topic = pickRandomTopic(pool);
    final text = topic.message;
    DebugLog.log('TOPIC', 'picked «${topic.topic}» text=$text');

    // Synchronous, BEFORE the awaits below: the opener must already be in the
    // brain's history in case the user answers while it is still being spoken.
    _brain.recordAppAssistantTurn(text);

    final msg = ChatMessage(role: MessageRole.assistant, text: text);
    setState(() {
      _messages.add(msg);
      _subtitleSentences = SentenceSplitter.split(text);
      _speakMode = SpeakMode.playing;
      _statusText = 'Playing...';
    });
    // Tagged as an app opener so a later reload replays it into the model's
    // context instead of dropping it as a dangling reply.
    unawaited(
      _sessionStore.append(
        StoredTurn(
          role: 'assistant',
          text: text,
          id: msg.id,
          mode: kAppOpenerTurn,
        ),
      ),
    );
    // Muted: the opener is already a bubble + subtitle; skip synthesis so it
    // appears immediately instead of waiting for TTS that will not be heard.
    if (!_ttsMuted) {
      try {
        await _speech.speakStreamed(
          text,
          onFirstAudio: () {
            if (!mounted) return;
            setState(() {
              _subtitleSentences = SentenceSplitter.split(text);
              _speakMode = SpeakMode.playing;
              _statusText = 'Playing...';
            });
          },
        );
      } catch (e) {
        DebugLog.log('TTS-ERR', 'topic opener: $e');
      }
    }
    if (mounted) {
      setState(() {
        _speakMode = SpeakMode.idle;
        _statusText = 'Tap to speak';
      });
    }
  }

  /// Main page for "there are no chats at all": the same start menu, as the
  /// page itself rather than as an overlay.
  Widget _buildStartChooser(ColorScheme cs) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: ModeChooser(onChoose: (m) => setState(() => _startNewChat(m))),
        ),
      ),
    );
  }

  /// The roleplay setup began: NO LLM — pick a random scenario and reply with
  /// the pre-prepared intro, spoken like a real partner message.
  Future<void> _startRoleplayMode() async {
    final String intro;
    try {
      intro = await _roleplay.startRoleplay();
    } catch (e) {
      DebugLog.log('RP', 'start failed: $e');
      if (mounted) {
        setState(() => _mode = ChatMode.free);
        showAppToast(
          context,
          'No roleplay scenarios available.',
          icon: Icons.error_outline_rounded,
          duration: const Duration(seconds: 4),
        );
      }
      return;
    }
    if (!mounted) return;
    final introMsg = ChatMessage(role: MessageRole.assistant, text: intro);
    setState(() {
      _messages.add(introMsg);
      _subtitleSentences = SentenceSplitter.split(intro);
      // The chips the user can tap to accept the scenario are lines THEY would
      // say, so they are in the user's own language — from the pack, next to the
      // intro they sit under. This was `const ["Yes, let's start!"]`, so a
      // Russian learner was offered an English line to agree to an English
      // lesson while the rest of the prompt insisted they only speak Russian.
      _cannedReplies =
          (_content?.approveReplies() ?? const ["Yes, let's start!"]);
      _speakMode = SpeakMode.playing;
      _statusText = 'Playing...';
    });
    unawaited(
      _sessionStore.append(
        StoredTurn(role: 'assistant', text: intro, id: introMsg.id),
      ),
    );
    // Muted: skip the spoken intro — the text and accept-chips are already up.
    if (!_ttsMuted) {
      try {
        await _speech.speakStreamed(
          intro,
          onFirstAudio: () {
            if (!mounted) return;
            setState(() {
              _subtitleSentences = SentenceSplitter.split(intro);
              _speakMode = SpeakMode.playing;
              _statusText = 'Playing...';
            });
          },
        );
      } catch (e) {
        DebugLog.log('TTS-ERR', 'roleplay intro: $e');
      }
    }
    if (mounted) {
      setState(() {
        _speakMode = SpeakMode.idle;
        _statusText = 'Tap to speak';
      });
    }
  }

  /// The user replied while roleplay was awaiting their choice. Consumed by the
  /// hidden tool calls; the resulting initiator becomes the REAL first user
  /// message of the session (sent through the normal master-prompt pipeline).
  Future<void> _handleRoleplayChoice(String userText) async {
    if (mounted) {
      setState(() {
        _speakMode = SpeakMode.thinking;
        _statusText = 'Thinking...';
        _killSuggest();
      });
    }
    RoleplayChoice choice;
    try {
      choice = await _roleplay.handleReply(userText);
    } catch (e) {
      DebugLog.log('RP', 'choice failed: $e');
      _roleplay.cancel();
      if (mounted) {
        setState(() => _mode = ChatMode.free);
        showAppToast(
          context,
          'Roleplay could not start.',
          icon: Icons.error_outline_rounded,
          duration: const Duration(seconds: 4),
        );
        _resetToIdle();
      }
      return;
    }
    DebugLog.log(
      'RP',
      'initiator=«${choice.initiator}» usedSuggested=${choice.usedSuggested}',
    );
    // The MODEL gets the generated initiator, as always. The user gets to see
    // what they actually said — approving it ("yes") or proposing their own
    // setting — because showing them a long instruction they never typed read as
    // "I sent one thing and something else appeared in my bubble".
    await _sendText(choice.initiator, displayText: userText);
  }

  /// Runs the hidden LLM-B suggestion call ON DEMAND (hint button tap).
  /// Same flipped-context tool as before, just user-triggered like the
  /// translate toggle: tap → spinner → chip replaces the hint button. The chip
  /// belongs to the current LLM-A message only — a new turn bumps
  /// [_suggestEpoch] via [_killSuggest] and discards the in-flight result.
  Future<void> _requestSuggestion() async {
    ChatMessage? lastAssistant;
    for (final m in _messages.reversed) {
      if (m.isAssistant) {
        lastAssistant = m;
        break;
      }
    }
    String? lastUserText;
    for (final m in _messages.reversed) {
      if (m.isUser) {
        lastUserText = m.text;
        break;
      }
    }
    final assistant = lastAssistant;
    if (assistant == null || assistant.text.trim().isEmpty) return;
    if (_cannedReplies.isNotEmpty || _suggestLoadingId != null) return;
    // Re-read the tool prompt live (edit-live, same as the send path, and
    // through the resolver for the same reason: the old top-level path stopped
    // existing when the files moved into the pack folder).
    _suggestPrompt = await _packs?.prompt('suggest') ?? _suggestPrompt;
    final gen = _tools.generation;
    final id = assistant.id;
    final replyText = assistant.text;
    final userText = lastUserText ?? '';
    setState(() => _suggestLoadingId = id);
    final token = _tools.start();
    try {
      final line = await suggestNextReply(
        client: _brain.client,
        history: _brain.messages,
        temperature: _brain.client.temperature ?? 0.4,
        systemPrompt: _suggestPrompt,
        cancelToken: token,
      );
      if (!mounted || _tools.isStale(gen)) return;
      final chip = line ?? _fallbackSuggestion();
      final chips = dedupeSuggestions(
        userText: userText,
        replyText: replyText,
        chips: [chip],
      );
      setState(() {
        _suggestLoadingId = null;
        _cannedReplies = chips;
      });
    } catch (e) {
      DebugLog.log('SUGGEST', 'flip tool failed: $e');
      if (!mounted || _tools.isStale(gen)) return;
      final chips = dedupeSuggestions(
        userText: userText,
        replyText: replyText,
        chips: [_fallbackSuggestion()],
      );
      setState(() {
        _suggestLoadingId = null;
        _cannedReplies = chips;
      });
    } finally {
      _tools.done(token);
    }
  }

  /// A suggested-reply chip was tapped: send it through the exact same
  /// pipeline as spoken input (the chip becomes the user's message).
  Future<void> _handleSuggestionTap(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    setState(() => _killSuggest());
    await _sendText(trimmed);
  }

  /// Hidden LLM-D corrections check for one user message. Fired strictly AFTER
  /// `brain.send` completes (see `_sendText`: reply first, correction second),
  /// so it never delays the reply — but the correction itself lands at
  /// ≈ LLM-A + LLM-D latency. Concurrent only with TTS, never with the reply
  /// call: true parallelism is blocked by the shared-client temperature race
  /// (`correctUserMessage` mutates `client.temperature`, and `chatCompletion`
  /// has no per-call override) and by llama-server's single slot (`-np 1`).
  /// Full-English input is skipped app-side inside [correctUserMessage] (no
  /// LLM call); malformed JSON also yields null — in both cases the bubble
  /// stays plain (no tick, no save). A real verdict attaches a
  /// [UserCorrection] to the message (by id, so a newer turn can never steal
  /// it) and banks the mistake.
  Future<void> _checkCorrection({
    required String userMsgId,
    required String userText,
    required int generation,
  }) async {
    final token = _tools.start();
    CorrectionResult? result;
    try {
      result = await correctUserMessage(
        client: _brain.client,
        message: userText,
        systemPrompt: _correctPrompt,
        targetLang: _configuredPair.target,
        nativeLang: _configuredPair.native_,
        cancelToken: token,
      );
      // A small model sometimes claims a mistake but echoes the message
      // unchanged in corrected_message. That verdict cannot be drawn as a
      // diff, and a "Checked" chip over a plain bubble looks like a dead
      // feature. Ask once more with an explicit output rule before settling
      // for the explanation-only fallback in UserTurnCard.
      final idxNow = _messages.indexWhere((m) => m.id == userMsgId);
      final textNow = idxNow >= 0 ? _messages[idxNow].text : userText;
      if (result != null &&
          result.hasMistakes &&
          !hasCorrectionDiff(diffWords(textNow, result.correctedMessage)) &&
          !_tools.isStale(generation)) {
        DebugLog.log('CORRECT-RETRY', 'rewrite came back unchanged');
        result = await correctUserMessage(
          client: _brain.client,
          message: userText,
          systemPrompt:
              '$_correctPrompt\n\n'
              'HARD OUTPUT RULE: when has_mistakes is true, corrected_message '
              'MUST apply the fix and therefore differ from the message. '
              'Never echo the original unchanged.',
          targetLang: _configuredPair.target,
          nativeLang: _configuredPair.native_,
          cancelToken: token,
        );
      }
    } finally {
      _tools.done(token);
      // The manual button shows a spinner from the tap until here — success,
      // skip, failure or cancellation all clear it. Auto checks have no id set,
      // so this is a no-op for them.
      if (mounted && _grammarLoadingId == userMsgId) {
        setState(() => _grammarLoadingId = null);
      }
    }
    if (!mounted || _tools.isStale(generation) || result == null) return;
    final idx = _messages.indexWhere((m) => m.id == userMsgId);
    if (idx < 0) return;
    final msg = _messages[idx];
    final correction = UserCorrection(
      corrected: result.correctedMessage,
      explanations: result.explanations,
      hasMistakes: result.hasMistakes,
    );
    setState(() {
      // Rebuild EVERY field, not just the correction. Dropping turnIndex or id
      // here used to strip Undo from the bubble the moment a check landed --
      // the same regression the auto path already guards against.
      _messages[idx] = ChatMessage(
        role: msg.role,
        text: msg.text,
        meta: msg.meta,
        audioPath: msg.audioPath,
        audioDuration: msg.audioDuration,
        timestamp: msg.timestamp,
        structured: msg.structured,
        sentences: msg.sentences,
        mode: msg.mode,
        correction: correction,
        turnIndex: msg.turnIndex,
        id: msg.id,
      );
    });
    // Bank real mistakes only: the diff must carry actual del+ins spans.
    // A degenerate verdict shows its explanation but saves nothing — the
    // card and the bank use the same hasCorrectionDiff check.
    final useful = hasCorrectionDiff(
      diffWords(msg.text, result.correctedMessage),
    );
    if (result.hasMistakes && useful) {
      try {
        await _ensureMistakeStore();
        final before = _mistakeStore?.entries.length ?? 0;
        await _mistakeStore?.addOrBump(
          original: msg.text,
          corrected: result.correctedMessage,
          explanations: result.explanations.join('\n'),
          pair: _configuredPair.id,
        );
        // A brand-new mistake is unseen again; a repeat of one the user has
        // already cleared must NOT re-raise the badge, so only a new entry
        // (not a dedup bump) counts.
        if (mounted && (_mistakeStore?.entries.length ?? 0) > before) {
          setState(() => _mistakesBadge++);
        }
      } catch (e) {
        DebugLog.log('MISTAKES', 'save failed: $e');
      }
    }
  }

  /// A short, log-safe rendering of a message body.
  static String _truncateForLog(String s) =>
      s.length <= 60 ? s : '${s.substring(0, 60)}…';

  /// Takes back the user's message at [index] and everything that came after it.
  ///
  /// The case: a message typed by accident, or transcribed wrongly by STT, is
  /// already in the model's context and the model is about to answer it. Tapping
  /// undo must leave the app exactly as it was before that message was sent --
  /// not merely hide the bubble.
  ///
  /// Everything that could still be working is stopped first, through the same
  /// seam a new message already uses. `_tools.cancelAll()` retires the hidden
  /// tool calls AND bumps the generation, and the generation is what the send
  /// path now checks after its await -- so a reply that was already in flight is
  /// discarded when it lands instead of rebuilding the undone turn.
  ///
  /// Then three stores are reverted in step, because they are three separate
  /// lists and a partial revert is worse than none:
  ///   * `_messages`          the bubbles on screen
  ///   * `_sessionStore`      the transcript on disk, so a reload agrees
  ///   * `_brain`             the model's context, rebuilt from the transcript
  ///
  /// The brain is rebuilt rather than edited, because it keeps derived state too
  /// -- `_recentSpeeches`, the guard that stops the model repeating a reply it
  /// already gave -- and that has to shrink by exactly as much as the context.
  ///
  /// Undoing is only offered on a user's own message and only for the LAST one:
  /// it is a "I did not mean to send that" button, not history editing. Anything
  /// earlier is reachable by undoing forwards from there.
  Future<void> _undoMessage(int index) async {
    if (index < 0 || index >= _messages.length) return;
    final target = _messages[index];
    if (!canUndoMessage(_messages, index)) return;

    DebugLog.log(
      'UNDO',
      'removing «${_truncateForLog(target.text)}» and '
          '${_messages.length - index - 1} message(s) after it',
    );

    // 1. Stop everything that could still be running. Same order as the seam a
    //    new message uses, so there is one way to interrupt a turn.
    _tools.cancelAll();
    _killSuggest();
    _killTranslate();
    await _speech.stopStreaming();
    await _speech.stopPlayback();
    // The replay audio belongs to the reply we are about to remove.
    _speech.clearReplayAudio();

    // 2. Cut the transcript. `turnIndex` is the reference into the store, which
    //    is NOT the same as this list's index -- see ChatMessage.turnIndex.
    final cut = target.turnIndex;
    final removed = _messages.sublist(index);
    setState(() {
      _messages.removeRange(index, _messages.length);
      // Any bubble that was mid-playback is now orphaned.
      for (final m in removed) {
        m.isPlaying.value = false;
      }
      _cannedReplies = const [];
      _subtitleSentences = const [];
      _statusText = 'Tap to speak';
      _speakMode = SpeakMode.idle;
      _awaitingUserTurn = false;
    });
    // 3. Rebuild the model's context SYNCHRONOUSLY, and before any disk I/O.
    //
    // This ordering is the fix, and it was backwards. The in-memory context is
    // what the next reply is built from; the transcript on disk only matters if
    // the app is closed. Awaiting the write first meant the live context was
    // gated behind an unrelated disk operation, and when that never returned the
    // removed message stayed in the model's context with the bubble already gone
    // -- the exact report: undo the football message, ask "you?", and the model
    // answers about football. The store said 1 turn, the model still had 5, and
    // no part of the UI could show the difference.
    //
    // So: cut the turns in memory, rebuild the context from the cut, and only
    // then write. The context is derived from `turns` by [contextFromTurns],
    // which is NOT one-to-one -- it merges consecutive same-role turns and drops
    // a leading assistant run -- so the context must be rebuilt AFTER the cut
    // rather than sliced by index.
    if (cut != null) {
      _sessionStore.cutFrom(cut);
    }
    _brain.restoreContext(_sessionStore.contextMessages);
    DebugLog.log(
      'UNDO',
      'model context now ${_brain.contextUsage.messageCount} message(s)',
    );

    // 4. Persist last. A failure here is loud but cannot affect the live
    //    conversation, which is the correct way round for a write.
    if (cut != null) {
      try {
        await _sessionStore.save();
      } catch (e) {
        DebugLog.log(
          'UNDO',
          'the transcript could NOT be written ($e). The '
              'model context is already correct, but this message will come back '
              'after a restart.',
        );
      }
    }

    if (mounted) {
      setState(() {});
    }
    DebugLog.log(
      'UNDO',
      'now showing ${_messages.length} message(s), '
          'transcript has ${_sessionStore.turns.length} turn(s)',
    );
  }

  /// Replay the saved TTS of the last reply. A speaker icon (not a circular
  /// arrow) because it re-plays AUDIO, and it sits immediately to the LEFT of
  /// the LLM-A bubble, vertically centred on it, so the pairing is obvious.
  Widget _buildReplayButton(ColorScheme cs) {
    final semanticColors =
        Theme.of(context).extension<AppSemanticColors>() ??
        AppSemanticColors.light;
    return InkWell(
      onTap: _handleReplyReplay,
      customBorder: const CircleBorder(),
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: semanticColors.replayContainer,
          shape: BoxShape.circle,
        ),
        child: Icon(
          _replayingReply ? Icons.stop_rounded : Icons.volume_up_rounded,
          size: 24,
          color: semanticColors.replay,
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

  /// Bottom input dock: a single clearly bounded container holding the text
  /// input, the mic with balanced secondary controls, and the "how to say"
  /// helper as its own separated action row.
  Widget _buildBottomControls(ColorScheme cs) {
    final textEnabled = _speakMode == SpeakMode.idle;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: AppMotion.durationFor(context, AppMotion.standard),
              curve: AppMotion.standardCurve,
              alignment: Alignment.topCenter,
              child: _textInputOpen
                  ? Column(
                      key: const ValueKey('chat-text-input-open'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildTextInput(cs),
                        const SizedBox(height: 10),
                      ],
                    )
                  : const SizedBox(
                      key: ValueKey('chat-text-input-closed'),
                      width: double.infinity,
                    ),
            ),
            Center(
              child: SpeakButton(mode: _speakMode, onTap: _handleTap, size: 96),
            ),
            const SizedBox(height: 12),
            // The middle ("How to say") button is centred on the exact axis
            // of the mic/speak button. The side buttons sit symmetrically
            // around it, so their unequal label widths can never shift it.
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _buildSecondaryPill(
                        cs,
                        buttonKey: const ValueKey('keyboard-toggle-button'),
                        tooltip: textEnabled
                            ? (_textInputOpen
                                  ? 'Close text input'
                                  : 'Type instead of speaking')
                            : 'Text input is disabled while the AI is busy',
                        icon: _textInputOpen
                            ? Icons.keyboard_alt_outlined
                            : Icons.keyboard_outlined,
                        label: _textInputOpen ? 'Close' : 'Type',
                        onPressed: textEnabled
                            ? () {
                                setState(
                                  () => _textInputOpen = !_textInputOpen,
                                );
                                if (_textInputOpen) {
                                  WidgetsBinding.instance.addPostFrameCallback((
                                    _,
                                  ) {
                                    if (mounted) _inputFocus.requestFocus();
                                  });
                                }
                              }
                            : null,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _buildSecondaryPill(
                    cs,
                    buttonKey: const ValueKey('how-to-say-button'),
                    tooltip: 'How to say that',
                    icon: Icons.help_outline,
                    label: 'How to say',
                    onPressed: _openHowToSay,
                    primary: true,
                  ),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _buildSecondaryPill(
                        cs,
                        buttonKey: const ValueKey('new-chat-button'),
                        tooltip: 'New chat',
                        icon: Icons.add_comment_outlined,
                        label: 'New chat',
                        onPressed: _promptNewChat,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Neutral outlined pill identical in style/colors to the Hint chip:
  /// icon on the left, short label beside it.
  Widget _buildSecondaryPill(
    ColorScheme cs, {
    Key? buttonKey,
    required String tooltip,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool primary = false,
  }) {
    final enabled = onPressed != null;
    final accent = primary
        ? cs.onPrimary
        : (enabled ? cs.primary : cs.outline.withValues(alpha: 0.45));
    final foreground = primary
        ? cs.onPrimary
        : (enabled ? cs.onSurfaceVariant : cs.outline.withValues(alpha: 0.55));
    return Tooltip(
      message: tooltip,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: InkWell(
            key: buttonKey,
            onTap: onPressed,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: Ink(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                color: primary ? cs.primary : cs.surfaceContainerLow,
                border: Border.all(
                  color: primary
                      ? cs.primary
                      : cs.outlineVariant.withValues(alpha: 0.75),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 15, color: accent),
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The type-to-talk field + airplane send button.
  Widget _buildTextInput(ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: cs.shadow.withValues(alpha: 0.07),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _inputController,
              focusNode: _inputFocus,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submitText(),
              style: const TextStyle(fontSize: 15),
              decoration: const InputDecoration(
                hintText: 'Type your reply…',
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton.filled(
            onPressed: _submitText,
            tooltip: 'Send',
            icon: const Icon(Icons.send_rounded, size: 20),
          ),
        ],
      ),
    );
  }

  void _submitText() {
    final text = _inputController.text.trim();
    if (text.isEmpty) return;
    unawaited(_sendText(text));
  }

  Widget _buildProviderSetup(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          const SizedBox(height: 6),
          _buildStatusPill(cs),
          const Spacer(flex: 2),
          Icon(Icons.cloud_off_rounded, size: 54, color: cs.outline),
          const SizedBox(height: 18),
          Text(
            'Online AI is not set up yet.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'No online provider is configured. Add a provider, or use the '
            'local model to keep going offline.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: () => _openLlmSettings(section: llmModeOnline),
            icon: const Icon(Icons.tune_rounded),
            label: const Text('Configure online provider'),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => _switchProvider(_providerLocal),
            icon: const Icon(Icons.memory_rounded),
            label: const Text('Use local AI'),
          ),
          const Spacer(flex: 2),
        ],
      ),
    );
  }

  /// The local mirror of the online setup screen: provider=local was chosen
  /// (or "Use local AI" was clicked) but the catalogue has no GGUF on disk.
  /// The honest exit is the model page, where one can be picked and
  /// fetched — not a spinner, and not a Model-not-found for a file nobody
  /// ever asked to download.
  Widget _buildLocalModelSetup(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          const SizedBox(height: 6),
          _buildStatusPill(cs),
          const Spacer(flex: 2),
          Icon(Icons.memory_rounded, size: 54, color: cs.outline),
          const SizedBox(height: 18),
          Text(
            'No local model is installed.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'None of the chat models are on this machine, so local AI has '
            'nothing to run. Choose or download one, or set up an online '
            'provider instead.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: () => _openLlmSettings(section: llmModeLocal),
            icon: const Icon(Icons.download_rounded),
            label: const Text('Download or choose a local model'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _openLlmSettings(section: llmModeOnline),
            icon: const Icon(Icons.cloud_outlined),
            label: const Text('Configure online provider'),
          ),
          const Spacer(flex: 2),
        ],
      ),
    );
  }

  Widget _buildModelLoading(ColorScheme cs) {
    // Special loading state: the big speak button is visible but disabled and
    // dimmed. Only the app bar (settings) remains usable, so a model that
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

  /// Sits above the status pill while the model is thinking. A toast vanished
  /// before the first reply arrived, so the explanation is now part of the
  /// screen for exactly as long as the thinking state lasts.
  Widget _buildFirstReplyHint(ColorScheme cs) => Center(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.info_outline_rounded,
          size: 13,
          color: cs.onSurfaceVariant.withValues(alpha: 0.75),
        ),
        const SizedBox(width: 5),
        Text(
          'The first reply takes longer. The next ones are much faster.',
          style: TextStyle(
            color: cs.onSurfaceVariant.withValues(alpha: 0.8),
            fontSize: 12,
          ),
        ),
      ],
    ),
  );

  Widget _buildStatusPill(ColorScheme cs) {
    // Idle "Tap to speak" duplicates the big mic button; keep the pill only
    // for real states (listening / thinking / playing / errors).
    if (_speakMode == SpeakMode.idle && _statusText == 'Tap to speak') {
      return const SizedBox.shrink();
    }
    final semanticColors =
        Theme.of(context).extension<AppSemanticColors>() ??
        AppSemanticColors.light;
    Color bg;
    IconData icon;
    Color fg;
    switch (_speakMode) {
      case SpeakMode.recording:
        bg = cs.errorContainer;
        icon = Icons.mic_rounded;
        fg = cs.error;
        break;
      case SpeakMode.thinking:
        bg = cs.primaryContainer;
        icon = Icons.psychology_alt_rounded;
        fg = cs.primary;
        break;
      case SpeakMode.playing:
        bg = semanticColors.replayContainer;
        icon = Icons.volume_up_rounded;
        fg = semanticColors.replay;
        break;
      default:
        bg = cs.surfaceContainerLow;
        icon = Icons.touch_app_rounded;
        fg = cs.onSurfaceVariant;
    }

    return AnimatedSwitcher(
      duration: AppMotion.durationFor(context, AppMotion.quick),
      switchInCurve: AppMotion.enter,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(
            begin: 0.97,
            end: 1,
          ).animate(CurvedAnimation(parent: animation, curve: AppMotion.enter)),
          child: child,
        ),
      ),
      child: Center(
        key: ValueKey('$_speakMode-$_statusText'),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadii.pill),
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
      ),
    );
  }
}

/// Hint button under the MAIN reply card (where the suggestion chip used to
/// appear automatically). Tap → spinner while the hidden LLM-B call runs →
/// the suggestion chip replaces this button. A new turn bumps [_suggestEpoch]
/// so the next round starts back at this button; the chip is only ever shown
/// for the LLM-A message it was requested for.
class _HintChip extends StatelessWidget {
  const _HintChip({required this.isLoading, required this.onTap});

  final bool isLoading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = cs.primary;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: InkWell(
          onTap: isLoading ? null : onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              color: cs.surfaceContainerLow,
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.75),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: AppMotion.durationFor(context, AppMotion.quick),
                    child: isLoading
                        ? SizedBox(
                            key: const ValueKey('hint-loading'),
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: accent,
                            ),
                          )
                        : Icon(
                            Icons.auto_awesome_outlined,
                            key: const ValueKey('hint-idle'),
                            size: 15,
                            color: accent,
                          ),
                  ),
                  const SizedBox(width: 6),
                  AnimatedSwitcher(
                    duration: AppMotion.durationFor(context, AppMotion.quick),
                    child: Text(
                      isLoading ? 'Thinking…' : 'Hint',
                      key: ValueKey(isLoading),
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Labeled translate toggle under the MAIN reply card (the LLM-A text the
/// user reads while chatting). First tap: runs the hidden LLM-C call and
/// swaps the card to the all-English text; tap again → back to the original.
/// VISUAL ONLY — TTS/context are never touched. Shown only when the reply
/// contains Japanese (app-side detection).
class _MainTranslateChip extends StatelessWidget {
  const _MainTranslateChip({
    required this.isActive,
    required this.isLoading,
    required this.onTap,
    required this.nativeLanguageName,
  });

  final bool isActive;
  final bool isLoading;
  final VoidCallback onTap;

  /// The language the chip translates INTO, by name. A parameter rather than a
  /// hardcoded 'English' because this chip once promised English to every
  /// learner: a Russian user was offered "Translate to English" on a Japanese
  /// bubble, and tapping it sent Japanese through an English-only prompt.
  final String nativeLanguageName;

  @override
  Widget build(BuildContext context) {
    final semanticColors =
        Theme.of(context).extension<AppSemanticColors>() ??
        AppSemanticColors.light;
    final color = semanticColors.translate;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: InkWell(
          onTap: isLoading ? null : onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              color: semanticColors.translateContainer,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: AppMotion.durationFor(context, AppMotion.quick),
                    child: isLoading
                        ? SizedBox(
                            key: const ValueKey('translate-loading'),
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: color,
                            ),
                          )
                        : Icon(
                            isActive
                                ? Icons.translate_rounded
                                : Icons.translate_outlined,
                            key: ValueKey('translate-$isActive'),
                            size: 15,
                            color: color,
                          ),
                  ),
                  const SizedBox(width: 6),
                  AnimatedSwitcher(
                    duration: AppMotion.durationFor(context, AppMotion.quick),
                    child: Text(
                      // Phase 21: the chip translates INTO the language the user
                      // already speaks, so the label names that language rather
                      // than claiming English.
                      isActive
                          ? 'Show original'
                          : 'Translate to $nativeLanguageName',
                      key: ValueKey('$isActive-$nativeLanguageName'),
                      style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Explain button on the main reply card and in history.
///
/// Uses the "hint" semantic color: explaining is the reflective, teaching
/// counterpart to the translate chip, not another navigation action.
class _MainExplainChip extends StatelessWidget {
  const _MainExplainChip({
    required this.isLoading,
    required this.isVisible,
    required this.onTap,
  });

  final bool isLoading;
  final bool isVisible;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final semanticColors =
        Theme.of(context).extension<AppSemanticColors>() ??
        AppSemanticColors.light;
    final color = semanticColors.hint;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: InkWell(
          onTap: isLoading ? null : onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              color: semanticColors.hintContainer,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: AppMotion.durationFor(context, AppMotion.quick),
                    child: isLoading
                        ? SizedBox(
                            key: const ValueKey('explain-loading'),
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: color,
                            ),
                          )
                        : Icon(
                            isVisible
                                ? Icons.lightbulb_rounded
                                : Icons.lightbulb_outlined,
                            key: ValueKey('explain-$isVisible'),
                            size: 15,
                            color: color,
                          ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isVisible
                        ? 'Hide explanation'
                        : (isLoading ? 'Explain' : 'Show explanation'),
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dictionary isolate entry points.
//
// These MUST be top-level, and the isolate MUST be started with
// [Isolate.spawn], not [Isolate.run] from an instance method: in AOT builds an
// `Isolate.run` closure captures `this`, whose fields (SpeechService, the LLM
// service, the tool harness) are unsendable. The spawn throws before doing any
// work and dictionary-backed pairs silently have NO lookup at all. A top-level
// entry point plus a message of only ports and strings cannot capture the page.

ImportResult importDictionaryInIsolate(
  String zipPath,
  String partialDb, {
  String? label,
}) {
  DictionaryStore.removeDatabaseFiles(partialDb);
  final store = DictionaryStore.open(partialDb);
  try {
    return importDictionaryZip(
      zipPath,
      store,
      onProgress: label == null
          ? null
          : (done, total) {
              DebugLog.log('DICT', 'importing $label $done/$total');
            },
    );
  } finally {
    store.close();
  }
}

({int chars, bool complete, bool rebuilt}) inspectDictionaryInIsolate(
  String dbPath,
) {
  final store = DictionaryStore.open(dbPath);
  try {
    return (
      rebuilt: store.ensureLookupIndexes(),
      chars: store.hasAlphabet ? 0 : store.repairAlphabet(),
      complete: store.hasDictionary,
    );
  } finally {
    store.close();
  }
}

Future<({int chars, bool complete, bool rebuilt})>
inspectDictionaryInBackground(String dbPath) async {
  final port = ReceivePort();
  await Isolate.spawn(_inspectDictionaryEntry, (
    port: port.sendPort,
    path: dbPath,
  ));
  try {
    return await port.first as ({int chars, bool complete, bool rebuilt});
  } finally {
    port.close();
  }
}

void _inspectDictionaryEntry(({SendPort port, String path}) message) {
  message.port.send(inspectDictionaryInIsolate(message.path));
}

Future<ImportResult> importDictionaryInBackground(
  String zipPath,
  String partialDb, {
  String? label,
}) async {
  final port = ReceivePort();
  await Isolate.spawn(_importDictionaryEntry, (
    port: port.sendPort,
    zip: zipPath,
    partial: partialDb,
    label: label,
  ));
  try {
    return await port.first as ImportResult;
  } finally {
    port.close();
  }
}

void _importDictionaryEntry(
  ({SendPort port, String zip, String partial, String? label}) message,
) {
  message.port.send(
    importDictionaryInIsolate(
      message.zip,
      message.partial,
      label: message.label,
    ),
  );
}
