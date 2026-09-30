import 'dart:convert';

import '../debug/debug_log.dart';
import 'pack_checks.dart';
import '../brain/roleplay/roleplay_initiators.dart' show RpScenarioLike;
import 'language_pack.dart';
import 'pack_store.dart';

/// One pack's content, loaded from its folder.
///
/// This is the single place every language-specific string is read from. It
/// exists because the alternative failed in a way that was invisible: the four
/// prompts were routed through files, and the roleplay texts — the intro the
/// user sees, the approval classifier, the scenario extractor, the initiator
/// sent to the model — were left as Dart constants. A second language would then
/// have had its prompts translated and its roleplay machinery still telling it
/// to roleplay a Japanese café barista.
///
/// **Every read falls back to the shipped const, and every fallback logs.** The
/// fallback is not a nicety: a pack missing one file should still produce a
/// working session, and an *empty* prompt would be worse than the shipped text.
/// The log is what makes the trade safe — without it, a partly-written pack
/// quietly behaves like another language and nothing anywhere reports it.
class PackContent {
  PackContent(this._store, this._pack, {bool Function(String)? isSkeleton})
      : _isSkeleton = isSkeleton ?? _neverSkeleton;

  final PackStore _store;
  final LanguagePack _pack;

  /// Tells a TODO placeholder from real content.
  ///
  /// A placeholder is non-empty, so a presence check alone would happily use it —
  /// and the model would be handed "TODO: this file has not been written yet" as
  /// its system prompt, which it would comply with. The four prompts were safe
  /// because the resolver's `readOrSeed` takes this predicate; the five files
  /// added later are read by [_read] and were NOT being checked, so a custom pair
  /// created in the app sent its placeholders straight to the model.
  bool Function(String) _isSkeleton;

  /// Default: nothing is a placeholder, so a present file is used. Correct for a
  /// shipped pack, whose files are never stubs.
  static bool _neverSkeleton(String _) => false;

  /// Installs the predicate, for a discovered pack.
  void useSkeletonPredicate(bool Function(String content) predicate) {
    _isSkeleton = predicate;
  }

  /// Cached per load, because the resolver is asked for the same roleplay
  /// texts on every turn and re-reading a file per turn is a measurable cost on
  /// a path that runs while the user waits.
  Map<String, dynamic>? _roleplay;
  Map<String, String>? _toolPrompts;
  List<List<String>>? _voiceCache;
  Map<String, dynamic>? _checksCache;

  String get packId => _pack.id;

  // ---------------------------------------------------------------- prompts

  /// One of the four prompts, by role.
  Future<String> prompt(String role) async {
    final file = LanguagePack.promptFileOf[role];
    final seed = _pack.shippedPrompt(role);
    if (file == null) {
      DebugLog.log('LANGPACK', 'unknown prompt role "$role"');
      return seed;
    }
    return _read(file, seed, label: '$role.md');
  }

  /// The SHIPPED pack's seed for a file, as the per-file fallback text.
  ///
  /// An asset-backed pack's seeds are null in Dart by design (its text is in
  /// bundled files, read asynchronously), so the fallback for a missing file has
  /// to come from the shipped pack rather than from an empty string. Without this
  /// a pack with a missing `roleplay.json` would show an EMPTY intro.
  String _fallbackSeed(String getter) => switch (getter) {
        'roleplayJson' => LanguagePack.fallback.roleplayJson ?? '',
        'toolPromptsJson' => LanguagePack.fallback.toolPromptsJson ?? '',
        'userVoiceJson' => LanguagePack.fallback.userVoiceJson ?? '',
        'checksJson' => LanguagePack.fallback.checksJson ?? '',
        _ => '',
      };

