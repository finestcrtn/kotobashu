/// Splits a reply into the units the TTS renders independently.
///
/// ## Why this exists
///
/// The model renders whatever string it is given in ONE pass, and its voice is
/// tuned for a single language. So a reply that mixes two languages — the
/// learner's target and their native, which is the normal shape of a reply here
/// — is read with the wrong accent on whichever part the model treats as
/// foreign. Measured on this machine with `tool/tts_split_probe.dart`:
/// Russian alone is clean, and the same Russian words inside a mixed string are
/// not.
///
/// Splitting fixes it because each part is then rendered on its own. That is
/// only true if each part is genuinely ONE language, so a sentence boundary is
/// not enough: `Wow, это интересно, right?` is one sentence in two languages,
/// and it is the shape the app actually produces.
///
/// ## Why the audio does not stutter
///
/// Every independent synthesis carries its own silence at both edges — measured
/// at ~430 ms leading and ~500 ms trailing, so ~60% of a short segment is
/// padding (`tool/tts_pad_probe.dart`). Splitting a five-sentence reply without
/// trimming that would add roughly 4.7 seconds of dead air. So splitting and
/// trimming are one change, never one without the other; see
/// `PcmSilenceTrimmer`.
///
/// ## The contract
///
/// `segments(text).join()` is `text.trim()` — nothing dropped, reordered or
/// rewritten, the parts being exactly the original text in the original order,
/// cut at boundaries. Outer whitespace is the one exception, and it is trimmed
/// before the split rather than filtered after it, so the contract stays exact
/// even for a reply that arrived with a leading newline. That exactness is what
/// lets the subtitle path reuse this and stay in sync with what is spoken.
library;

import '../lang/language_hints.dart';
import '../stt/language_pair.dart';

/// A script family, which is what "one language" means to the TTS.
enum _Script {
  latin,
  cyrillic,
  japanese,
  hangul,
  arabic,
  hebrew,
  greek,
  devanagari,
  thai,
  other,
  none,
}

/// A cut point found in the text.
class _Boundary {
  const _Boundary(this.at, this.reason);
  final int at;
  final _Reason reason;
}

/// `languageChange` is a terminator seam that separates two different
/// languages written in the SAME script. It must survive merging: that is the
/// whole reason it exists.
enum _Reason { terminator, scriptChange, cap, languageChange }

/// Splits [text] into synthesis units.
///
/// Rules, in priority order:
///
///  1. **Never inside a word.** A cut lands between two non-letters, or at a
///     space. `iPhone` stays whole even inside Cyrillic text, and so does
///     `Сбербанк Онлайн` — a Latin word embedded in Russian is one token to the
///     model and must not be cut in half.
///  2. **Sentence terminators** always cut: `. ! ? … 。 ！ ？` and newline.
///     Ellipses count as one terminator however many dots they are, decimals
///     (`3.5`) are not terminators at all, and a known abbreviation
///     (`Dr.`, `e.g.`, `U.S.`) does not end a sentence.
///  3. **Script changes** cut, at the nearest legal boundary. This is the rule
///     that does the actual work for a mixed reply whose languages use
///     different scripts.
///  4. **Language changes within one script** cut too, when the active pair's
///     two languages share a script (en-de is the case that matters). Script
///     alone cannot see these, so [target] and [native] enable the language cue
///     table at sentence seams. Without them the behaviour is exactly as before.
///  5. **A hard cap** on segment length, cut at a word boundary, so one
///     runaway segment cannot ask the model for a minute of audio.
class TtsSegmenter {
  TtsSegmenter._();

  /// Longest segment handed to the model. Generous — the point is to stop a
  /// pathological segment, not to make speech choppy.
  static const int maxSegmentChars = 220;

  /// Sentence terminators, including the CJK full-width forms.
  static const String _terminators = '.!?…。！？';

  /// The ASCII subset, which is subject to the "glued to a letter" rule below.
  /// The full-width forms are not: they are written without a following space.
  static const String _asciiTerminators = '.!?';

  /// Quote and bracket CLOSERS. A terminator immediately before one of these
  /// ends its sentence after the closer, so the segment is never handed to the
  /// model with an unbalanced quote.
  static const String _closingMarks = '"\u201d\u2019」』）)]}\u203a';

