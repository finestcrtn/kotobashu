// Per-language (not per-pair) non-prompt content.
//
// Universal prompts live in `core/prompts/prompt_system.dart`; this file only
// holds content that varies by ONE language so a pair composes it at runtime:
//   topics      : same topic id translated per language; pair pairs native
//                 question with target question
//   scenarios   : roleplay scenarios in the learner's native language
//   roleplay    : intro / approval chips in the native language
//   checks      : approval words + suggestion phrases per language
//   user-voice  : fallback chips in the target language
//
// Nothing here is mirrored into `references/<pair>/` prompt files anymore.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../brain/roleplay/roleplay_initiators.dart' show RpScenarioLike;
import '../brain/roleplay/scenario.dart' show RpScenario;
import '../brain/roleplay/tool_prompts.dart' show approvalToolPrompt, createSettingToolPrompt;
import '../brain/suggest_reply.dart' as suggest;
import '../brain/topic/topic.dart' show RpTopic;
import '../stt/language_pair.dart';
import 'pack_checks.dart';

class LanguageContent {
  LanguageContent(this.pair);

  final LanguagePair pair;
  Map<String, dynamic>? _roleplay;
  List<List<String>>? _voice;
  PackChecks? _checks;
  Map<String, String>? _topicsNative;
  Map<String, String>? _topicsTarget;
  Map<String, String>? _topicsFallback;

  Future<String?> _read(String name, Future<String?> Function(String)? bundle) async {
    try {
      final raw = bundle != null
          ? await bundle(name)
          : await rootBundle.loadString('assets/langs/$name');
      if (raw == null || raw.trim().isEmpty) return null;
      return raw;
    } catch (_) {
      return null;
    }
  }

  Future<void> load({Future<String?> Function(String)? bundle}) async {
    _roleplay = await _loadMap('roleplay_${pair.native_}.json', bundle) ??
        await _loadMap('roleplay_en.json', bundle);
    _voice = await _loadVoice('user-voice_${pair.target}.json', bundle) ??
        await _loadVoice('user-voice_en.json', bundle);
    _checks = await _loadChecks(bundle);
    _topicsNative = await _loadTopics('topics_${pair.native_}.jsonl', bundle);
    _topicsTarget = await _loadTopics('topics_${pair.target}.jsonl', bundle);
    _topicsFallback = pair.native_ == 'en'
        ? _topicsNative
        : await _loadTopics('topics_en.jsonl', bundle);
  }

