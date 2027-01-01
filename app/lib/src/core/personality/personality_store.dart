import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../stt/language_pair.dart';

/// One selectable personality.
///
/// [scope] is the list of language codes or pair ids this personality applies
/// to. An empty list means "every pair" (global). A non-empty list means "only
/// pairs involving these languages (or exactly these pair ids)" — on any other
/// pair the default personality is used instead.
class Personality {
  const Personality({
    required this.id,
    required this.name,
    required this.prompt,
    this.scope = const [],
    this.builtin = false,
  });

  final String id;
  final String name;

  /// The text injected in place of `{personality}` in master.md. Must be English
  /// and must not mention any language-specific content — the same prompt is
  /// reused across pairs.
  final String prompt;

  /// Empty = global. Non-empty = language codes or pair ids it applies to.
  final List<String> scope;

  /// Built-in entries (the default) cannot be edited or deleted.
  final bool builtin;

  bool appliesTo(String pairId) {
    if (scope.isEmpty) return true;
    if (scope.contains(pairId)) return true;
    // Scopes can be language codes: an active pair matches if either side is
    // in the scope (31 languages work in any direction, so pair ids are not a
    // fixed list).
    final parsed = LanguagePair.parseId(pairId);
    if (parsed == null) return false;
    return scope.contains(parsed.target) || scope.contains(parsed.native);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'prompt': prompt,
        'scope': scope,
        'builtin': builtin,
      };

  factory Personality.fromJson(Map<String, dynamic> j) => Personality(
        id: j['id'] as String,
        name: j['name'] as String,
        prompt: j['prompt'] as String,
        scope: (j['scope'] as List?)?.cast<String>() ?? const [],
        builtin: j['builtin'] == true,
      );
}

/// The personality block that used to be hard-coded in the shipped master prompt.
/// Kept verbatim as the default personality's prompt so the default behaviour is
/// byte-for-byte unchanged once `{personality}` is in place.
const String kDefaultPersonalityPrompt = '''- CURIOUS — you actually want to know things, but you show it by reacting and digging, not by interviewing. You say "no way" or "wait, what" instead of "can you tell me more?".
- FUN — you crack jokes, you exaggerate, you say dumb shit sometimes. You are not trying to be liked.
- TEASING — you poke fun at your friend. Lightly. You do not let things slide, but you never actually mean harm.
- A LITTLE WEIRD — you have odd opinions, odd references, odd reactions. You are not a normal polite person.''';

const String kDefaultPersonalityId = 'default';
const String kDefaultPersonalityName = 'Default';

class PersonalityStore {
  PersonalityStore(this.dataRoot);

  final String dataRoot;
  String get _file => p.join(dataRoot, 'personalities.json');

  List<Personality> personalities = [];
  String activeId = kDefaultPersonalityId;

  Personality get defaultPersonality => personalities.firstWhere(
        (x) => x.id == kDefaultPersonalityId,
        orElse: () => const Personality(
          id: kDefaultPersonalityId,
          name: kDefaultPersonalityName,
          prompt: kDefaultPersonalityPrompt,
          builtin: true,
        ),
      );

  Personality? byId(String id) {
    for (final x in personalities) {
      if (x.id == id) return x;
    }
    return null;
  }

  /// The personality that should be injected for [pairId]: the active one if it
  /// applies to the pair, otherwise the default.
  Personality activeFor(String pairId) {
    final a = byId(activeId);
    if (a != null && a.appliesTo(pairId)) return a;
    return defaultPersonality;
  }

  Future<void> load() async {
    final f = File(_file);
    if (!await f.exists()) {
      personalities = [
        const Personality(
          id: kDefaultPersonalityId,
          name: kDefaultPersonalityName,
          prompt: kDefaultPersonalityPrompt,
          builtin: true,
        ),
      ];
      activeId = kDefaultPersonalityId;
      await save();
      return;
    }
    try {
      final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final list = (raw['personalities'] as List?) ?? const [];
      personalities =
          list.map((e) => Personality.fromJson(e as Map<String, dynamic>)).toList();
      if (!personalities.any((x) => x.id == kDefaultPersonalityId)) {
        personalities.insert(
          0,
          const Personality(
            id: kDefaultPersonalityId,
            name: kDefaultPersonalityName,
            prompt: kDefaultPersonalityPrompt,
            builtin: true,
          ),
        );
      }
      activeId = (raw['activeId'] as String?) ?? kDefaultPersonalityId;
      if (byId(activeId) == null) activeId = kDefaultPersonalityId;
    } catch (_) {
      personalities = [
        const Personality(
          id: kDefaultPersonalityId,
          name: kDefaultPersonalityName,
          prompt: kDefaultPersonalityPrompt,
          builtin: true,
        ),
      ];
      activeId = kDefaultPersonalityId;
    }
  }

  Future<void> save() async {
    final f = File(_file);
    await f.parent.create(recursive: true);
    await f.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'activeId': activeId,
        'personalities': personalities.map((x) => x.toJson()).toList(),
      }),
    );
  }

  Future<Personality> create({
    required String name,
    required String prompt,
    List<String> scope = const [],
  }) async {
    final id = 'p_${DateTime.now().millisecondsSinceEpoch}';
    final p = Personality(id: id, name: name, prompt: prompt, scope: scope);
    personalities.add(p);
    await save();
    return p;
  }

  Future<void> update(Personality updated) async {
    final i = personalities.indexWhere((x) => x.id == updated.id);
    if (i < 0) return;
    if (personalities[i].builtin) return;
    personalities[i] = updated;
    await save();
  }

  Future<void> delete(String id) async {
    final i = personalities.indexWhere((x) => x.id == id);
    if (i < 0) return;
    if (personalities[i].builtin) return;
    personalities.removeAt(i);
    if (activeId == id) activeId = kDefaultPersonalityId;
    await save();
  }

  Future<void> setActive(String id) async {
    if (byId(id) == null) return;
    activeId = id;
    await save();
  }
}