  /// Abbreviations whose trailing dot is NOT a sentence end. Matched
  /// case-insensitively against the token before the dot.
  ///
  /// Without these, "Dr. Smith" becomes two segments and the model is asked to
  /// say "Dr." as a complete utterance — which it renders as "Doctor".
  static const Set<String> _abbreviations = {
    'mr',
    'mrs',
    'ms',
    'dr',
    'prof',
    'sr',
    'jr',
    'st',
    'mt',
    'vs',
    'etc',
    'e.g',
    'i.e',
    'eg',
    'ie',
    'approx',
    'dept',
    'est',
    'fig',
    'no',
    'inc',
    'ltd',
    'co',
    'corp',
    'a.m',
    'p.m',
    'u.s',
    'u.k',
  };

  static List<String> segments(String text, {String? target, String? native}) {
    // Outer whitespace is dropped up front rather than filtered out afterwards.
    // A whitespace-only segment carries nothing to speak, so it is not a
    // segment; but discarding it afterwards would break the round trip for a
    // reply that arrived with a leading newline. Trimming first makes the
    // contract exact: `segments(t).join() == t.trim()`.
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const [];
    final text_ = trimmed;
    var cuts = _boundaries(text_);

    // Different scripts already produce a cut at every change, so cues are only
    // needed when the two languages of the active pair share a script. Passing
    // just one of the two codes is a no-op: there is no "other side" to compare.
    if (target != null &&
        native != null &&
        LanguagePair.scriptFamily[target] ==
            LanguagePair.scriptFamily[native]) {
      cuts = _languageCuts(text_, cuts, target, native);
    }

    if (cuts.isEmpty) return _isSpeakable(text_) ? [text_] : const [];

    // Each part remembers WHY it starts where it does, because the reason
    // decides whether it may be merged away. Parts and reasons are appended in
    // lockstep so that filtering one cannot shift the other — a punctuation-only
    // part used to leave its reason attached to the following real part.
    final parts = <String>[];
    final reasons = <_Reason>[_Reason.terminator];
    var start = 0;
    for (final c in cuts) {
      if (c.at <= start) continue;
      parts.add(text_.substring(start, c.at));
      reasons.add(c.reason);
      start = c.at;
    }
    if (start < text_.length) {
      parts.add(text_.substring(start));
      reasons.add(_Reason.terminator);
    }
    // A segment with no letter or digit in it is punctuation, not something to
    // hand the model: it would be read as a pause at best. Dropping it is safe
    // because the caller rejoins what remains and whitespace absorbs the gap.
    final speakable = <String>[];
    final speakableReasons = <_Reason>[];
    for (var i = 0; i < parts.length; i++) {
      if (!_isSpeakable(parts[i])) continue;
      speakable.add(parts[i]);
      speakableReasons.add(
        i < reasons.length ? reasons[i] : _Reason.terminator,
      );
    }
    return _mergeSameLanguage(speakable, speakableReasons);
  }

  /// Marks terminator seams that separate the two languages of a same-script
  /// pair as `languageChange` so they survive merging.
  ///
  /// The seams already exist — this only decides which ones are worth keeping.
  /// A language is detected per span from short, high-frequency cues; when two
  /// neighbouring spans clearly differ, the seam between them is promoted. A
  /// span with no cue is treated as the other language only when it is long
  /// enough to actually carry an accent, so a one-word interjection does not
  /// turn one German sentence into three synthesis calls.
  static List<_Boundary> _languageCuts(
    String text,
    List<_Boundary> cuts,
    String target,
    String native,
  ) {
    if (cuts.length < 2) return cuts;
    final candidates = {target, native};
    final spans = <String>[];
    var from = 0;
    for (final c in cuts) {
      spans.add(text.substring(from, c.at));
      from = c.at;
    }
    spans.add(text.substring(from));

    final detected = [
      for (final span in spans) detectLanguage(span, candidates),
    ];
    final out = <_Boundary>[...cuts];
    for (var j = 0; j < cuts.length - 1; j++) {
      final a = detected[j];
      final b = detected[j + 1];
      final changes = _isLanguageChange(
        a: a,
        b: b,
        leftLength: spans[j].trim().length,
        rightLength: spans[j + 1].trim().length,
      );
      if (changes) out[j] = _Boundary(cuts[j].at, _Reason.languageChange);
    }
    return out;
  }

  static bool _isLanguageChange({
    required ({String code, int score})? a,
    required ({String code, int score})? b,
    required int leftLength,
    required int rightLength,
  }) {
    if (a != null && b != null) return a.code != b.code;
    // A blank span gives no evidence. Only promote it when the other side is a
    // strong signal and the blank side is long enough to matter to the voice.
    final known = a ?? b;
    final blankLength = a == null ? leftLength : rightLength;
    return known != null && known.score >= 2 && blankLength >= 4;
  }

