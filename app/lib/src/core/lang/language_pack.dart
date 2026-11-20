// Aliased, not `show`-n: every one of these names is also a field on
// [LanguagePack], so an unprefixed reference inside the `engJp` initializer
// resolves to the instance field rather than the imported const.
import 'dart:convert';

import '../brain/correct_reply.dart' as correct;
import '../brain/prompts/prompts.dart' as prompts;
import '../brain/roleplay/roleplay_initiators.dart' as rp;
import '../brain/roleplay/roleplay_tools.dart' as rptools;
import '../brain/roleplay/scenario.dart' as scen;
import '../brain/roleplay/tool_prompts.dart' as toolp;
import '../brain/suggest_reply.dart' as voice;
import '../brain/topic/topic.dart' as topic;
import '../stt/language_pair.dart';
import 'lookup_backend.dart';
import 'pack_checks.dart' show PackChecks;
import 'pack_store.dart' show PackMeta;

/// One file a language pack owns: its name, whether it must be written before the
/// pack is usable, and the TODO text a new pack starts from.
///
/// The stub is a per-file description of what goes there rather than one shared
/// placeholder, because the whole point of creating a pack in the app is that the
/// user should not have to guess what `roleplay.json` wants. See
/// [LanguagePack.files] for why these three things live in one list.
class PackFile {
  const PackFile(this.name, {required this.required, required this.stub});

  final String name;

  /// Whether a discovered pack must have written this before it is selectable.
  ///
  /// True for everything whose absence would make the app use another language's
  /// text. The reasoning is per-file and lives in [LanguagePack.files].
  final bool required;

  /// What this file is FOR, in words, so a user creating a pack does not have to
  /// guess. Rendered into [placeholder] behind the TODO sentinel.
  final String stub;

  /// The full placeholder text written into a newly created pack.
  String get placeholder =>
      '$todoSentinel\n'
      '\n'
      'The app falls back to the built-in English -> Japanese text for this\n'
      'file until this marker is gone, so anything written above it is\n'
      'ignored. Replace the whole file.\n'
      '\n'
      '$stub\n';

  /// The sentinel that marks a file as unwritten.
  ///
  /// A whole line, and deliberately verbose. A bare "TODO" cannot be told apart
  /// from the user's own note, and this marker's job is to stop "not written
  /// yet" reaching the model as a system prompt.
  static const String todoSentinel =
      'TODO: this file has not been written yet.';
}

/// Everything that is written in ONE language pair, gathered so that adding a
/// pair is a data change and never a code change.
///
/// The app runs a single pack at a time. The pack supplies the seed content for
/// one folder on disk; from Stage 5 onward the app reads that folder instead of
/// the Dart consts, and this class is only the seed and the fallback.
///
/// **Nothing here is language-agnostic and nothing here tries to be.** A universal
/// prompt is the wrong shape: a ja pack needs `NEVER add romaji`, a ru pack needs
/// no such rule, and the level ladder is JLPT in one pair and CEFR in another.
/// One folder of editable text per pair is the only arrangement that survives all
/// three facts.
///
/// Content is referenced from where it already lives rather than copied, so
/// Phase 21 Stage 2 changed no text at all. `test/lang/language_pack_test.dart`
/// pins the exact character counts, which is what makes "moved, not edited"
/// checkable without duplicating 15 KB of prompt into a test file.
class LanguagePack {
  const LanguagePack({
    required this.id,
    required this.title,
    required this.target,
    required this.native,
    required this.masterPrompt,
    required this.suggestPrompt,
    required this.translatePrompt,
    required this.explainPrompt,
    required this.correctPrompt,
    required this.correctPromptFallback,
    required this.topicSeedJsonl,
    required this.scenarioSeedJsonl,
    required this.activeInitiator,
    required this.roleplayIntroTemplate,
    required this.approvalWords,
    required this.roleplayPhrases,
    required this.userVoicePool,
    required this.genericFallbackPool,
    required this.warmupProbe,
    required this.levelsAsset,
    this.approvalToolPromptActive = '',
    this.createSettingToolPromptActive = '',
    this.assetsDir,
    this.lookupBackend = LookupBackend.dictionary,
  });

  /// Folder name, e.g. `eng-jp`. Doubles as the id in config.json and in logs.
  final String id;

  /// Shown in the settings picker.
  final String title;

  /// ISO 639-1 code of the language being learned.
  final String target;

  /// ISO 639-1 code of the language the user already speaks.
  final String native;

  final String masterPrompt;
  final String suggestPrompt;
  final String translatePrompt;
  final String explainPrompt;
  final String correctPrompt;

