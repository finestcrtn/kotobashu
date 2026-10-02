// Inflection: finding the word behind the word the learner tapped.
//
// Tapping "jobs" must find "job". That is not a special case for English plurals
// — it is the same question in every language that inflects, and the answer has
// to be universal, because a dictionary is added by dropping a zip into a folder
// and nothing else may be required of it.
//
// ## Why a wrong guess cannot produce a wrong answer
//
// Stripping a suffix is a guess. Strip "-s" from "jobs" and you get "job", which
// is right; strip it from "bus" and you get "bu". So a candidate is only ever
// ACCEPTED IF IT EXISTS IN THE DICTIONARY — see LookupEngine._match, which tries
// the surface form first and then these candidates. Nothing here can invent an
// answer, and a bad guess costs one query and produces silence.
//
// The surface form going first is what carries the weight. A word that IS in the
// dictionary is never stripped into a different one, so "is" answers "is" even
// though "i" is also an entry and "is" minus "s" is "i".
//
// ## Why there is no per-language code here
//
// Two sources of rules, in descending authority:
//
//  1. [applyDeclaredTransforms] — whatever the dictionary ships in
//     `transforms.json`, the Yomitan format. This is the fully general path: a
//     language brings its own morphology and the engine needs no change. Absent
//     from most dictionaries, including Jitendex.
//  2. [kSuffixRules] — one table covering the Latin-script languages (English,
//     German, French, Spanish, Italian, Dutch, Portuguese, Turkish). It is DATA,
//     not code, and a language outside that family adds its endings here or ships
//     transforms.json; neither touches the engine.
//
// A rule set I could not verify was tried first and thrown away: gating the table
// on suffixes the dictionary "demonstrably uses", judged by whether entries exist
// whose stem is also an entry. It reads 11% for "-s" on a dictionary that plainly
// does pluralise — because such a dictionary stores only BASE forms, so "jobs" is
// absent and the test cannot fire. A false negative on the most common kind of
// dictionary is worse than no gate at all, so there is no gate.
//
// The residual risk, stated plainly: a word absent from the dictionary whose stem
// is a *different* word will answer with that stem — "news" would answer "new" in
// a dictionary lacking "news". That is a deliberate trade, because the
// alternative is that every plural fails, which is the problem this exists to fix.
// A dictionary that wants certainty ships transforms.json and is governed by its
// own rules instead.
library;

import 'dictionary_store.dart';

/// Suffix rewrites, longest and most specific first.
///
/// The order is the ranking: "studies" must try `-ies`→`y` before `-s`, or the
/// `-s` rule leaves "studie", which is in no dictionary, and the real answer
/// "study" is never reached. A rule that yields nothing is not an error — it
/// simply produces no candidate and the next is tried.
const List<(String suffix, String replacement)> kSuffixRules = [
  // The four endings of English -y verbs: studies → study, studied → study.
  ('ies', 'y'),
  ('ied', 'y'),
  ('ier', 'y'),
  ('iest', 'y'),
  // Gerunds and past participles. -ing before -ed so "making" is not read as
  // "make" + "d".
  ('ing', ''),
  ('ed', ''),
  // -es before -s: "does" must become "do" and not "doe", which is a word.
  ('es', ''),
  // Possessives and contractions, which are not plurals.
  ("'s", ''),
  ("s'", ''),
  ('s', ''),
  // Comparatives, and the German -er/-est endings.
  ('est', ''),
  ('er', ''),
  ('ly', ''),
];

/// Shortest stem a suffix may be stripped to.
///
/// Without it, "is" minus "s" is "i" — a real entry in this dictionary — so a
/// dictionary that happened to lack "is" would answer the letter i for the verb.
const int kMinStem = 2;

/// Candidate base forms for [word], most specific first.
///
/// Pure: no dictionary access, so it is cheap to call speculatively and easy to
/// reason about in isolation. The caller decides which candidates are real by
/// looking them up.
List<String> baseForms(String word) {
  final lower = word.toLowerCase();
  final out = <String>[];
  final seen = <String>{};
  for (final (suffix, replacement) in kSuffixRules) {
    if (lower.length - suffix.length < kMinStem) continue;
    if (!lower.endsWith(suffix)) continue;
    final stem = lower.substring(0, lower.length - suffix.length);
    // The whole stem is folded: comparison is case-insensitive anyway, so this is
    // both simpler and right for "Jobs" as well as "jobs".
    final candidate = '$stem$replacement'.toLowerCase();
    if (candidate.isEmpty || !seen.add(candidate)) continue;
    out.add(candidate);
  }
  return out;
}

/// Appends the base forms implied by the rules the dictionary itself declares.
///
/// A faithful port of Yomitan's `transforms.json` shape — `transforms` maps a
/// transform name to rule names, `transformRules` maps a rule name to steps of
/// `{pattern, side, replace}` — so a dictionary written for Yomitan behaves here
/// exactly as it does there.
///
/// Returns false when the dictionary declares no transforms, which is the signal
/// for the caller to fall back to [baseForms].
bool applyDeclaredTransforms(
  DictionaryStore store,
  String text,
  List<String> out, {
  int limit = 64,
}) {
  final transforms = store.declaredTransforms;
  if (transforms.isEmpty) return false;
  final lower = text.toLowerCase();
  for (final transform in transforms) {
    for (final ruleName in transform.rules) {
      final rule = store.ruleSteps(ruleName);
      if (rule == null || rule.isEmpty) continue;
      for (final step in rule) {
        final pattern = step.pattern;
        if (pattern.isEmpty) continue;
        final String result;
        if (step.side == 'prefix') {
          if (!lower.startsWith(pattern)) continue;
          result = step.replace + lower.substring(pattern.length);
        } else {
          if (!lower.endsWith(pattern)) continue;
          result = lower.substring(0, lower.length - pattern.length) + step.replace;
        }
        if (result.isEmpty || result == lower) continue;
        if (!out.contains(result)) out.add(result);
        if (out.length >= limit) return true;
      }
    }
  }
  return true;
}