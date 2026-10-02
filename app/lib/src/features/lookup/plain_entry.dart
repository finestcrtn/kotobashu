// Parser for plain-text dictionary entries.
//
// The Japanese dictionary ships structured content and already renders well. This
// dictionary does not: its glossaries are one long pre-formatted text blob, and
// the popup used to hand that blob straight to a `Text` widget. Measured on the
// real archive, that means:
//
//   * 50,477 of 50,481 glosses contain newlines — essentially all of them;
//   * a median entry is 3 lines, the 90th percentile is 13, and the longest is
//     227 lines and 11,341 characters;
//   * blank lines are the block separator and leading spaces are the indent, so
//     every one of those spaces was rendered as layout the entry had already
//     decided and the widget then decided differently.
//
// The text is a real dictionary entry with real structure:
//
//     adding machine                 <- the headword, already the card's title
//       [ˈædɪŋməˌʃi:n] _n. арифмометр   <- pronunciation, POS, inline definition
//
//     study
//       [ˈstʌdɪ]                      <- no inline definition here
//         1. _n.                      <- a group whose only content is a POS tag
//           1) изучение, исследование  <- senses nested inside that group
//              (of); научные занятия
//              тщательно изучать        <- hard-wrapped, rejoined
//
// So senses nest, the nesting is marked by indentation rather than by anything in
// the text, and a line can carry a sense marker in the middle of it after a
// part-of-speech tag. This recovers all three. It never invents content: every
// field comes from a pattern in the text, and anything unrecognised is kept
// verbatim in [PlainEntry.unstructured] rather than dropped.
library;

/// One sense, at a nesting [depth] where 0 is the outermost.
class PlainSense {
  const PlainSense({
    required this.marker,
    required this.text,
    this.depth = 0,
  });

  /// The source's own marker — "1.", "2)", "*)" — kept so the dictionary's
  /// numbering is shown rather than silently replaced.
  final String marker;
  final String text;

  /// 0 for "1." at the outermost level, 1 for "1)" nested inside it.
  final int depth;

  bool get isEmpty => text.isEmpty;
}

/// A parsed entry, ready to render.
class PlainEntry {
  const PlainEntry({
    this.pronunciation,
    this.partOfSpeech = const <String>[],
    this.headerNote,
    this.senses = const <PlainSense>[],
    this.unstructured = const <String>[],
  });

  /// The `[ˈædɪŋməˌʃi:n]` run, extracted from the header.
  final String? pronunciation;

  /// Part-of-speech tags found in the header: `n.`, `pl.`, `a.`, `adv.`.
  final List<String> partOfSpeech;

  /// Definition text that sat in the header rather than in a numbered sense —
  /// which is the whole definition for entries like "adding machine", that have
  /// no numbering at all.
  final String? headerNote;

  final List<PlainSense> senses;

  /// Blocks that matched nothing, shown as-is so no text is ever lost.
  final List<String> unstructured;

  /// True when there is nothing at all to show.
  bool get isEmpty =>
      senses.isEmpty && unstructured.isEmpty && (headerNote?.isEmpty ?? true);

  /// The deepest nesting present, for deciding how far to indent.
  int get maxDepth =>
      senses.isEmpty ? 0 : senses.map((s) => s.depth).reduce((a, b) => a > b ? a : b);
}

/// A sense marker at the start of a line: "1)", "2.", "*)", "12)".
final RegExp _senseStart = RegExp(r'^(\s*)(\d{1,2}[).]|\*+)\s+');

/// A sense marker anywhere in a line, for "… _n. 1. изучение" where the first
/// sense shares a line with the header.
final RegExp _senseInline = RegExp(r'(?:^|\s)(\d{1,2}[).]|\*+)\s+');

final RegExp _ipa = RegExp(r'\[([^\]]+)\]');

/// A part-of-speech tag in the header: `n.`, `pl.`, `adv.`, `_лат.`, `_амер.`.
///
/// Any script, deliberately. Matching `[A-Za-z]` alone missed `_амер.` — the tag
/// for "American", written in Cyrillic, as this dictionary writes it — and left it
/// stranded in the middle of a Russian definition.
final RegExp _posMarker =
    RegExp(r'(?:^|\s)_?([^\s.,;:()\[\]]{1,6}\.)(?=\s|$)');

/// Part-of-speech tags that look like this but are not.
const Set<String> _notPos = {
  'e.g.', 'i.e.', 'etc.', 'cf.', 'vs.', 'no.', 'mr.', 'mrs.', 'dr.', 'st.',
};