  /// Shorter corrections prompt, used when the pack's `correct.md` is unreadable.
  final String correctPromptFallback;

  /// JSONL seed for `topics.jsonl`.
  final String topicSeedJsonl;

  /// JSONL seed for `scenarios.jsonl`.
  final String scenarioSeedJsonl;

  /// Which initiator the app actually sends.
  final String activeInitiator;

  /// The approval-classifier prompt the app actually sends.
  ///
  /// Named separately from [approvalPrompts] because the map holds five QC
  /// candidates and the app sends one. The seed has to know which.
  final String approvalToolPromptActive;

  /// The scenario-extractor prompt the app actually sends.
  final String createSettingToolPromptActive;

  /// TTS-spoken line offered before a roleplay starts. `{setting}`,
  /// `{llm_role}` and `{user_role}` are substituted.
  final String roleplayIntroTemplate;

  /// Words that mean "yes" when the user is asked to approve a scenario.
  final Set<String> approvalWords;

  /// Phrases that mean the user is suggesting a scene instead of approving one.
  final List<String> roleplayPhrases;

  /// Roleplay user-voice fallbacks, rotated when the LLM suggests nothing.
  final List<String> userVoicePool;

  /// Free-mode user-voice fallbacks.
  final List<String> genericFallbackPool;

  /// A short line synthesised once at boot to warm the TTS up.
  final String warmupProbe;

  /// Where the shipped level rules live until Stage 3 moves them into the pack
  /// folder. A path, not content, so the asset stays the single source of truth
  /// until it becomes a file the user can edit.
  final String levelsAsset;

  /// Every file a pack owns, and what each one is FOR.
  ///
  /// **This is the single list.** It drives all three of the things that used to
  /// be separate hand-maintained lists, which drifted apart and let a real bug
  /// through: the files seeded into a new pack, the TODO placeholders written for
  /// it, and the set of files that make the pack "complete" and therefore
  /// selectable. When `roleplay.json` and friends were added, the seeding list
  /// grew and the other two did not, so a newly created custom pair had no
  /// placeholders for them AND was reported complete without them — meaning the
  /// app silently ran its roleplay, its tool prompts, its chips and its approval
  /// words in English, on a pack the user had just created for their language.
  ///
  /// That is the exact failure this phase exists to prevent, and it arrived
  /// through the maintenance of the lists rather than through the design.
  ///
  /// ## Why each file is required
  ///
  /// `required` is not "it would be nice". For every one of these, a missing file
  /// means the app SILENTLY uses another language's text:
  ///
  ///  * the four prompts — no system prompt at all is not a state worth allowing
  ///  * `roleplay.json` — the intro the user reads and the initiator the model
  ///    gets, i.e. the language the roleplay starts in
  ///  * `tool-prompts.json` — the two hidden calls that decide whether the user
  ///    approved a scenario
  ///  * `user-voice.json` — the fallback chips, written as target-language lines
  ///  * `checks.json` — the approval words, which ARE the target language. A pack
  ///    without them classifies "да" as a bare topic pick, so EVERY approval
  ///    takes the suggest path and no roleplay ever starts
  ///  * `topics.jsonl` / `scenarios.jsonl` — these SELF-SEED from the shipped
  ///    Japanese consts when absent, so a missing one quietly fills a Russian
  ///    pack with 45 Japanese topics
  ///
  /// `levels.json` is the only optional one: without it no level text is
  /// injected, which costs one sentence of context rather than the wrong language.
  static const List<PackFile> files = [
    PackFile(
      'master.md',
      required: true,
      stub:
          'The system prompt: who the character is, the reply format, and '
          'every rule about the language. This file matters more than all the '
          'others put together -- without it the model is nobody in '
          'particular, and no reply will have a shape.',
    ),
    PackFile(
      'suggest.md',
      required: true,
      stub:
          'Used only for the suggested-replies chips. Never sent in a normal '
          'reply, so it matters much less than master.md.',
    ),
    PackFile(
      'translate.md',
      required: true,
      stub:
          'Used only for the translate button on a bubble. May contain '
          '{msg}, which is replaced by the message being translated.',
    ),
    PackFile(
      'explain.md',
      required: true,
      stub:
          'The "Explain" tool behind the minimizable bubble. Breaks the '
          'TARGET-language words of the current reply into one line each, in '
          'the native language, then Key points. Never translates the whole '
          'sentence. May contain {msg}.',
    ),
    PackFile(
      'correct.md',
      required: true,
      stub:
          'The proofreader behind the correction tick. Explains EVERY '
          'mistake, adds no transliteration, and never "corrects" punctuation. '
          'May contain {msg}.',
    ),
    PackFile(
      'roleplay.json',
      required: true,
      stub:
          'JSON with two keys.\n'
          '  "intro"     — the line the USER READS when roleplay starts. '
          'Placeholders {setting}, {llm_role}, {user_role}.\n'
          '  "initiator" — the message the MODEL receives as the first real '
          'turn. Placeholders {setting}, {llm_role}, {user_role}, '
          '{setting_description}. This is what decides which language the '
          'roleplay starts in.',
    ),
    PackFile(
      'tool-prompts.json',
      required: true,
      stub:
          'JSON with two keys, both hidden tool calls the user never sees.\n'
          '  "approval"       — decides whether the user approved the proposed '
          'scenario or proposed their own. Reply with one word.\n'
          '  "create_setting" — extracts the scenario from what the user said, '
          'as a JSON object with setting, llm_role, user_role and '
          'setting_description.\n'
          'Either key may use {setting}, {llm_role}, {user_role} and {message}.',
    ),
    PackFile(
      'user-voice.json',
      required: true,
      stub:
          'JSON with two keys, both arrays of short lines the USER would '
          'say.\n'
          '  "roleplay" — chips offered during a roleplay.\n'
          '  "free"     — chips offered in ordinary conversation.\n'
          'Write them in the language you are learning.',
    ),
    PackFile(
      'checks.json',
      required: true,
      stub:
          'JSON with four keys.\n'
          '  "approval_words"      — single words that mean "yes" when asked to '
          'approve a scenario. MUST include the ones your learners say, or '
          'every approval is read as a new topic and no roleplay ever starts.\n'
          '  "suggestion_phrases"  — phrases meaning "I have a different idea", '
          'written punctuation-free ("let s do a" matches "let us do a").\n'
          '  "romaji"              — transcripts that are your language spoken '
          'in Latin letters.\n'
          '  "hallucinations"      — phrases your speech recogniser emits from '
          'silence.',
    ),
    PackFile(
      'topics.jsonl',
      required: true,
      stub:
          'One JSON topic per line, for the random-topic button. The line is '
          'shown to the user as if the character said it, so it must be in your '
          'language. Each line needs "topic", "question" and the target-language '
          'text.\n\n'
          'If this file is missing the app fills it with the built-in Japanese '
          'topics instead, silently.',
    ),
    PackFile(
      'scenarios.jsonl',
      required: true,
      stub:
          'One JSON scenario per line, for roleplay setups. Each needs '
          '"setting", "llm_role", "user_role" and "setting_description", in your '
          'language.\n\n'
          'If this file is missing the app fills it with the built-in Japanese '
          'scenarios instead, silently.',
    ),
    PackFile(
      'levels.json',
      required: false,
      stub:
          'JSON: {"levels":[{"level":1,"name":"...","text":"..."}, ...]}. '
          'The text is injected wherever {level} appears in master.md.\n'
          'This is the ONE optional file: leaving it out costs one sentence of '
          'context, not the wrong language.',
    ),
  ];