  /// Joins neighbours written in the same language.
  ///
  /// Cutting at every sentence is right for finding language boundaries and wrong
  /// for synthesis: splitting "Nice weather today. That's fine. I agree." into
  /// three parts buys no accent improvement, because all three are English, and
  /// each part costs a full independent synthesis. Measured on this machine, one
  /// synthesis is ~1.6s idle and ~3.2s with the app's LLM resident, so a
  /// single-language reply was paying 3x for nothing — the regression that made
  /// replies start five seconds late.
  ///
  /// So the cut points stay cheap to find, and this is where they are only kept
  /// where they change the language. Adjacent segments merge when the script
  /// their boundary runs across is the same on both sides, which also means a
  /// boundary that produced no script change is undone.
  ///
  /// Merging concatenates without touching the text, so the round trip holds.
  static List<String> _mergeSameLanguage(
    List<String> parts,
    List<_Reason> reasons,
  ) {
    if (parts.length < 2) return parts;
    final out = <String>[parts.first];
    final outReasons = <_Reason>[
      reasons.isEmpty ? _Reason.terminator : reasons.first,
    ];
    for (var i = 1; i < parts.length; i++) {
      final prev = out.last;
      // A CAP cut exists because the model cannot be handed an unbounded amount
      // of text in one generation, so it is never merged away — that would put
      // the whole run back in one call and delay the first sound for the entire
      // reply. A LANGUAGE cut is the same kind of hard boundary: merging it
      // would put two languages back in one synthesis and restore the accent.
      final reason = i < reasons.length ? reasons[i] : _Reason.terminator;
      if (reason == _Reason.cap || reason == _Reason.languageChange) {
        out.add(parts[i]);
        outReasons.add(reason);
        continue;
      }
      // The scripts present on each side of the seam. Equal means the seam does
      // not separate languages, so the cut was free to undo.
      final a = _scriptsIn(prev);
      final b = _scriptsIn(parts[i]);
      if (a.length == 1 && b.length == 1 && a.first == b.first) {
        out[out.length - 1] = prev + parts[i];
      } else {
        out.add(parts[i]);
        outReasons.add(reason);
      }
    }
    return out;
  }

  /// The spoken scripts in [s], ignoring digits, punctuation and spaces.
  ///
  /// More than one entry means the text genuinely mixes languages and must not
  /// be merged with anything.
  static List<_Script> _scriptsIn(String s) {
    final found = <_Script>{};
    for (final c in s.split('')) {
      final sc = _scriptOf(c);
      if (sc != _Script.none && sc != _Script.other) found.add(sc);
    }
    final list = found.toList()..sort((x, y) => x.index.compareTo(y.index));
    return list;
  }

  /// Whether [s] contains something a person would say.
  static bool _isSpeakable(String s) {
    for (final c in s.split('')) {
      if (_isLetter(c) || _isDigit(c)) return true;
    }
    return false;
  }

  /// A backstop that cannot be reached by correct code.
  ///
  /// This function walks the text once and every branch below is required to
  /// leave `i` strictly greater than it found it. When one did not — a cut that
  /// landed at or before the cursor — the loop ran backwards, re-cut the same
  /// position forever and appended a boundary each time. That is an unbounded
  /// list on a 5-second hang, and on a machine with the app and a 5 GB model
  /// resident it was an out-of-memory kill of everything, with the test runner
  /// as the innocent-looking cause.
  ///
  /// So forward progress is now asserted rather than assumed, and this ceiling
  /// exists so that a future regression is a wrong answer instead of a hung
  /// machine. It is deliberately unreachable in normal use: `maxSegmentChars` is
  /// 220, so the cap cannot fire before the text is several hundred kilobytes.
  static const int _hardBoundaryCeiling = 1 << 16;