/// Parses one plain-text entry.
///
/// [headword] is the term being looked up, so the leading line that merely repeats
/// it can be dropped instead of shown twice.
PlainEntry parsePlainEntry(String raw, {String? headword}) {
  if (raw.trim().isEmpty) return const PlainEntry();
  final lines = raw
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n')
      .toList();

  // The shallowest indent any non-blank line uses. Everything is measured against
  // it, because the headword itself sits at column 0 and everything else is
  // indented relative to it.
  var baseIndent = 1 << 20;
  for (final l in lines) {
    if (l.trim().isEmpty) continue;
    final n = l.length - l.trimLeft().length;
    if (n < baseIndent) baseIndent = n;
  }
  if (baseIndent == 1 << 20) baseIndent = 0;

  String? pronunciation;
  final pos = <String>[];
  final headerBuffer = StringBuffer();
  final senses = <PlainSense>[];
  final loose = <String>[];
  // The header's own remainder, kept apart from [loose]. These were once the same
  // list, and the constructor pulled the first element out to be the header note —
  // so a trailing paragraph got promoted to header metadata and never appeared as
  // its own block.
  String? headerNote;

  var headerDone = false;
  var minSenseIndent = 1 << 20;

  void closeHeader() {
    if (headerDone) return;
    headerDone = true;
    final header = _tidy(headerBuffer.toString());
    headerBuffer.clear();
    if (header.isEmpty) return;
    final ipa = _ipa.firstMatch(header);
    if (ipa != null && pronunciation == null) pronunciation = ipa.group(1);
    for (final m in _posMarker.allMatches(header)) {
      final tag = m.group(1)!;
      if (!_notPos.contains(tag.toLowerCase()) && !pos.contains(tag)) {
        pos.add(tag);
      }
    }
    var rest = header.replaceAll(_ipa, ' ').replaceAll(_posMarker, ' ');
    // Keep a note's own tag but drop the underscore that marks it as metadata:
    // `_лат.` is worth showing, as `лат.`.
    rest = rest.replaceAllMapped(
        RegExp(r'_([^\s.,;:]{1,6}\.)'), (m) => m.group(1)!);
    rest = _tidy(rest);
    if (rest.isNotEmpty &&
        !RegExp(r'^[\s()\[\],;]+$').hasMatch(rest) &&
        headerNote == null) {
      headerNote = rest;
    }
  }

  /// Adds a sense, dropping it when the body is only a part-of-speech tag.
  void addSense(String marker, String body, int indent) {
    // Some entries put the pronunciation on the first sense instead of the header
    // ("separate" does). Lift it, so the card shows it once, in one place.
    if (pronunciation == null) {
      final ipa = _ipa.firstMatch(_tidy(body));
      if (ipa != null) pronunciation = ipa.group(1);
    }
    final text = _stripPos(_tidy(body), pos);
    if (text.isEmpty) return;
    final depth = ((indent - minSenseIndent) ~/ 2).clamp(0, 4);
    for (final existing in senses) {
      if (existing.marker == marker && existing.text == text) return;
    }
    senses.add(PlainSense(marker: marker, text: text, depth: depth));
  }

  for (final line in lines) {
    // A blank line ends the header. It has to: a blank line is this format's block
    // separator, and without this the header swallowed every paragraph that
    // followed it, so trailing prose was mislabelled as part of the pronunciation
    // line instead of being shown as its own block.
    if (line.trim().isEmpty) {
      if (headerBuffer.isNotEmpty) closeHeader();
      continue;
    }
    final indent = line.length - line.trimLeft().length;
    final trimmed = line.trim();

    // The entry's own headword, repeated from the dictionary listing — and
    // sometimes repeated in a second case on its own line ("A" then "a"). The
    // card already shows it in large type, so every such line goes.
    if (!headerDone &&
        headword != null &&
        trimmed.toLowerCase() == headword.toLowerCase()) {
      continue;
    }

    final start = _senseStart.firstMatch(line);
    if (start != null) {
      closeHeader();
      if (indent < minSenseIndent) minSenseIndent = indent;
      addSense(start.group(2)!, line.substring(start.end), indent);
      continue;
    }

    if (headerDone) {
      // A continuation of the sense above: the archive hard-wraps at a fixed
      // column and indents the overflow. Rejoined with a space, not dropped.
      if (senses.isNotEmpty) {
        final last = senses.removeLast();
        final joined = _tidy('${last.text} $trimmed');
        final updated = PlainSense(
          marker: last.marker,
          text: _stripPos(joined, pos),
          depth: last.depth,
        );
        if (updated.text.isNotEmpty) senses.add(updated);
      } else {
        loose.add(trimmed);
      }
      continue;
    }

    // Still in the header. A sense marker part-way along means the header and the
    // first sense share a line, which this archive does.
    final inline = _senseInline.firstMatch(trimmed);
    if (inline != null && pos.isNotEmpty) {
      headerBuffer.write(' ${trimmed.substring(0, inline.start)}');
      closeHeader();
      if (indent < minSenseIndent) minSenseIndent = indent;
      addSense(inline.group(1)!, trimmed.substring(inline.end), indent);
      continue;
    }
    headerBuffer.write(' $trimmed');
  }
  closeHeader();

  return PlainEntry(
    pronunciation: pronunciation,
    partOfSpeech: pos,
    headerNote: headerNote,
    senses: senses,
    unstructured: _groupEquivalents(loose),
  );
}