  /// The files this pack seeds, in the order they are written.
  ///
  /// Derived from [files] rather than listed separately, for the reason in that
  /// list's own documentation.
  static List<String> get fileOrder => [for (final f in files) f.name];

  /// The files a pack must have written before it may be selected.
  static List<String> get requiredFiles => [
    for (final f in files)
      if (f.required) f.name,
  ];

  /// The per-file bookkeeping file, never itself seeded with content.
  static const String metaFile = 'meta.json';

  /// Subdirectories of `references/` left behind by an abandoned earlier attempt
  /// at a per-language-pack layout, deleted at boot when EMPTY.
  ///
  /// Named here, next to the pack's own file list, because the reason they are
  /// safe is the same reason they exist: they were the previous idea for what a
  /// pack folder is. Everything a pack owns now lives in one directory, and these
  /// four sit beside it looking like packs that are somehow broken —
  /// `scenarios/` next to `scenarios.jsonl` is the worst offender.
  ///
  /// They have zero code references. `prompts/curriculum.dart` and
  /// `prompts/modes.dart` are stubs (`const String _level0 = ''`) whose functions
  /// nothing calls, and `scenarios/` is superseded by `scenarios.jsonl`, which is
  /// read. Their files are from that earlier attempt and are not live data.
  ///
  /// **Deleted only when empty, and that guard is not paranoia.** They were
  /// recorded as empty during planning and turned out to hold 13 files of real
  /// content, ~9 KB. A deletion that trusted the plan would have destroyed it.
  /// A user who wants them gone can empty them and relaunch, or delete them.
  static const List<String> kVestigialReferenceDirs = [
    'curriculum',
    'modes',
    'scenarios',
    'skills',
  ];

