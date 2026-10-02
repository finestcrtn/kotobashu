// Yomitan-format dictionary models + parsers (Phase 11).
//
// A v3 Yomitan term row is EXACTLY 8 positional fields:
//   [expression, reading, definitionTags, rules, score, glossary, sequence, termTags]
// verified against the Yomitan repo schema (dictionary-term-bank-v3-schema.json:
// `minItems: 8, maxItems: 8`) and the real JMnedict [2026-09-25] build (every row
// is 8 fields). Glossary elements are one of: a plain string, {type:text},
// {type:structured-content} (recursive content tree), {type:image}, or a
// 2-element dictionary-authored deinflection pair [baseTerm, [rule, ...]].
//
// The glossary is kept as its original JSON in storage and parsed at the UI
// boundary into the sealed [Gloss] union below.
library;

/// A single definition inside a term's glossary.
sealed class Gloss {
  const Gloss();
}

/// Plain-text definition — either a bare string or `{type:"text"}`.
class TextGloss extends Gloss {
  const TextGloss(this.text);
  final String text;
}

/// An image entry (`{type:"image", path: ...}`). `path` points at a file in
/// the dictionary archive (not rendered in phase one).
class ImageGloss extends Gloss {
  const ImageGloss(this.path, this.raw);
  final String path;
  final Map<String, dynamic> raw;
}

/// Structured content (`{type:"structured-content"}`). [raw] is the content
/// node tree; phase one flattens it to text via [plainText].
class StructuredGloss extends Gloss {
  const StructuredGloss(this.raw);
  final Object raw;

  /// Flattens the recursive content tree to plain text: strings are text,
  /// arrays are concatenated children, objects are tag nodes whose content is
  /// concatenated (newline for `br`/`tr`). Never renders raw HTML — the tag
  /// vocabulary is closed and small.
  String get plainText => _flatten(raw).trim();

  /// Tags that start a new line when flattened.
  ///
  /// Everything else was concatenated with NOTHING between it, which is right for
  /// inline tags like `span` and `b` and wrong for block ones. A dictionary using
  /// the Yomitan structured-content layout —
  ///
  ///     div[data-content=sense-label]  "to desire"
  ///     ul[data-content=glossary] > li  "хотеть"
  ///
  /// flattened to `to desireхотеть`, two languages fused into one unreadable word.
  /// Nothing about that is the dictionary's fault: the tree says these are
  /// separate blocks, and dropping the boundary destroyed information the
  /// dictionary had provided.
  static const Set<String> _blockTags = {
    'div', 'p', 'li', 'ul', 'ol', 'blockquote', 'section', 'table', 'tr',
  };

  static String _flatten(Object? node) {
    if (node is String) return node;
    if (node is List) {
      final parts = node.map(_flatten).where((s) => s.isNotEmpty).toList();
      return parts.join();
    }
    if (node is Map) {
      final tag = node['tag'];
      final content = _flatten(node['content']);
      if (tag == 'br') return '\n';
      if (tag is String && _blockTags.contains(tag)) return '\n$content';
      return content;
    }
    return '';
  }
}

/// Dictionary-authored deinflection (`[baseTerm, [rule, ...]]` in the glossary
/// slot): the dictionary asserts this inflected surface maps to [baseTerm]
/// through [rules]. This is per-dictionary, pre-validated data — nearly free to
/// support, no rule engine needed.
class DeinflectionGloss extends Gloss {
  const DeinflectionGloss(this.baseTerm, this.rules);
  final String baseTerm;
  final List<String> rules;
}

/// A single Jitendex sense: English glosses plus optional note and example.
class JitendexSense {
  const JitendexSense({
    required this.glosses,
    this.note,
    this.exampleJa,
    this.exampleEn,
  });
  final List<String> glosses;
  final String? note;
  final String? exampleJa;
  final String? exampleEn;
}

/// One part-of-speech block: `adjective (keiyoushi)` → its numbered senses.
class JitendexSenseGroup {
  const JitendexSenseGroup({
    required this.posLabel,
    required this.posTitle,
    required this.senses,
    this.misc = const [],
    this.restrictions = const [],
    this.variants = const [],
  });
  final String posLabel;
  final String posTitle;
  final List<JitendexSense> senses;

  /// Secondary tags (`familiar`, `abbr.`, `honorific` … from `misc-info`).
  final List<String> misc;

  /// Unmarked restriction spans (〔君 only〕 …).
  final List<String> restrictions;

  /// Alternate spellings from the forms table (旧い, 故い …).
  final List<String> variants;
}