/// Whether [a] and [b] are written in the same script.
///
/// Used to tell a list of equivalents — several words in one language — from the
/// next definition, which is in the other one. That distinction is the whole
/// reason a bilingual entry can be laid out without hardcoding its shape: "хотеть",
/// "захотеть" and "желать" sit together as one answer, and "to desire" above them
/// is the gloss, with no marker saying so.
bool _sameScript(String a, String b) {
  String? scriptOf(String s) {
    for (final r in s.runes) {
      if (r < 0x80) return 'latin';
      if (r >= 0x0400 && r <= 0x04FF) return 'cyrillic';
      if (r >= 0x3040 && r <= 0x30FF) return 'kana';
      if (r >= 0x4E00 && r <= 0x9FFF) return 'han';
      return 'other';
    }
    return null;
  }

  final sa = scriptOf(a);
  return sa != null && sa == scriptOf(b);
}

/// A long enough line is a definition in its own right, not an equivalent.
const int _equivalentMaxChars = 48;

/// Folds runs of short same-script lines into one list.
///
/// Without it, an entry with four Russian equivalents renders as four sparse
/// paragraphs, which reads as four separate things said about the word. The script
/// check is what keeps the folding honest: it never merges across a language
/// boundary, so a new definition always starts a new line.
List<String> _groupEquivalents(List<String> blocks) {
  final out = <String>[];
  var group = <String>[];
  void flush() {
    if (group.isNotEmpty) {
      out.add(group.join(' · '));
      group = <String>[];
    }
  }

  for (final b in blocks) {
    final isEquivalent = b.length <= _equivalentMaxChars &&
        !RegExp(r'[.!?]$').hasMatch(b) &&
        !b.contains(': ');
    if (isEquivalent && group.isNotEmpty && _sameScript(group.last, b)) {
      group.add(b);
      continue;
    }
    flush();
    if (isEquivalent) {
      group.add(b);
    } else {
      out.add(b);
    }
  }
  flush();
  return out;
}

/// A metadata tag: an underscore then a short word and a full stop.
///
/// Script-agnostic on purpose. An earlier version of this matched `[A-Za-z]` and
/// so missed `_амер.` — "American" written in Cyrillic, which is how this
/// dictionary writes it — leaving the tag sitting in the middle of a Russian
/// definition. The leading underscore is what makes it safe: in this corpus an
/// underscore marks metadata, never a word.
///
/// The group is CAPTURING on purpose. An earlier version used `(?:^|\s)` and the
/// replacement `r'$1'` was emitted into the text verbatim, so senses read
/// "$1апостериорный" — a substitution bug that looks like corrupted data.
///
/// The trailing separator is matched with a LOOKAHEAD rather than consumed. It
/// was `\s*`, which ate the space after the tag — so in "_n. _a. two tags" the
/// first match consumed "_n. " including the space, the scan resumed at "_a.", and
/// that had neither a leading space nor the start of the string to match against.
/// Only the first tag was ever removed. A lookahead leaves the separator for the
/// next match.
final RegExp _tagAnywhere =
    RegExp(r'(^|\s)_[^\s.,;:]{1,6}\.(?=[\s)\]}]|$)');

/// Removes metadata tags from a sense, so `1. _n. изучение` reads as "изучение"
/// rather than repeating a tag, and so a group whose entire body is a tag (`1.
/// _n.`) collapses to nothing and disappears instead of showing an empty row.
String _stripPos(String text, List<String> known) {
  var out = text;
  for (final tag in known) {
    final re = RegExp('(^|\\s)_?${RegExp.escape(tag)}\\s+');
    out = out.replaceAllMapped(re, (m) => m.group(1) ?? '');
  }
  out = out.replaceAllMapped(_tagAnywhere, (m) => m.group(1) ?? '');
  // A pronunciation inside a sense is header information, not sense text.
  out = out.replaceAll(_ipa, ' ');
  return _tidy(out);
}

/// Collapses the whitespace the entry uses for its own layout.
///
/// Trailing and doubled spaces come from fixed-column wrapping upstream, and
/// rendering them is precisely the sloppiness being removed.
String _tidy(String s) => s
    .replaceAll(RegExp(r'[ \t]+'), ' ')
    .replaceAllMapped(
        RegExp(r'\s+([,;:.!?)])'), (m) => m.group(1)!)
    .replaceAllMapped(RegExp(r'([(\[])\s+'), (m) => m.group(1)!)
    .replaceAll(RegExp(r'^\s+|\s+$'), '')
    .trim();