  /// The shipped text for a prompt [role], for a per-file fallback.
  ///
  /// Lives here rather than in `pack_resolver.dart` because [PackContent] needs
  /// it too, and the lang layer should not depend on the resolver to know what
  /// its own pack ships.
  String shippedPrompt(String role) => switch (role) {
    'master' => masterPrompt,
    'suggest' => suggestPrompt,
    'translate' => translatePrompt,
    'explain' => explainPrompt,
    'correct' => correctPrompt,
    _ => '',
  };

  // ---- Seed JSON for the five files added after stages 1-7 ----
  //
  // Stages 1-7 routed the four prompts and the levels through files and left
  // the roleplay machinery as Dart constants. That is the same class of bug the
  // whole phase exists to prevent, in the one place it was most likely to hide:
  // a pack whose master prompt says "reply in Russian" while its approval
  // classifier still asks whether the user wants the Japanese café barista.
  //
  // These are built from the SAME constants the app used before, so the seed is
  // byte-identical to the previous behaviour, and the tests pin the rendered
  // JSON against those constants.

  /// Seed for `roleplay.json`.
  ///
  /// TWO strings, because two are used: [roleplayIntroTemplate] is what the user
  /// READS when roleplay starts, and [activeInitiator] is what the MODEL receives
  /// as the first real turn. They were the same decision once, and split because
  /// they are edited by different people: one is a line of UI text, the other is
  /// a prompt that decides which language the session starts in.
  ///
  /// The 13 other initiator candidates and the 4 other approval / 3 other
  /// extractor candidates are NOT here. They are QC measurement history, they
  /// live in `roleplay_initiators.dart` and `tool_prompts.dart` for the harnesses
  /// that chose the winners, and putting them in a file the user edits invites
  /// editing the one that is never sent.
  String? get roleplayJson {
    if (isDiscovered) return null;
    final json = const JsonEncoder.withIndent(
      '  ',
    ).convert({'intro': roleplayIntroTemplate, 'initiator': activeInitiator});
    return json.isEmpty ? null : json;
  }

  /// Seed for `tool-prompts.json`.
  ///
  /// The two HIDDEN calls, under their role names: `approval` decides whether the
  /// user approved the proposed scenario or proposed their own, and
  /// `create_setting` extracts the scenario from what they said. Both are the
  /// measured winners, and the unused QC candidates stay in `tool_prompts.dart`
  /// rather than in a file the user edits.
  ///
  /// Omitting a key is meaningful: the loader then falls back to the shipped
  /// prompt, so a pack with only one of the two is usable rather than broken.
  String? get toolPromptsJson {
    final map = <String, String>{};
    if (approvalToolPromptActive.isNotEmpty) {
      map['approval'] = approvalToolPromptActive;
    }
    if (createSettingToolPromptActive.isNotEmpty) {
      map['create_setting'] = createSettingToolPromptActive;
    }
    if (isDiscovered) return null;
    return map.isEmpty ? null : const JsonEncoder.withIndent('  ').convert(map);
  }

  /// Seed for `user-voice.json`.
  String? get userVoiceJson {
    if (isDiscovered) return null;
    return const JsonEncoder.withIndent('  ')
        .convert({'roleplay': userVoicePool, 'free': genericFallbackPool});
  }

  /// Seed for `checks.json`.
  String? get checksJson {
    if (isDiscovered) return null;
    return const JsonEncoder.withIndent('  ').convert({
      'romaji': PackChecks.defaultRomajiPatterns,
      'hallucinations': PackChecks.defaultHallucinationBlocklist,
      'approval_words': approvalWords.toList()..sort(),
      'suggestion_phrases': roleplayPhrases,
    });
  }

  /// The seed content for [fileName], or null when this pack has none in Dart.
  ///
  /// Null for an ASSET-backed pack too: its text lives in bundled files, which
  /// are read asynchronously and so cannot be const. The caller passes a
  /// `seedFromBundle` for those. Returning the (empty) field instead would make
  /// `ensure` write empty files over a pack's real content.
  String? seedFor(String fileName) {
    // An ASSET-backed pack has no seed here AT ALL, and saying so per-file is
    // wrong in a way that bit immediately: `checks.json` and `roleplay.json` are
    // built from several Dart fields, so an asset pack produced a non-empty JSON
    // of empty values — 933 bytes of `{"approval_words": [], ...}` — and
    // `ensure` wrote THAT over the real content, because it only consults the
    // bundle when this returns null.
    //
    // The symptom was a folder holding the right four Markdown files and four
    // JSON files full of nothing, which then fell back to the English pack for
    // every one. A short-circuit here is the whole fix, and it is why the check
    // is on the pack rather than on each field.
    if (assetsDir != null) return null;
    if (isDiscovered) return null;
    final seed = switch (fileName) {
      'master.md' => masterPrompt,
      'suggest.md' => suggestPrompt,
      'translate.md' => translatePrompt,
      'explain.md' => explainPrompt,
      'correct.md' => correctPrompt,
      'topics.jsonl' => topicSeedJsonl,
      'scenarios.jsonl' => scenarioSeedJsonl,
      'roleplay.json' => roleplayJson,
      'tool-prompts.json' => toolPromptsJson,
      'user-voice.json' => userVoiceJson,
      'checks.json' => checksJson,
      _ => null,
    };
    return (seed == null || seed.isEmpty) ? null : seed;
  }