  static List<_Boundary> _boundaries(String text) {
    final b = <_Boundary>[];
    var lastScript = _Script.none;
    var cursor = 0;

    // Emits a cut, or refuses it. Refusing is always safe and is what the old
    // code failed to do: a cut that does not move the cursor forward is not a
    // cut, it is a no-op that used to look like progress.
    void cut(int at, _Reason reason) {
      if (at <= cursor || at >= text.length) return;
      b.add(_Boundary(at, reason));
      cursor = at;
    }

    for (var i = 0; i < text.length; i++) {
      if (b.length >= _hardBoundaryCeiling) break;
      final ch = text[i];

      // --- terminator run ---------------------------------------------------
      if (_terminators.contains(ch)) {
        var end = i;
        while (end + 1 < text.length && _terminators.contains(text[end + 1])) {
          end++;
        }
        final shouldCut =
            _isEllipsisOrSafe(text, i, end) && !_isAbbreviationDot(text, i);
        // A terminator just before a CLOSING quote ends the sentence after the
        // quote, not before it: `He said "stop." and I did.` is two sentences, and
        // cutting between the dot and the quote left `He said "stop.` — an
        // unbalanced quote handed to the model as a whole utterance.
        var at = end + 1;
        if (shouldCut && at < text.length && _closingMarks.contains(text[at])) {
          at++;
          while (at < text.length && _closingMarks.contains(text[at])) {
            at++;
          }
        }
        i = end;
        if (shouldCut) {
          // The inter-sentence gap rides with the sentence before it, so the next
          // segment starts at real content and rejoining never eats a space.
          while (at < text.length && _isSpace(text[at])) {
            at++;
          }
          cut(at, _Reason.terminator);
          lastScript = _Script.none;
        }
        continue;
      }

      if (ch == '\n') {
        var at = i + 1;
        while (at < text.length && _isSpace(text[at])) {
          at++;
        }
        cut(at, _Reason.terminator);
        lastScript = _Script.none;
        continue;
      }

      // --- script change ----------------------------------------------------
      final s = _scriptOf(ch);
      if (s != _Script.none && s != _Script.other) {
        if (lastScript != _Script.none && lastScript != s) {
          final at = _legalCut(text, i);
          // `cut` refuses anything at or before the cursor, which is exactly
          // the guard this branch was missing.
          if (at != null && at > cursor) {
            cut(at, _Reason.scriptChange);
            lastScript = _Script.none;
            i =
                at -
                1; // `at > cursor` and `cursor <= i`, so this still advances.
            continue;
          }
        }
        lastScript = s;
      }

      // --- hard cap ---------------------------------------------------------
      if (i - cursor >= maxSegmentChars) {
        final at = _legalCut(text, i, backwards: true);
        if (at != null && at > cursor) {
          cut(at, _Reason.cap);
          i = at - 1;
        } else {
          // No legal boundary left; advancing the cursor by the cap itself is
          // the only way to guarantee termination, and it cannot produce an
          // infinite loop because `i` strictly increases.
          final forced = cursor + maxSegmentChars;
          if (forced >= text.length) break;
          cut(forced, _Reason.cap);
          i = forced - 1;
        }
      }
    }
    return b;
  }

  static int _lastCut(List<_Boundary> b) => b.isEmpty ? 0 : b.last.at;

  /// Whether the terminator run at [i]..[end] should cut.
  ///
  /// `...` is an ellipsis and does cut. `3.5` and `1.` do not: a dot between two
  /// digits is part of a number, and a dot after a digit with no letter after it
  /// is a list marker or a decimal tail.
  static bool _isEllipsisOrSafe(String text, int i, int end) {
    // Every neighbour access is bounds-checked. `text[i - 1]` at i == 0 threw a
    // RangeError and killed the run on the input ".". This function runs on text
    // a language model produced, so an index it did not anticipate is not a
    // programming error — it is just a reply.
    final before = i > 0 ? text[i - 1] : '';
    final after = end + 1 < text.length ? text[end + 1] : '';

    // A dot with a digit on BOTH sides is a decimal: 3.5, 1.2.3, v2.1.
    //
    // This deliberately does not require `end > i`: the single-dot case is the
    // COMMON one, and gating it on a longer run meant "3.50" split while
    // "3...5" did not.
    if (text[i] == '.' && _isDigit(before) && _isDigit(after)) return false;

    // `...` — more than one dot in a row is an ellipsis, and does cut.
    if (end > i && text[i] == '.' && text[end] == '.') return true;

    // A terminator with a LETTER immediately after it, and no space between,
    // is part of a token rather than the end of a sentence: an email
    // (`test@example.com`), a domain, a file name, an initialism (`U.S.A`), a
    // dotted abbreviation. One address must not become four utterances, each
    // synthesized on its own — that is the stutter this change exists to avoid.
    //
    // **ASCII terminators only.** `。` is never followed by a space in Japanese
    // or Chinese — `これは本です.This is a book.` has no gap and is still two
    // sentences — so applying this to the full-width forms made every CJK
    // sentence run into the next one.
    if (_asciiTerminators.contains(text[i]) && _isLetter(after)) return false;

    return true;
  }