  /// The text to use when this pack has none of its own.
  ///
  /// **Not** `_pack.roleplayIntroTemplate`. A DISCOVERED pack's fields are all
  /// empty by construction, so "the pack's own shipped text" is empty for exactly
  /// the packs that need a fallback most — and a roleplay intro of `""` would give
  /// a Russian learner a blank line where "Let's role-play in a cafe…" should be.
  /// The floor is the SHIPPED pack, always.
  String _floor(String own, String Function(LanguagePack) shipped) =>
      own.trim().isNotEmpty ? own : shipped(_pack.shipped ? _pack : LanguagePack.fallback);

  /// Reads one file, logging when the shipped text is used instead.
  ///
  /// Three ways a file can be unusable, and each says which, because "it fell
  /// back" with no reason is the failure this whole class exists to prevent:
  /// missing, empty, or still a TODO placeholder.
  Future<String> _read(String file, String seed, {required String label}) async {
    final f = await _store.tryRead(_pack.id, file);
    if (f != null && f.trim().isNotEmpty) {
      if (!_isSkeleton(f)) return f;
      DebugLog.log('LANGPACK', '${_pack.id}/$label is still a TODO placeholder '
          '— FELL BACK to shipped. Nothing was sent to the model.');
      return seed;
    }
    DebugLog.log('LANGPACK',
        '${_pack.id}/$label ${f == null ? "missing" : "empty"} — FELL BACK to '
        '${_pack.id == LanguagePack.engJp.id ? "shipped" : "eng-jp"} text. '
        'This turn uses another pair\'s wording.');
    return seed;
  }

  // ------------------------------------------------------- cached file content
  //
  // The app calls [load] once at boot and after a pair switch, then reads these
  // on the hot path. The accessors are SYNCHRONOUS on purpose: the files are
  // already read, and the alternative is either an async getter in the middle of
  // a build (which cannot be awaited) or re-reading a file while the user waits
  // for a reply.
  //
  // Each returns the shipped const when the cache is empty, so a caller that
  // forgot to [load] gets the previous behaviour rather than an empty string.
  // That matters most for the prompts: an empty prompt reaching the model is
  // worse than the shipped one.

  /// Reads every file this class serves.
  Future<void> load() async {
    _roleplay = _decode(await _read(
        'roleplay.json', _pack.roleplayJson ?? _fallbackSeed('roleplayJson'),
        label: 'roleplay.json'));


    final tp = _stringMap(_decode(await _read(
        'tool-prompts.json',
        _pack.toolPromptsJson ?? _fallbackSeed('toolPromptsJson'),
        label: 'tool-prompts.json')));
    _toolPrompts = {
      ...tp,
      // The active variant is stored under its ROLE name. Which letter that is
      // ('B' today) is a QC-era artefact, and the loader does not know it, so it
      // takes whatever `approval` / `create_setting` holds and only falls back to
      // a letter when the file omitted both.
      // A DISCOVERED pack has empty const maps, so the floor here is the shipped
      // pack. Without this a custom pack's first tool call would carry an EMPTY
      // prompt, which makes the approval classifier meaningless — it would return
      // nothing and every reply would take the "suggest" path.
      'approval': _nonEmpty(tp)['approval'] ??
          tp['B'] ??
          _floor(_pack.approvalToolPromptActive,
              (p) => p.approvalToolPromptActive),
      'create_setting': _nonEmpty(tp)['create_setting'] ??
          tp['B'] ??
          _floor(_pack.createSettingToolPromptActive,
              (p) => p.createSettingToolPromptActive),
    };

    final voice = _decode(await _read(
        'user-voice.json',
        _pack.userVoiceJson ?? _fallbackSeed('userVoiceJson'),
        label: 'user-voice.json'));
    final roleplayPool = _stringList(voice['roleplay']);
    final freePool = _stringList(voice['free']);
    _voiceCache = [
      // An empty pool would crash `_fallbackSuggestion` on `pool.length == 0`,
      // which is a hard crash in a code path that only runs when a tool failed.
      roleplayPool.isEmpty ? userVoicePool() : roleplayPool,
      freePool.isEmpty ? genericFallbackPool() : freePool,
    ];

    _checksCache = _decode(await _read(
        'checks.json', _pack.checksJson ?? _fallbackSeed('checksJson'),
        label: 'checks.json'));
  }

