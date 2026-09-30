// Aliased, not `show`-n: every one of these names is also a field on
// [LanguagePack], so an unprefixed reference inside the `engJp` initializer
// resolves to the instance field rather than the imported const.
import 'dart:convert';

import '../brain/compaction/scene_reviewer.dart' as scene;
import '../brain/correct_reply.dart' as correct;
import '../brain/prompts/prompts.dart' as prompts;
import '../brain/roleplay/roleplay_initiators.dart' as rp;
import '../brain/roleplay/roleplay_tools.dart' as rptools;
import '../brain/roleplay/scenario.dart' as scen;
import '../brain/roleplay/tool_prompts.dart' as toolp;
import '../brain/suggest_reply.dart' as voice;
import '../brain/topic/topic.dart' as topic;
import '../stt/language_pair.dart';
import 'pack_checks.dart' show PackChecks;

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
    required this.correctPrompt,
    required this.correctPromptFallback,
    required this.topicSeedJsonl,
    required this.scenarioSeedJsonl,
    required this.roleplayInitiators,
    required this.activeInitiator,
    required this.roleplayIntroTemplate,
    required this.approvalPrompts,
    required this.createSettingPrompts,
    required this.approvalWords,
    required this.roleplayPhrases,
    required this.userVoicePool,
    required this.genericFallbackPool,
    required this.sceneReviewTemplate,
    required this.warmupProbe,
    required this.levelsAsset,
    this.approvalToolPromptActive = '',
    this.createSettingToolPromptActive = '',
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
  final String correctPrompt;

  /// Shorter corrections prompt, used when the pack's `correct.md` is unreadable.
  final String correctPromptFallback;

  /// JSONL seed for `topics.jsonl`.
  final String topicSeedJsonl;

  /// JSONL seed for `scenarios.jsonl`.
  final String scenarioSeedJsonl;

  /// The roleplay initiator templates, keyed `A`..`M`.
  final Map<String, String> roleplayInitiators;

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

  /// The "did the user approve this scenario?" prompt variants.
  final Map<String, String> approvalPrompts;

  /// The "the user proposed a scenario, extract it" prompt variants.
  final Map<String, String> createSettingPrompts;

  /// Words that mean "yes" when the user is asked to approve a scenario.
  final Set<String> approvalWords;

  /// Phrases that mean the user is suggesting a scene instead of approving one.
  final List<String> roleplayPhrases;

  /// Roleplay user-voice fallbacks, rotated when the LLM suggests nothing.
  final List<String> userVoicePool;

  /// Free-mode user-voice fallbacks.
  final List<String> genericFallbackPool;

  /// The end-of-scene reviewer prompt.
  final String sceneReviewTemplate;

  /// A short line synthesised once at boot to warm the TTS up.
  final String warmupProbe;

  /// Where the shipped level rules live until Stage 3 moves them into the pack
  /// folder. A path, not content, so the asset stays the single source of truth
  /// until it becomes a file the user can edit.
  final String levelsAsset;

  /// The files this pack seeds, in the order they are written.
  ///
  /// Grows as stages add consumers. A file is only listed once something READS
  /// it — seeding a file nothing reads just leaves a confusing artefact in the
  /// folder that looks like a setting and is not.
  static const List<String> fileOrder = [
    'master.md',
    'suggest.md',
    'translate.md',
    'correct.md',
    'levels.json',
    'topics.jsonl',
    'scenarios.jsonl',
    // The five added after stages 1-7. Stages 1-7 routed the prompts and left
    // the roleplay machinery as Dart constants, which is the bug this phase
    // exists to prevent appearing in the one place it hides best: a pack whose
    // master prompt says "reply in Russian" while its approval classifier still
    // asks whether the user wants the Japanese cafe barista.
    'roleplay.json',
    'tool-prompts.json',
    'user-voice.json',
    'checks.json',
    'scene-review.md',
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
  /// Three texts in one file because they are one feature: [roleplayIntro] is
  /// what the user READS, [activeInitiator] is what the MODEL receives, and the
  /// initiator map is the 14 QC candidates with one marked active. The 13
  /// inactive ones are kept so a user can compare them, which is what the QC
  /// harness did and why they existed at all.
  String get roleplayJson {
    final initiators = <String, String>{};
    roleplayInitiators.forEach((k, v) => initiators[k] = v);
    return const JsonEncoder.withIndent('  ').convert({
      'intro': roleplayIntroTemplate,
      'active': _activeKey,
      'initiators': initiators,
    });
  }

  /// Which initiator key [activeInitiator] is. Derived rather than declared, so
  /// the file can never disagree with the const about which one ships active.
  String get _activeKey {
    for (final e in roleplayInitiators.entries) {
      if (identical(e.value, activeInitiator)) return e.key;
    }
    return roleplayInitiators.keys.isEmpty ? '' : roleplayInitiators.keys.first;
  }

  /// Seed for `tool-prompts.json`.
  ///
  /// `approval` and `create_setting` are the ACTIVE variants, stored under
  /// their role name so the loader does not hardcode "B" — that letter is a
  /// QC-era artefact and nothing else. The lettered variants follow so a user can
  /// A/B them without a rebuild, which is how the originals were chosen.
  String get toolPromptsJson {
    final map = <String, String>{};
    approvalPrompts.forEach((k, v) => map['approval_$k'] = v);
    createSettingPrompts.forEach((k, v) => map['setting_$k'] = v);
    // A DISCOVERED pack has empty maps, and `.values.first` on an empty iterable
    // throws. That is not hypothetical: it crashed boot for every custom pair
    // before this guard, because a new pack's folder is seeded before it has any
    // content. The role keys are simply omitted, and the loader's own fallback
    // handles their absence.
    if (approvalPrompts.isNotEmpty) {
      map['approval'] = approvalPrompts.values.firstWhere(
        (v) => identical(v, approvalToolPromptActive),
        orElse: () => approvalPrompts['B'] ?? approvalPrompts.values.first,
      );
    }
    if (createSettingPrompts.isNotEmpty) {
      map['create_setting'] = createSettingPrompts.values.firstWhere(
        (v) => identical(v, createSettingToolPromptActive),
        orElse: () =>
            createSettingPrompts['B'] ?? createSettingPrompts.values.first,
      );
    }
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// Seed for `user-voice.json`.
  String get userVoiceJson => const JsonEncoder.withIndent('  ').convert({
        'roleplay': userVoicePool,
        'free': genericFallbackPool,
      });

  /// Seed for `checks.json`.
  String get checksJson => const JsonEncoder.withIndent('  ').convert({
        'romaji': PackChecks.defaultRomajiPatterns,
        'hallucinations': PackChecks.defaultHallucinationBlocklist,
        'approval_words': approvalWords.toList()..sort(),
        'suggestion_phrases': roleplayPhrases,
      });

  /// Seed for `scene-review.md`.
  String get sceneReviewMarkdown => sceneReviewTemplate;

  /// The seed content for [fileName], or null when this pack has none.
  ///
  /// `levels.json` is null here because it is still a bundled asset; Stage 3
  /// moved the READ to this folder, and the asset is the seed for a fresh
  /// install.
  String? seedFor(String fileName) {
    // A discovered pack has no shipped text. Returning an empty string here
    // would make PackStore.ensure WRITE empty files over a user's prompts,
    // which is the one outcome worse than not supporting custom packs.
    if (isDiscovered) return null;
    switch (fileName) {
      case 'master.md':
        return masterPrompt;
      case 'suggest.md':
        return suggestPrompt;
      case 'translate.md':
        return translatePrompt;
      case 'correct.md':
        return correctPrompt;
      case 'topics.jsonl':
        return topicSeedJsonl;
      case 'scenarios.jsonl':
        return scenarioSeedJsonl;
      case 'roleplay.json':
        return roleplayJson;
      case 'tool-prompts.json':
        return toolPromptsJson;
      case 'user-voice.json':
        return userVoiceJson;
      case 'checks.json':
        return checksJson;
      case 'scene-review.md':
        return sceneReviewMarkdown;
    }
    return null;
  }

  /// The four prompt texts, keyed by the file they seed. These are the only
  /// files that participate in the prompt hash.
  Map<String, String> get promptFiles => {
        'master.md': masterPrompt,
        'suggest.md': suggestPrompt,
        'translate.md': translatePrompt,
        'correct.md': correctPrompt,
      };

  /// The file each prompt is loaded from, keyed by prompt name. The brain and
  /// the UI refer to prompts by role, never by file.
  static const Map<String, String> promptFileOf = {
    'master': 'master.md',
    'suggest': 'suggest.md',
    'translate': 'translate.md',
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
    correctPrompt: prompts.correctPrompt,
    correctPromptFallback: correct.correctPromptFallback,
    topicSeedJsonl: topic.topicSeedJsonl,
    scenarioSeedJsonl: scen.scenarioSeedJsonl,
    roleplayInitiators: rp.rpInitiatorVariants2,
    activeInitiator: rp.activeInitiatorTemplate,
    roleplayIntroTemplate:
        "Let's role-play in a {setting}. I'm the {llm_role}, you're the "
        '{user_role}. Does that work, or would you rather choose a different '
        'setting?',
    approvalPrompts: toolp.approvalPromptVariants,
    createSettingPrompts: toolp.createSettingPromptVariants,
    approvalToolPromptActive: toolp.approvalToolPrompt,
    createSettingToolPromptActive: toolp.createSettingToolPrompt,
    approvalWords: rptools.roleplayApprovalWords,
    roleplayPhrases: rptools.roleplayPhrases,
    userVoicePool: voice.userVoicePool,
    genericFallbackPool: voice.genericFallbackPool,
    sceneReviewTemplate: scene.sceneReviewTemplate,
    warmupProbe: '今日は。',
    levelsAsset: 'assets/levels.json',
  );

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
  }) =>
      LanguagePack(
        id: '$target-$native',
        title: '${LanguagePair.nameOf(native)} → ${LanguagePair.nameOf(target)}',
        target: target,
        native: native,
        masterPrompt: '',
        suggestPrompt: '',
        translatePrompt: '',
        correctPrompt: '',
        correctPromptFallback: '',
        topicSeedJsonl: '',
        scenarioSeedJsonl: '',
        roleplayInitiators: const {},
        activeInitiator: '',
        roleplayIntroTemplate: '',
        approvalPrompts: const {},
        createSettingPrompts: const {},
        approvalWords: const {},
        roleplayPhrases: const [],
        userVoicePool: const [],
        genericFallbackPool: const [],
        sceneReviewTemplate: '',
        warmupProbe: '',
        levelsAsset: '',
      );

  /// Every pack the app knows how to seed. A second shipped pair is added here
  /// and nowhere else.
  static const List<LanguagePack> all = [engJp];

  /// The pack used when the selected one is unknown or has no folder.
  static const LanguagePack fallback = engJp;

  /// True for a pack that came from a folder rather than from a Dart const.
  ///
  /// A shipped pack always has content; a discovered one never does. The flag is
  /// derived from the prompts rather than stored, so a pack cannot claim to be
  /// shipped while carrying no text.
  bool get isDiscovered => masterPrompt.isEmpty && suggestPrompt.isEmpty;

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
