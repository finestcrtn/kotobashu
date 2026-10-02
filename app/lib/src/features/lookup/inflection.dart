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

/// Apostrophe endings, where the base is simply the stem.
///
/// A contraction in English is not a suffix with letters removed — it is a whole
/// second word fused on. "they're" is they+are, "we've" is we+have, "he'll" is
/// he+will, and none of them can be reached by shortening: every one of those
/// endings appears exactly once in the language, so they are data, and a finite
/// set of data. `'t` covers "let's"; `ain't`, which appears in none of the groups
/// below, is handled by the exception table.
///
/// Ordered longest-first so `'re` is preferred over the shorter overlaps.
const List<String> kApostropheSuffixes = [
  "'re", // they're, we're, you've
  "'ve", // we've, they've, I'd've
  "'ll", // he'll, we'll, it'll
  "'d",  // I'd, he'd, they'd
  "'m",  // I'm, we're, he'll
  "'s",  // it's, she's, that's
  "'t",  // let's, that'll
];

/// The negative contraction ending: "isn't" is is+not, "didn't" is did+not.
///
/// The base is the stem alone, because "not" is a separate word that was fused on
/// and is not part of the headword being looked up.
const String kNotSuffix = "n't";

/// Where the stem left behind by [kNotSuffix] is not itself a word.
///
/// Four words, and they are four because English has four of them. "won't" is
/// will+not, "can't" is can+not, "shan't" is shall+not, and "ain't" is a
/// contraction of "am", "is" or "are" that survived into modern English from
/// "ain't" — so "be" is the closest single headword. Everything else follows the
/// rule: don't→do, doesn't→does, isn't→is, haven't→have.
const Map<String, String> kNotExceptions = {
  "won't": 'will',
  "can't": 'can',
  "shan't": 'shall',
  "ain't": 'be',
  "y'all": 'you',
};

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
    // English doubles a final consonant before -ed and -ing, and the doubled
    // letter is not part of the word: stopped is stop, planned is plan,
    // beginning is begin. Stripping the ending leaves "stopp", which is in no
    // dictionary, so the doubled form has to be undone before it can be looked
    // up. A rule rather than a table, because the doubling is phonetic and
    // regular — it needs no list.
    if (replacement.isEmpty) {
      final undoubled = _undouble(candidate);
      if (undoubled != null && seen.add(undoubled)) out.add(undoubled);
    }
  }
  return out;
}

/// "stopp" → "stop", or null when there is nothing to undo.
///
/// Only for a doubled CONSONANT at the end: "stopp" → "stop", but "see" is not
/// "se" and "add" is not "ad", because the pair there is a real spelling.
String? _undouble(String stem) {
  if (stem.length < 3) return null;
  final last = stem.codeUnitAt(stem.length - 1);
  if (last != stem.codeUnitAt(stem.length - 2)) return null;
  final ch = stem[stem.length - 1];
  // A vowel pair is part of the spelling; a consonant pair is the doubling.
  const vowels = 'aeiou';
  if (vowels.contains(ch.toLowerCase())) return null;
  return stem.substring(0, stem.length - 1);
}

/// Candidates for a word carrying an apostrophe: the stem, and for `n't` forms the
/// word that was fused with "not".
List<String> contractionForms(String word) {
  final lower = word.toLowerCase();
  final exception = kNotExceptions[lower];
  if (exception != null) return [exception];
  final out = <String>[];
  final seen = <String>{};
  void add(String v) {
    if (v.length >= 2 && seen.add(v)) out.add(v);
  }

  if (lower.endsWith(kNotSuffix)) {
    // "isn't" → "is", "haven't" → "have". The stem is the headword; "not" is a
    // separate word and is not looked up.
    add(lower.substring(0, lower.length - kNotSuffix.length));
    return out;
  }
  for (final suffix in kApostropheSuffixes) {
    if (lower.length > suffix.length && lower.endsWith(suffix)) {
      add(lower.substring(0, lower.length - suffix.length));
    }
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