  // ------------------------------------------------------------------ roleplay

  /// The intro template: the line the USER READS when roleplay starts
  /// ("Let's role-play in a cafe. I'm the barista…").
  ///
  /// Display-only and never shown to the model during the live flow, but it is
  /// spoken by TTS and stored as an assistant turn, so a later session reload
  /// replays it. A pack that cannot change this string shows an English sentence
  /// about a Japanese café to a Russian learner.
  String introTemplate() {
    final t = _roleplay?['intro'];
    if (t is String && t.trim().isNotEmpty) return t;
    return _floor(_pack.roleplayIntroTemplate,
        (p) => p.roleplayIntroTemplate);
  }

  /// The "user message" the MODEL receives as the first real turn of the
  /// roleplay.
  ///
  /// This is the single most pair-specific string in the app after the master
  /// prompt, because it is what tells the model which language to speak. Leaving
  /// it as a Dart const meant a new pack's roleplay still started in Japanese.
  String initiatorTemplate() {
    final t = _roleplay?['initiator'];
    if (t is String && t.trim().isNotEmpty) return t;
    return _floor(_pack.activeInitiator, (p) => p.activeInitiator);
  }

  /// Whether this pack supplies its own initiator, rather than borrowing one.
  bool get hasOwnInitiator =>
      (_roleplay?['initiator'] is String) &&
      ((_roleplay?['initiator'] as String).trim().isNotEmpty);

  /// The one-tap replies offered under a roleplay intro, in the language the
  /// USER speaks.
  ///
  /// These are lines the user would SAY, so they belong in the native language —
  /// exactly like [introTemplate], which sits beside them on screen. They were a
  /// hardcoded `const ["Yes, let's start!"]` in the page, which handed an English
  /// speaker's phrasing to a Russian learner at the moment they are deciding
  /// whether to start, and made the approval word list do the work of choosing a
  /// phrase it was never designed to choose.
  List<String> approveReplies() {
    final own = _stringList(_roleplay?['approve_replies']);
    if (own.isNotEmpty) return own;
    return const ['Yes, let\'s start!'];
  }

  // ------------------------------------------------------------- tool prompts

  /// The approval-classifier prompt, filled for [proposed] and [userText].
  ///
  /// Hidden from the user, which is why it is easy to forget: nothing on screen
  /// changes if it stays English. A pack that could not change it would have the
  /// model asked in English whether the user wants a Japanese café barista.
  String approvalPrompt(RpScenarioLike proposed, String userText) {
    final p = _toolPrompts?['approval'] ??
        _floor(_pack.approvalToolPromptActive,
            (p) => p.approvalToolPromptActive);
    return _fill(p, proposed).replaceAll('{message}', userText);
  }

  /// The scenario-extractor prompt, filled for [userText].
  String createSettingPrompt(String userText) {
    final p = _toolPrompts?['create_setting'] ??
        _floor(_pack.createSettingToolPromptActive,
            (p) => p.createSettingToolPromptActive);
    return p.replaceAll('{message}', userText);
  }

  String _fill(String template, RpScenarioLike s) => template
      .replaceAll('{setting}', s.setting)
      .replaceAll('{llm_role}', s.llmRole)
      .replaceAll('{user_role}', s.userRole);

  // -------------------------------------------------------------------- voice

  /// The two fallback chip pools: what the USER would say.
  ///
  /// Pair-specific in roleplay (the chips are written as target-language lines)
  /// and language-neutral in free mode, but both live in one file because they
  /// are one feature and a user editing one wants to see the other.
  /// The two user-chip pools, in order: roleplay first, then free-mode.
  ///
  /// Exposed because the ORDER is the contract — the roleplay controller takes
  /// index 0 and the fallback suggestion takes index 1 — and a test that had to
  /// guess which was which could not pin either.
  List<List<String>> get voicePools =>
      _voiceCache ?? [userVoicePool(), genericFallbackPool()];