/// Extracts display text from a structured-content node: strings pass
/// through, arrays concatenate WITHOUT separators (Japanese fragments must
/// never gain spaces: ケンが + 使 + っている), `rt`/`rp` (ruby readings and
/// their fallback parens) are dropped, `br` becomes a newline.
String jitendexText(Object? node) {
  if (node is String) return node;
  if (node is List) return node.map(jitendexText).join();
  if (node is Map) {
    final tag = node['tag'];
    if (tag == 'rt' || tag == 'rp') return '';
    if (tag == 'br') return '\n';
    return jitendexText(node['content']);
  }
  return '';
}

/// Normalizes extracted text: trims, collapses horizontal whitespace runs
/// (English gloss fragments), never inserts spaces into Japanese.
String _clean(String t) => t.replaceAll(RegExp(r'[ \t\u00a0]+'), ' ').trim();

String? _nonEmpty(String t) {
  final c = _clean(t);
  return c.isEmpty ? null : c;
}

/// `data.content` marker on a tag node (e.g. `sense-group`, `glossary`).
String? _marker(Object? node) {
  if (node is Map && node['data'] is Map) {
    final c = (node['data'] as Map)['content'];
    return c is String ? c : null;
  }
  return null;
}

List<Object?> _kids(Object? node) {
  // Yomitan content is usually an array but MAY be a single node or string
  // (Jitendex wraps the example-sentence box content in a bare object).
  if (node is Map) {
    final c = node['content'];
    if (c is List) return c.cast<Object?>();
    if (c is Map || c is String) return [c];
  }
  return const [];
}

/// Parses Jitendex `structured-content` glossaries into sense groups.
/// Returns [] when nothing Jitendex-shaped is found (caller falls back to
/// the flat [StructuredGloss.plainText] rendering).
List<JitendexSenseGroup> parseJitendexGroups(List<Gloss> glossary) {
  final out = <JitendexSenseGroup>[];
  for (final g in glossary) {
    if (g is! StructuredGloss) continue;
    _collectGroups(g.raw, out);
  }
  return out;
}

void _collectGroups(Object? node, List<JitendexSenseGroup> out) {
  if (node is List) {
    for (final ch in node) {
      _collectGroups(ch, out);
    }
    return;
  }
  if (node is! Map) return;
  switch (_marker(node)) {
    case 'sense-groups':
      _collectSenseGroups(node, out);
      return;
    case 'sense-group':
      // Bare group without a sense-groups wrapper (アニメ-style entries).
      out.add(_parseSenseGroup(node, const []));
      return;
    case 'forms':
      // Bare forms table: attach to the last group when it has none.
      final v = _parseVariants(node);
      if (v.isNotEmpty && out.isNotEmpty && out.last.variants.isEmpty) {
        final last = out.removeLast();
        out.add(JitendexSenseGroup(
          posLabel: last.posLabel,
          posTitle: last.posTitle,
          senses: last.senses,
          misc: last.misc,
          restrictions: last.restrictions,
          variants: v,
        ));
      }
      return;
  }
  for (final ch in _kids(node)) {
    _collectGroups(ch, out);
  }
}

void _collectSenseGroups(Map node, List<JitendexSenseGroup> out) {
  List<String> pendingVariants = const [];
  for (final li in _kids(node)) {
    // Jitendex uses `li` AND `div` for groups (君/アニメ use divs).
    if (li is! Map) continue;
    switch (_marker(li)) {
      case 'sense-group':
        out.add(_parseSenseGroup(li, pendingVariants));
        pendingVariants = const [];
      case 'forms':
        // Forms table follows its sense group(s); attach the spellings to
        // the group just parsed (or hold for the next one).
        final v = _parseVariants(li);
        if (out.isNotEmpty && out.last.variants.isEmpty) {
          final last = out.removeLast();
          out.add(JitendexSenseGroup(
            posLabel: last.posLabel,
            posTitle: last.posTitle,
            senses: last.senses,
            misc: last.misc,
            restrictions: last.restrictions,
            variants: v,
          ));
        } else {
          pendingVariants = v;
        }
    }
  }
}

JitendexSenseGroup _parseSenseGroup(Map li, List<String> variants) {
  var label = '';
  var title = '';
  final misc = <String>[];
  final restrictions = <String>[];
  final senses = <JitendexSense>[];
  for (final ch in _kids(li)) {
    if (ch is! Map) continue;
    // Senses come as `ol > li` (numbered, 古い-style) OR as a direct
    // `div[data.content == sense]` child (single-sense entries like 君/アニメ).
    if (ch['tag'] == 'ol') {
      for (final s in _kids(ch)) {
        if (s is Map && s['tag'] == 'li') {
          final sense = _parseSense(s);
          if (sense != null) senses.add(sense);
        }
      }
    } else if (_marker(ch) == 'sense') {
      final sense = _parseSense(ch);
      if (sense != null) senses.add(sense);
    } else if (ch['tag'] == 'span' &&
        _marker(ch) == 'part-of-speech-info') {
      label = _clean(jitendexText(ch['content']));
      final t = ch['title'];
      if (t is String) title = t.trim();
    } else if (ch['tag'] == 'span' && _marker(ch) == 'misc-info') {
      final t = _nonEmpty(jitendexText(ch['content']));
      if (t != null) misc.add(t);
    } else if (ch['tag'] == 'span' && _marker(ch) == null) {
      // Restriction note (〔君 only〕 …) — unmarked direct span child.
      final t = _nonEmpty(jitendexText(ch['content']));
      if (t != null) restrictions.add(t);
    }
  }
  return JitendexSenseGroup(
    posLabel: label,
    posTitle: title,
    senses: senses,
    misc: misc,
    restrictions: restrictions,
    variants: variants,
  );
}