  /// The four prompt texts, keyed by the file they seed. These are the only
  /// files that participate in the prompt hash.
  Map<String, String> get promptFiles => {
    'master.md': masterPrompt,
    'suggest.md': suggestPrompt,
    'translate.md': translatePrompt,
    'explain.md': explainPrompt,
    'correct.md': correctPrompt,
  };

  /// The file each prompt is loaded from, keyed by prompt name. The brain and
  /// the UI refer to prompts by role, never by file.
  static const Map<String, String> promptFileOf = {
    'master': 'master.md',
    'suggest': 'suggest.md',
    'translate': 'translate.md',
    'explain': 'explain.md',
    'correct': 'correct.md',
  };

  /// The pair the app ships with. The only one until a second pack exists.
  static const LanguagePack engJp = LanguagePack(
    id: 'eng-jp',
    title: 'English → Japanese',
    target: 'ja',
    native: 'en',
    masterPrompt: prompts.masterPrompt,
    suggestPrompt: prompts.suggestPrompt,
    translatePrompt: prompts.translatePrompt,
    explainPrompt: prompts.explainPrompt,
    correctPrompt: prompts.correctPrompt,
    correctPromptFallback: correct.correctPromptFallback,
    topicSeedJsonl: topic.topicSeedJsonl,
    scenarioSeedJsonl: scen.scenarioSeedJsonl,
    activeInitiator: rp.activeInitiatorTemplate,
    roleplayIntroTemplate:
        "Let's role-play in a {setting}. I'm the {llm_role}, you're the "
        '{user_role}. Does that work, or would you rather choose a different '
        'setting?',
    approvalToolPromptActive: toolp.approvalToolPrompt,
    createSettingToolPromptActive: toolp.createSettingToolPrompt,
    approvalWords: rptools.roleplayApprovalWords,
    roleplayPhrases: rptools.roleplayPhrases,
    userVoicePool: voice.userVoicePool,
    genericFallbackPool: voice.genericFallbackPool,
    warmupProbe: '今日は。',
    levelsAsset: 'assets/levels.json',
  );

  /// Russian native, learning English.
  ///
  /// The second shipped pair, and the one that proves the design. It is
  /// structurally unlike `eng-jp` in every way that mattered: the native language
  /// is Cyrillic and the TARGET is Latin, so the "never write the target language
  /// in the native script" rule inverts; the level ladder is CEFR (A1–C1) rather
  /// than JLPT; the app-side gates that meant "Japanese characters present" now
  /// have to mean "Latin characters present"; and the approval words are
  /// RUSSIAN, because a Russian learner approves a scenario by saying "да".
  ///
  /// Its content ships as bundled files under `assets/packs/ru-en/` rather than
  /// Dart consts — see [assetsDir] for why there is exactly one copy.
  static const LanguagePack ruEn = LanguagePack(
    id: 'ru-en',
    title: 'Русский → English',
    target: 'en',
    native: 'ru',
    masterPrompt: '',
    suggestPrompt: '',
    translatePrompt: '',
    explainPrompt: '',
    correctPrompt: '',
    correctPromptFallback: '',
    topicSeedJsonl: '',
    scenarioSeedJsonl: '',
    activeInitiator: '',
    roleplayIntroTemplate: '',
    approvalToolPromptActive: '',
    createSettingToolPromptActive: '',
    approvalWords: const {},
    roleplayPhrases: const [],
    userVoicePool: const [],
    genericFallbackPool: const [],
    // A short English line, so the first synthesis exercises the TARGET script
    // rather than warming the voice up in Russian.
    warmupProbe: 'Hello.',
    levelsAsset: 'assets/packs/ru-en/levels.json',
    assetsDir: 'assets/packs/ru-en',
  );