  Future<Map<String, dynamic>?> _loadMap(
    String name,
    Future<String?> Function(String)? bundle,
  ) async {
    final raw = await _read(name, bundle);
    if (raw == null) return null;
    try {
      final d = jsonDecode(raw);
      return d is Map ? d.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<List<String>>?> _loadVoice(
    String name,
    Future<String?> Function(String)? bundle,
  ) async {
    final m = await _loadMap(name, bundle);
    if (m == null) return null;
    List<String> list(Object? v) =>
        [for (final x in (v is List ? v : const [])) if (x is String && x.trim().isNotEmpty) x.trim()];
    final roleplay = list(m['roleplay']);
    final free = list(m['free']);
    if (roleplay.isEmpty && free.isEmpty) return null;
    return [roleplay, free];
  }

  Future<PackChecks> _loadChecks(
    Future<String?> Function(String)? bundle,
  ) async {
    final fallback = PackChecks.forTarget(pair.target, pair.native_);
    final words = <String>{};
    final phrases = <String>[];
    for (final lang in {pair.native_, pair.target}) {
      final m = await _loadMap('checks_$lang.json', bundle);
      if (m == null) continue;
      final aw = m['approval_words'];
      if (aw is List) {
        for (final w in aw) {
          if (w is String && w.trim().isNotEmpty) words.add(w.trim().toLowerCase());
        }
      }
      final sp = m['suggestion_phrases'];
      if (sp is List) {
        for (final p in sp) {
          if (p is String && p.trim().isNotEmpty && !phrases.contains(p.trim())) {
            phrases.add(p.trim());
          }
        }
      }
    }
    return PackChecks(
      target: pair.target,
      native: pair.native_,
      romajiPatterns: pair.target == 'ja' ? PackChecks.defaultRomajiPatterns : const [],
      hallucinationBlocklist: PackChecks.defaultHallucinationBlocklist,
      approvalWords: words.isEmpty ? fallback.approvalWords : words,
      suggestionPhrases: phrases.isEmpty ? fallback.suggestionPhrases : phrases,
    );
  }

  Future<Map<String, String>> _loadTopics(
    String name,
    Future<String?> Function(String)? bundle,
  ) async {
    final raw = await _read(name, bundle);
    if (raw == null) return const {};
    final out = <String, String>{};
    for (final line in raw.split('\n')) {
      if (line.trim().isEmpty) continue;
      try {
        final d = jsonDecode(line);
        if (d is Map) {
          final topic = d['topic'];
          final text = d['text'];
          if (topic is String && text is String && text.trim().isNotEmpty) {
            out[topic] = text.trim();
          }
        }
      } catch (_) {
        // skip malformed line
      }
    }
    return out;
  }

  // --------------------------------------------------------------- roleplay

  String introTemplate() {
    final t = _roleplay?['intro'];
    if (t is String && t.trim().isNotEmpty) return t;
    return "Let's role-play in a {setting}. I'm the {llm_role}, you're the "
        '{user_role}. Does that work, or would you rather choose a different '
        'setting?';
  }

  String initiatorTemplate() {
    final targetName = LanguagePair.nameOf(pair.target).toLowerCase();
    return "let's roleplay in $targetName. setting: {setting}. you are the "
        '{llm_role}, I am the {user_role}. {setting_description}\n'
        'Reply ONLY as the {llm_role} — never write a line for me, never '
        'quote me, no speaker names, no colons. Keep it 1-2 short natural '
        'spoken $targetName sentences. End with a short question or prompt '
        'so the conversation keeps flowing. You never speak for me.\n'
        'you start now.';
  }

  List<String> approveReplies() {
    final v = _roleplay?['approve_replies'];
    final out = <String>[
      for (final x in (v is List ? v : const []))
        if (x is String && x.trim().isNotEmpty) x.trim(),
    ];
    return out.isEmpty ? const ["Yes, let's start!"] : out;
  }

  String approvalPrompt(RpScenarioLike s, String userText) =>
      approvalToolPrompt
          .replaceAll('{setting}', s.setting)
          .replaceAll('{llm_role}', s.llmRole)
          .replaceAll('{user_role}', s.userRole)
          .replaceAll('{message}', userText);

  String createSettingPrompt(String userText) =>
      createSettingToolPrompt.replaceAll('{message}', userText);

  String introFor(RpScenarioLike s) => introTemplate()
      .replaceAll('{setting}', s.setting)
      .replaceAll('{llm_role}', s.llmRole)
      .replaceAll('{user_role}', s.userRole);

  String initiatorFor(RpScenarioLike s) => initiatorTemplate()
      .replaceAll('{setting}', s.setting)
      .replaceAll('{llm_role}', s.llmRole)
      .replaceAll('{user_role}', s.userRole)
      .replaceAll('{setting_description}', s.settingDescription);

  // ----------------------------------------------------------------- content

  List<List<String>> get voicePools =>
      _voice ?? [suggest.userVoicePool, suggest.genericFallbackPool];

  List<String> userVoicePool() {
    final p = _voice?.first;
    return (p != null && p.isNotEmpty) ? p : suggest.userVoicePool;
  }

  List<String> genericFallbackPool() {
    final p = _voice != null && _voice!.length > 1 ? _voice![1] : null;
    return (p != null && p.isNotEmpty) ? p : suggest.genericFallbackPool;
  }

  PackChecks checks() =>
      _checks ?? PackChecks.forTarget(pair.target, pair.native_);

  String warmupProbe() => 'Hello.';

  /// Pairs native-language topics with target-language topics by topic id.
  ///
  /// A language without its own file falls back to English for the readable
  /// question instead of copying the target-language text into both fields
  /// (which produced the same question twice in the target language). When the
  /// target itself is English, that fallback would duplicate it, so the single
  /// English question is shown once.
  List<RpTopic> topics() {
    final native = _topicsNative ?? const <String, String>{};
    final target = _topicsTarget ?? const <String, String>{};
    final fallback = _topicsFallback ?? const <String, String>{};
    final ids = <String>{...native.keys, ...target.keys}.toList();
    // Prefer the order of the richer list (usually the English source list).
    final orderSource = native.length >= target.length
        ? native.keys
        : target.keys;
    final ordered = <String>[
      ...orderSource,
      ...ids.where((i) => !orderSource.contains(i)),
    ];
    final out = <RpTopic>[];
    for (final id in ordered) {
      final nativeText = native[id];
      final targetText = target[id];
      String question;
      String targetPart;
      if (nativeText != null && nativeText.isNotEmpty) {
        question = nativeText;
        targetPart = targetText ?? '';
      } else if (targetText != null && targetText.isNotEmpty) {
        if (pair.target == 'en') {
          question = targetText;
          targetPart = '';
        } else {
          question = fallback[id] ?? targetText;
          targetPart = question == targetText ? '' : targetText;
        }
      } else {
        continue;
      }
      if (question.trim().isEmpty) continue;
      out.add(RpTopic(topic: id, question: question, target: targetPart));
    }
    return out;
  }

  Future<List<RpScenario>> scenarios({Future<String?> Function(String)? bundle}) async {
    final raw = await _read('scenarios_${pair.native_}.jsonl', bundle) ??
        await _read('scenarios_en.jsonl', bundle);
    if (raw == null) return const [];
    final out = <RpScenario>[];
    for (final line in raw.split('\n')) {
      if (line.trim().isEmpty) continue;
      try {
        final s = RpScenario.tryParse(jsonDecode(line));
        if (s != null) out.add(s);
      } catch (_) {}
    }
    return out;
  }
}