/// Parses one `li[data.content == sense]` (accepts any `li`): the glossary
/// `ul` gives the English glosses; the `extra-info` div gives the note and
/// the example sentence pair. Returns null when the item has no glosses.
JitendexSense? _parseSense(Map li) {
  final glosses = <String>[];
  String? note;
  String? exampleJa;
  String? exampleEn;
  for (final ch in _kids(li)) {
    if (ch is! Map) continue;
    if ((ch['tag'] == 'ul' && _marker(ch) == 'glossary') ||
        (ch['tag'] == 'ol' && _marker(ch) == 'glossary')) {
      for (final g in _kids(ch)) {
        if (g is Map && g['tag'] == 'li') {
          final t = _nonEmpty(jitendexText(g['content']));
          if (t != null) glosses.add(t);
        }
      }
    } else if (ch['tag'] == 'div' && _marker(ch) == 'extra-info') {
      for (final box in _kids(ch)) {
        if (box is! Map) continue;
        if (_marker(box) == 'sense-note') {
          String? label;
          String? body;
          for (final part in _kids(box)) {
            if (part is! Map) continue;
            switch (_marker(part)) {
              case 'sense-note-label':
                label = _nonEmpty(jitendexText(part['content']));
              case 'sense-note-content':
                body = _nonEmpty(jitendexText(part['content']));
            }
          }
          if (body != null) {
            note = (label != null && label.isNotEmpty) ? '$label: $body' : body;
          }
        } else {
          // Example-sentence box: find the JA/EN pair by marker anywhere
          // inside (a/b divs, possibly nested).
          final ja = _findByMarker(box, 'example-sentence-a');
          final en = _findByMarker(box, 'example-sentence-b');
          if (ja != null) exampleJa ??= _nonEmpty(jitendexText(ja));
          if (en != null) exampleEn ??= _nonEmpty(jitendexText(en));
        }
      }
    }
  }
  if (glosses.isEmpty) return null;
  return JitendexSense(
    glosses: glosses,
    note: note,
    exampleJa: exampleJa,
    exampleEn: exampleEn,
  );
}

/// Depth-first search for the CONTENT of the first node with [marker].
Object? _findByMarker(Object? node, String marker) {
  if (node is Map) {
    if (_marker(node) == marker) return node['content'];
    for (final ch in _kids(node)) {
      final found = _findByMarker(ch, marker);
      if (found != null) return found;
    }
  } else if (node is List) {
    for (final ch in node) {
      final found = _findByMarker(ch, marker);
      if (found != null) return found;
    }
  }
  return null;
}

/// Alternate spellings from a forms `li`: ONLY the `forms-header-row`'s
/// non-empty `th` cells. Other rows hold readings (first `th`) and priority
/// markers (`td`), and some tables start with a sense-number row (`＊`, ①②…)
/// that must never leak into the spellings.
List<String> _parseVariants(Map li) {
  final out = <String>[];
  final table = _findFirst(li, 'table');
  if (table is! Map) return out;
  for (final tr in _kids(table)) {
    if (tr is! Map ||
        tr['tag'] != 'tr' ||
        _marker(tr) != 'forms-header-row') {
      continue;
    }
    for (final cell in _kids(tr)) {
      if (cell is Map && cell['tag'] == 'th') {
        final t = _nonEmpty(jitendexText(cell['content']));
        if (t != null && !_isFormMarker(t)) out.add(t);
      }
    }
    break; // exactly one header row
  }
  return out;
}

/// Sense-number / priority markers that appear as table cells (＊, ①②…).
bool _isFormMarker(String t) =>
    RegExp(r'^[＊*①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳]+$').hasMatch(t);

/// Depth-first search for the first node with the given tag.
Object? _findFirst(Object? node, String tag) {
  if (node is Map) {
    if (node['tag'] == tag) return node;
    for (final ch in _kids(node)) {
      final found = _findFirst(ch, tag);
      if (found != null) return found;
    }
  } else if (node is List) {
    for (final ch in node) {
      final found = _findFirst(ch, tag);
      if (found != null) return found;
    }
  }
  return null;
}