  /// English native, learning German.
  ///
  /// The third shipped pair. Unlike `ru-en`, both languages use the Latin
  /// script, so the app-side gates that look for "target characters present"
  /// match Latin letters for both sides — the pack's own prompts carry the
  /// language distinction instead. Content ships as bundled files under
  /// `assets/packs/en-de/`.
  static const LanguagePack enDe = LanguagePack(
    id: 'en-de',
    title: 'English → Deutsch',
    target: 'de',
    native: 'en',
    masterPrompt: '',
    suggestPrompt: '',
    translatePrompt: '',
    explainPrompt: '',
    correctPrompt: '',
    correctPromptFallback: '',
    topicSeedJsonl: '',
    scenarioSeedJsonl: '',
    activeInitiator: '',
    roleplayIntroTemplate: '',
    approvalToolPromptActive: '',
    createSettingToolPromptActive: '',
    approvalWords: const {},
    roleplayPhrases: const [],
    userVoicePool: const [],
    genericFallbackPool: const [],
    // A short German line, so the first synthesis exercises the TARGET script.
    warmupProbe: 'Guten Tag.',
    levelsAsset: 'assets/packs/en-de/levels.json',
    assetsDir: 'assets/packs/en-de',
    // No dictionary ships: taps use the cached translation API fallback.
    lookupBackend: LookupBackend.google,
  );

  /// Hashes of every OTHER shipped pack's seed files.
  ///
  /// Passed to the sync so a file that is byte-identical to another pack's
  /// shipped text is recognised as that pack's seed that landed in the wrong
  /// folder, rather than as a user edit. See [PackMeta.decide] for why the
  /// distinction is not academic: the app itself wrote a Japanese topics file
  /// into a Russian pack, and the userOwned rule then protected it forever.
  ///
  /// Only DARTH-side seeds can be hashed, so this covers `eng-jp` and is empty
  /// for an asset-backed pack. That is enough for the case that occurred, and a
  /// bundle seed is never written by the sync path anyway.
  static Set<String> seedHashesExcept(String packId) {
    final out = <String>{};
    for (final p in all) {
      if (p.id == packId) continue;
      for (final f in LanguagePack.files) {
        final seed = p.seedFor(f.name);
        if (seed != null) out.add(PackMeta.hashOf(seed));
      }
    }
    return out;
  }

  /// A pack discovered on disk, with no Dart-side content of its own.
  ///
  /// A folder the user (or a community pack) created has no shipped consts, so
  /// every field is empty. Two consequences, both deliberate:
  ///
  ///  * [seedFor] returns null for everything, so [PackStore.ensure] writes
  ///    NOTHING into a discovered folder. Seeding it from an empty string would
  ///    replace a user's prompts with blanks -- the one outcome worse than not
  ///    supporting custom packs at all.
  ///  * There is no fallback text either, so a missing file yields an EMPTY
  ///    prompt rather than Japanese. That is why the picker refuses to select
  ///    an incomplete pack: the emptiness is a visible "this pack is not
  ///    finished" state, not a silent wrong-language reply.
  factory LanguagePack.discovered({
    required String target,
    required String native,
  }) => LanguagePack(
    // Native first, then target — see LanguagePair.id. This was
    // '$target-$native', which reversed every custom pair the app ever made:
    // "I speak English, I want to learn Russian" produced 'ru-en', an existing
    // pack for the OPPOSITE direction, so nothing was created and the user was
    // told it had been.
    id: '$native-$target',
    title: '${LanguagePair.nameOf(native)} → ${LanguagePair.nameOf(target)}',
    target: target,
    native: native,
    masterPrompt: '',
    suggestPrompt: '',
    translatePrompt: '',
    explainPrompt: '',
    correctPrompt: '',
    correctPromptFallback: '',
    topicSeedJsonl: '',
    scenarioSeedJsonl: '',
    activeInitiator: '',
    roleplayIntroTemplate: '',
    approvalWords: const {},
    roleplayPhrases: const [],
    userVoicePool: const [],
    genericFallbackPool: const [],
    warmupProbe: '',
    levelsAsset: '',
    // A custom pair has no bundled dictionary; make its taps useful via the
    // translation API instead of leaving lookup permanently inert.
    lookupBackend: LookupBackend.google,
  );