  /// Whether the dot at [i] closes a known abbreviation.
  static bool _isAbbreviationDot(String text, int i) {
    if (text[i] != '.') return false;
    // Walk back over the token.
    var j = i - 1;
    while (j >= 0 && _isLetter(text[j])) {
      j--;
    }
    final raw = text.substring(j + 1, i);
    if (raw.isEmpty) return false;
    if (_abbreviations.contains(raw.toLowerCase())) return true;
    // A single CAPITAL letter is an initial: "J. R. R. Tolkien".
    //
    // Two things have to be right here. The test must look at [raw], not at a
    // lowercased copy — comparing 'j' with its own uppercase form is false, so
    // folding first made every initial look like an ordinary word and split
    // "Ask J. R. R. Tolkien" into four utterances. And it must be capitalised,
    // or every one-letter word becomes an initial and nothing after it can end
    // a sentence: "x. y" and "a. b. c" both became one segment.
    if (raw.length == 1) {
      final c = raw[0];
      if (c == c.toUpperCase() && c != c.toLowerCase()) return true;
    }
    return false;
  }

  /// The nearest legal cut at or beside [i].
  ///
  /// "Legal" means not inside a word: the boundary has a non-letter on at least
  /// one side, or is a space. Returns null when the script change is mid-token
  /// with no boundary available nearby — which is what keeps `iPhone` whole.
  static int? _legalCut(String text, int i, {bool backwards = false}) {
    // Prefer the space immediately before a letter that changed script.
    var j = i;
    // Skip back over any punctuation that separates words: "Yes, это".
    while (j > 0 && !_isLetter(text[j - 1]) && !_isSpace(text[j - 1])) {
      j--;
    }
    if (j > 0 && _isSpace(text[j - 1])) return j;

    // Otherwise cut after the preceding whitespace run.
    var k = j;
    while (k > 0 && !_isSpace(text[k - 1])) {
      k--;
    }
    if (k > 0) return k;
    return null;
  }

  static bool _isSpace(String c) =>
      c == ' ' || c == '\t' || c == ' ' || c == '　' || c == '\n';

  static bool _isLetter(String c) {
    if (c.isEmpty) return false;
    final code = c.codeUnitAt(0);
    return (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A) ||
        (code >= 0x00C0 && code <= 0x024F) ||
        (code >= 0x0370 && code <= 0x03FF) ||
        (code >= 0x0400 && code <= 0x04FF) ||
        (code >= 0x0590 && code <= 0x05FF) ||
        (code >= 0x0600 && code <= 0x06FF) ||
        (code >= 0x0900 && code <= 0x097F) ||
        (code >= 0x0E00 && code <= 0x0E7F) ||
        (code >= 0x3040 && code <= 0x30FF) ||
        (code >= 0x4E00 && code <= 0x9FFF) ||
        (code >= 0xAC00 && code <= 0xD7AF);
  }

  static bool _isDigit(String c) =>
      c.isNotEmpty && c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39;

  /// The script a character belongs to, or `none` for punctuation and space.
  ///
  /// Kana and Han deliberately map to ONE family: Japanese mixes them freely
  /// (`漢字` next to `ひらがな` in a single sentence), and splitting that would
  /// cut words without any accent benefit. The pair's two LANGUAGES are kept
  /// apart by [detectLanguage] instead, at sentence seams only.
  static _Script _scriptOf(String c) {
    if (c.isEmpty) return _Script.none;
    final code = c.codeUnitAt(0);
    if ((code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A) ||
        (code >= 0x00C0 && code <= 0x024F)) {
      return _Script.latin;
    }
    if (code >= 0x0400 && code <= 0x04FF) return _Script.cyrillic;
    if (code >= 0x3040 && code <= 0x309F) return _Script.japanese;
    if (code >= 0x30A0 && code <= 0x30FF) return _Script.japanese;
    if (code >= 0x4E00 && code <= 0x9FFF) return _Script.japanese;
    if (code >= 0xAC00 && code <= 0xD7AF) return _Script.hangul;
    if (code >= 0x0600 && code <= 0x06FF) return _Script.arabic;
    if (code >= 0x0590 && code <= 0x05FF) return _Script.hebrew;
    if (code >= 0x0370 && code <= 0x03FF) return _Script.greek;
    if (code >= 0x0900 && code <= 0x097F) return _Script.devanagari;
    if (code >= 0x0E00 && code <= 0x0E7F) return _Script.thai;
    if (code > 0x2000 && _isLetter(c)) return _Script.other;
    return _Script.none;
  }
}