  List<String> userVoicePool() {
    final c = _voiceCache?[0];
    if (c != null && c.isNotEmpty) return c;
    return _pack.userVoicePool.isNotEmpty
        ? _pack.userVoicePool
        : LanguagePack.fallback.userVoicePool;
  }

  List<String> genericFallbackPool() {
    final c = _voiceCache?[1];
    if (c != null && c.isNotEmpty) return c;
    return _pack.genericFallbackPool.isNotEmpty
        ? _pack.genericFallbackPool
        : LanguagePack.fallback.genericFallbackPool;
  }

  /// The roleplay intro, filled. Convenience for the boot-time path.
  String introFor(RpScenarioLike s) => _fill(introTemplate(), s);

  // ------------------------------------------------------------------ warmup

  /// The TTS warmup line, in the TARGET language.
  ///
  /// No file: it is one short line, never shown to the user, and a file for it
  /// would be a file nobody opens. It is still per-pack, which is what matters --
  /// a Russian session warming up by speaking Japanese exercises the wrong
  /// script, and `warmup.dart` hardcoded '今日は。' until this was wired.
  String warmupProbe() => _floor(_pack.warmupProbe, (p) => p.warmupProbe);

  // ----------------------------------------------------------------- checks

  /// `checks.json`: the behavioural rules that follow the pair.
  ///
  /// The romaji list and the whisper blocklist were private constants in
  /// `stt/hallucination.dart`. A Russian pack still benefits from the whisper
  /// blocklist — those phrases come from Whisper's training data, not from the
  /// language being learned, and the shipped list already spans three languages.
  /// The romaji list is genuinely ja-specific and simply does not apply.
  PackChecks checks() {
    final d = _checksCache ?? const <String, dynamic>{};
    final seed = PackChecks.forTarget(_pack.target, _pack.native);
    return PackChecks(
      target: _pack.target,
      native: _pack.native,
      romajiPatterns: _stringList(d['romaji']).isNotEmpty
          ? _stringList(d['romaji'])
          : seed.romajiPatterns,
      hallucinationBlocklist: _stringList(d['hallucinations']).isNotEmpty
          ? _stringList(d['hallucinations'])
          : seed.hallucinationBlocklist,
      // The approval words and suggestion phrases are the target language's, so
      // a pack MUST be able to change them. They were seeded into checks.json and
      // never read back, which left the classifier on the English+Japanese consts
      // for every pair.
      approvalWords: _stringList(d['approval_words']).isNotEmpty
          ? _stringList(d['approval_words']).toSet()
          : seed.approvalWords,
      suggestionPhrases: _stringList(d['suggestion_phrases']).isNotEmpty
          ? _stringList(d['suggestion_phrases'])
          : seed.suggestionPhrases,
    );
  }

  /// Parses JSON, treating anything unreadable as `{}`.
  ///
  /// Never throws: a hand-edited file with a stray comma must degrade to "this
  /// pack has no value here" and fall back, not stop the app booting. The empty
  /// result is then reported by the caller's fallback log line.
  Map<String, dynamic> _decode(String raw) {
    try {
      final d = jsonDecode(raw);
      return d is Map ? d.cast<String, dynamic>() : <String, dynamic>{};
    } catch (e) {
      DebugLog.log('LANGPACK', '${_pack.id}: JSON unreadable ($e) — using {{}}');
      return <String, dynamic>{};
    }
  }

  /// [raw] minus any blank entries, so an empty string never wins a `??`.
  static Map<String, String> _nonEmpty(Map<String, String> raw) => {
        for (final e in raw.entries)
          if (e.value.trim().isNotEmpty) e.key: e.value,
      };

  static Map<String, String> _stringMap(Object? raw) {
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if (e.key is String && e.value is String)
          e.key as String: e.value as String,
    };
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return [for (final e in raw) if (e is String) e];
  }
}