/// One parsed v3 term-row (the 8 positional fields).
class TermEntry {
  const TermEntry({
    required this.expression,
    required this.reading,
    required this.definitionTags,
    required this.rules,
    required this.score,
    required this.glossary,
    required this.sequence,
    required this.termTags,
    this.dictionary = '',
  });

  /// Position 0 — the term's surface text.
  final String expression;

  /// Position 1 — reading; normalized to [expression] when the bank left it
  /// empty (Yomitan does this at import time).
  final String reading;

  /// Position 2 — space-separated tags for the definitions (presentation).
  final String definitionTags;

  /// Position 3 — space-separated inflection rule IDs (matches deinflection).
  final String rules;

  /// Position 4 — popularity score (higher = more frequent / preferred).
  final double score;

  /// Position 5 — definitions.
  final List<Gloss> glossary;

  /// Position 6 — grouping sequence number (equal values group together).
  final int sequence;

  /// Position 7 — space-separated tags for the term itself.
  final String termTags;

  /// Which dictionary this row came from ('' when not stored per-dictionary).
  final String dictionary;

  /// The definition tags split into a display list.
  List<String> get tagList => definitionTags.trim().isEmpty
      ? const []
      : definitionTags.split(RegExp(r'\s+'));

  /// Plain-text definitions (structured content flattened), for rendering.
  List<String> get glossTexts => [
        for (final g in glossary)
          switch (g) {
            TextGloss t => t.text,
            StructuredGloss s => s.plainText,
            ImageGloss() => '',
            DeinflectionGloss d => d.baseTerm,
          },
      ].where((t) => t.isNotEmpty).toList();

  /// A human-readable one-line rendering (used by the headless probe tool and
  /// tests): expression / reading · def.1 | def.2 …
  String get summary {
    final defs = glossTexts.isEmpty ? '(no gloss)' : glossTexts.join(' | ');
    return '$expression / $reading · $defs';
  }

  /// Parses one v3 row. Returns null when the row does not have the 8-field
  /// contract, so a single malformed bank never aborts the whole import.
  static TermEntry? tryParse(List<dynamic> row, {String dictionary = ''}) {
    if (row.length != 8 || row[0] is! String || row[1] is! String) return null;
    final expression = row[0] as String;
    var reading = row[1] as String;
    if (reading.isEmpty) reading = expression; // Yomitan import normalization.
    final glossary = <Gloss>[];
    if (row[5] is List) {
      for (final raw in (row[5] as List)) {
        final g = parseGloss(raw);
        if (g != null) glossary.add(g);
      }
    }
    return TermEntry(
      expression: expression,
      reading: reading,
      definitionTags: row[2] is String ? row[2] as String : '',
      rules: row[3] is String ? row[3] as String : '',
      score: row[4] is num ? (row[4] as num).toDouble() : 0,
      glossary: glossary,
      sequence: row[6] is num ? (row[6] as num).toInt() : 0,
      termTags: row[7] is String ? row[7] as String : '',
      dictionary: dictionary,
    );
  }

  static Gloss? parseGloss(Object? raw) {
    if (raw is String) return TextGloss(raw);
    if (raw is List && raw.length == 2 && raw[0] is String && raw[1] is List) {
      return DeinflectionGloss(raw[0] as String,
          [for (final r in raw[1] as List) r.toString()]);
    }
    if (raw is Map) {
      switch (raw['type']) {
        case 'text':
          final t = raw['text'];
          return t is String ? TextGloss(t) : null;
        case 'structured-content':
          return StructuredGloss(raw['content'] ?? '');
        case 'image':
          final p = raw['path'];
          return p is String
              ? ImageGloss(p, Map<String, dynamic>.from(raw))
              : null;
      }
    }
    return null;
  }
}

/// Metadata summary of an imported dictionary (from `index.json` + counts).
class DictionaryInfo {
  const DictionaryInfo({
    required this.title,
    required this.revision,
    required this.format,
    required this.termCount,
    required this.tagCount,
  });

  final String title;
  final String revision;
  final int format;
  final int termCount;
  final int tagCount;

  @override
  String toString() =>
      '$title (format $format, rev $revision) — $termCount terms, $tagCount tags';
}

/// One rewrite step from a rule a dictionary declares (`transforms.json`).
class TransformStep {
  const TransformStep({
    required this.side,
    required this.pattern,
    required this.replace,
  });

  /// `prefix` or `suffix`.
  final String side;
  final String pattern;
  final String replace;
}

/// A named group of rule names, in the order they must be tried.
class DeclaredTransform {
  const DeclaredTransform({required this.name, required this.rules});

  final String name;
  final List<String> rules;
}