  /// Every pack the app knows how to seed. A second shipped pair is added here
  /// and nowhere else.
  ///
  /// The order is the order the picker shows: the original first, then each
  /// additional pair in the order it was added. The picker labels rows by their
  /// two language names, so this list is never the thing a user reads.
  /// Russian native, learning Japanese. Combines ru-en's Russian-facing text
  /// with eng-jp's Japanese target rules. No Yomitan dictionary ships: taps use
  /// the translation API, with the shared Jitendex lexicon supplying boundaries.
  static const LanguagePack ruJp = LanguagePack(
    id: 'ru-jp',
    title: 'Русский → 日本語',
    target: 'ja',
    native: 'ru',
    masterPrompt: '',
    suggestPrompt: '',
    translatePrompt: '',
    explainPrompt: '',
    correctPrompt: '',
    correctPromptFallback: '',
    topicSeedJsonl: '',
    scenarioSeedJsonl: '',
    activeInitiator: '',
    roleplayIntroTemplate: '',
    approvalToolPromptActive: '',
    createSettingToolPromptActive: '',
    approvalWords: const {},
    roleplayPhrases: const [],
    userVoicePool: const [],
    genericFallbackPool: const [],
    // A short Japanese line, so the first synthesis exercises the target script.
    warmupProbe: 'こんにちは。',
    levelsAsset: 'assets/packs/ru-jp/levels.json',
    assetsDir: 'assets/packs/ru-jp',
    lookupBackend: LookupBackend.google,
  );

  /// English native, learning Spanish. No dictionary ships: taps use the
  /// cached translation API. Same Latin script as English, so the pack's own
  /// prompts and the correction hints carry the language distinction.
  static const LanguagePack enEs = LanguagePack(
    id: 'en-es',
    title: 'English → Español',
    target: 'es',
    native: 'en',
    masterPrompt: '',
    suggestPrompt: '',
    translatePrompt: '',
    explainPrompt: '',
    correctPrompt: '',
    correctPromptFallback: '',
    topicSeedJsonl: '',
    scenarioSeedJsonl: '',
    activeInitiator: '',
    roleplayIntroTemplate: '',
    approvalToolPromptActive: '',
    createSettingToolPromptActive: '',
    approvalWords: const {},
    roleplayPhrases: const [],
    userVoicePool: const [],
    genericFallbackPool: const [],
    warmupProbe: 'Hola, ¿cómo estás?',
    levelsAsset: 'assets/packs/en-es/levels.json',
    assetsDir: 'assets/packs/en-es',
    lookupBackend: LookupBackend.google,
  );

  /// English native, learning French. API lookup, no dictionary.
  static const LanguagePack enFr = LanguagePack(
    id: 'en-fr',
    title: 'English → Français',
    target: 'fr',
    native: 'en',
    masterPrompt: '',
    suggestPrompt: '',
    translatePrompt: '',
    explainPrompt: '',
    correctPrompt: '',
    correctPromptFallback: '',
    topicSeedJsonl: '',
    scenarioSeedJsonl: '',
    activeInitiator: '',
    roleplayIntroTemplate: '',
    approvalToolPromptActive: '',
    createSettingToolPromptActive: '',
    approvalWords: const {},
    roleplayPhrases: const [],
    userVoicePool: const [],
    genericFallbackPool: const [],
    warmupProbe: 'Bonjour, comment ça va ?',
    levelsAsset: 'assets/packs/en-fr/levels.json',
    assetsDir: 'assets/packs/en-fr',
    lookupBackend: LookupBackend.google,
  );

  /// English native, learning Korean. API lookup, no dictionary. Hangul is a
  /// unique target script, so no same-script correction hints are needed.
  static const LanguagePack enKo = LanguagePack(
    id: 'en-ko',
    title: 'English → 한국어',
    target: 'ko',
    native: 'en',
    masterPrompt: '',
    suggestPrompt: '',
    translatePrompt: '',
    explainPrompt: '',
    correctPrompt: '',
    correctPromptFallback: '',
    topicSeedJsonl: '',
    scenarioSeedJsonl: '',
    activeInitiator: '',
    roleplayIntroTemplate: '',
    approvalToolPromptActive: '',
    createSettingToolPromptActive: '',
    approvalWords: const {},
    roleplayPhrases: const [],
    userVoicePool: const [],
    genericFallbackPool: const [],
    warmupProbe: '안녕하세요.',
    levelsAsset: 'assets/packs/en-ko/levels.json',
    assetsDir: 'assets/packs/en-ko',
    lookupBackend: LookupBackend.google,
  );

  /// English native, learning Italian. API lookup, no dictionary.
  static const LanguagePack enIt = LanguagePack(
    id: 'en-it',
    title: 'English → Italiano',
    target: 'it',
    native: 'en',
    masterPrompt: '',
    suggestPrompt: '',
    translatePrompt: '',
    explainPrompt: '',
    correctPrompt: '',
    correctPromptFallback: '',
    topicSeedJsonl: '',
    scenarioSeedJsonl: '',
    activeInitiator: '',
    roleplayIntroTemplate: '',
    approvalToolPromptActive: '',
    createSettingToolPromptActive: '',
    approvalWords: const {},
    roleplayPhrases: const [],
    userVoicePool: const [],
    genericFallbackPool: const [],
    warmupProbe: 'Ciao, come stai?',
    levelsAsset: 'assets/packs/en-it/levels.json',
    assetsDir: 'assets/packs/en-it',
    lookupBackend: LookupBackend.google,
  );

  /// English native, learning Brazilian Portuguese. API lookup, no dictionary.
  static const LanguagePack enPt = LanguagePack(
    id: 'en-pt',
    title: 'English → Português',
    target: 'pt',
    native: 'en',
    masterPrompt: '',
    suggestPrompt: '',
    translatePrompt: '',
    explainPrompt: '',
    correctPrompt: '',
    correctPromptFallback: '',
    topicSeedJsonl: '',
    scenarioSeedJsonl: '',
    activeInitiator: '',
    roleplayIntroTemplate: '',
    approvalToolPromptActive: '',
    createSettingToolPromptActive: '',
    approvalWords: const {},
    roleplayPhrases: const [],
    userVoicePool: const [],
    genericFallbackPool: const [],
    warmupProbe: 'Olá, como vai?',
    levelsAsset: 'assets/packs/en-pt/levels.json',
    assetsDir: 'assets/packs/en-pt',
    lookupBackend: LookupBackend.google,
  );

  static const List<LanguagePack> all = [
    engJp, ruEn, enDe, ruJp, enEs, enFr, enKo, enIt, enPt,
  ];

  /// The pack used when the selected one is unknown or has no folder.
  static const LanguagePack fallback = engJp;

  /// True for a pack that came from a folder rather than from a Dart const.
  ///
  /// A shipped pack always has content -- in Dart consts OR in bundled files.
  /// Deriving this from the prompts alone would call an asset-backed shipped pack
  /// "discovered", and the consequences are severe: its prompts would fall back
  /// to the English pack, and `PackStore.ensure` would seed nothing into its
  /// folder. Hence the [assetsDir] check.
  bool get isDiscovered =>
      assetsDir == null && masterPrompt.isEmpty && suggestPrompt.isEmpty;

  /// Where this pack's content ships as bundled FILES, or null when it is Dart
  /// consts.
  ///
  /// **One copy of the text, not two.** `eng-jp` keeps its content in Dart consts
  /// because that is where it has always lived and dozens of tests pin exact
  /// character counts against it. `ru-en` is newly written prose, and putting it
  /// in a Dart const as well as in `assets/packs/ru-en/` would guarantee the two
  /// drift — and the folder copy is the one the user edits, so the Dart copy
  /// would only ever be a stale fallback.
  ///
  /// A pack is seeded from the bundle, written into the user's pack folder, and
  /// read from there from then on. After the first launch the asset is irrelevant,
  /// exactly as it already is for `eng-jp`.
  final String? assetsDir;

  /// The language code the translation API expects: `target|native`.
  ///
  /// The learner taps TARGET-language text and wants it in their NATIVE
  /// language, so `en-de` (English speaker learning German) asks the API for
  /// `de|en`. Keeping the order here prevents a reversal bug.
  String get translationLangPair => '$target|$native';

  /// How this pair resolves a tapped word.
  ///
  /// Defaults to the local dictionary so every pre-existing pair is unchanged.
  /// Pairs that ship no dictionary -- and custom pairs -- use the cached
  /// translation API instead.
  final LookupBackend lookupBackend;

  /// True when this pack is one the app ships.
  ///
  /// A shipped pack has Dart-side content, a bundled levels asset, and legacy
  /// top-level files worth migrating. A discovered one has none of the three,
  /// and being handed any of them is a bug: the Japanese level rules injected
  /// into a Russian session fail invisibly.
  bool get shipped => !isDiscovered;

  /// Looks up a pack by [id], or null when there is no such pack.
  static LanguagePack? byId(String id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// The shipped pack for a target/native pair, or null when none ships it.
  ///
  /// This exists because a pack id and a `LanguagePair.id` are written
  /// differently on purpose — `eng-jp` is "English → Japanese", abbreviated the
  /// way a person says it, while `LanguagePair.id` is `target-native` and is
  /// what lands in `config.json`. Both describe the same pair, and the app read
  /// one where the other was written.
  ///
  /// The symptom was found by booting the real app, not by a test: `config.json`
  /// has never had a pair in it, so the default `ja-en` was resolved as a
  /// DISCOVERED pack, the app dutifully created an empty `references/ja-en/`,
  /// and fell back for all four prompts. It worked, and it was wrong: the pack
  /// the user is on is not the pack the app is loading.
  static LanguagePack? shippedFor(String target, String native) {
    for (final p in all) {
      if (p.target == target && p.native == native) return p;
    }
    return null;
  }
}
