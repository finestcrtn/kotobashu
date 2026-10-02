// Yomitan-style word popup (Phase 11): the bubble shown above a tapped Japanese
// word with the word, its furigana, and its definitions. Plus a close button.
//
// Purely presentational: it receives a resolved [LookupResult] and renders it.
// Ruby segments come from `distributeFurigana` (each segment's reading stacks
// above its text, the whole-term fallback included).
library;

import 'package:flutter/material.dart';

import 'dictionary_data.dart';
import 'japanese_text.dart';
import 'lookup_engine.dart';

/// Max senses shown across all groups (Jitendex entries can have many).
const _maxSenses = 6;

class WordLookupPopup extends StatelessWidget {
  const WordLookupPopup({
    super.key,
    required this.result,
    this.width = 260,
    this.height = 300,
    this.onClose,
    this.onAddToDeck,
    this.alreadyInDeck = false,
  });

  final LookupResult result;
  final double width;
  final double height;
  final VoidCallback? onClose;
  final VoidCallback? onAddToDeck;
  final bool alreadyInDeck;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final primary = result.primary;
    final segments = distributeFurigana(primary.expression, primary.reading);
    final groups = parseJitendexGroups(primary.glossary);
    final tags = primary.tagList;
    // A near match is a guess, and the learner has no other way to tell. Shown as
    // a banner above the entry, with the word that was tapped, because the whole
    // risk of this feature is that a confident-looking card is quietly wrong.
    final near = result.nearMatch;

    return Material(
      elevation: 12,
      borderRadius: BorderRadius.circular(14),
      color: cs.surfaceContainerHighest,
      child: Container(
        width: width,
        height: height,
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.outline.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (near != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: cs.tertiaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'not in the dictionary — closest is '
                  '"${near.expression}" (${(near.score * 100).round()}%)',
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onTertiaryContainer,
                  ),
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: _RubyRow(segments: segments, scheme: cs),
                ),
                if (onClose != null)
                  InkWell(
                    onTap: onClose,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.close, size: 18, color: cs.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            // Scrollable body
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (groups.isNotEmpty)
                      _SensesBody(groups: groups, scheme: cs)
                    else
                      _FlatDefsBody(entry: primary, scheme: cs),
                    if (tags.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: [
                          for (final t in tags.take(6))
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: cs.secondaryContainer.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Text(t, style: TextStyle(fontSize: 11, color: cs.onSecondaryContainer)),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (onAddToDeck != null || alreadyInDeck) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: alreadyInDeck
                    ? OutlinedButton.icon(
                        onPressed: null,
                        icon: const Icon(Icons.check, size: 16),
                        label: const Text('In deck ✓'),
                      )
                    : FilledButton.icon(
                        onPressed: onAddToDeck,
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Add to deck'),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Structured Jitendex rendering: POS label → numbered senses (glosses joined
/// with ", ") → note → first example sentence → variant spellings.
class _SensesBody extends StatelessWidget {
  const _SensesBody({required this.groups, required this.scheme});
  final List<JitendexSenseGroup> groups;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    var shown = 0;
    String? exampleJa;
    String? exampleEn;
    final widgets = <Widget>[];
    for (final g in groups) {
      final header = [
        if (g.posLabel.isNotEmpty) g.posLabel,
        ...g.misc,
      ].join(' · ');
      if (header.isNotEmpty) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            header,
            style: TextStyle(
              fontSize: 12,
              fontStyle: FontStyle.italic,
              color: scheme.primary,
            ),
          ),
        ));
      }
      for (final r in g.restrictions) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Text(
            r,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ));
      }
      for (final s in g.senses) {
        if (shown >= _maxSenses) break;
        shown++;
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            '$shown. ${s.glosses.join(', ')}',
            style: TextStyle(
              fontSize: 15,
              height: 1.3,
              color: scheme.onSurface,
            ),
          ),
        ));
        if (s.note != null) {
          widgets.add(Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              s.note!,
              style: TextStyle(
                fontSize: 12,
                fontStyle: FontStyle.italic,
                height: 1.3,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ));
        }
        exampleJa ??= s.exampleJa;
        exampleEn ??= s.exampleEn;
      }
      if (g.variants.length > 1) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'Also: ${g.variants.skip(1).join(', ')}',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ));
      }
    }
    if (exampleJa != null) {
      final ja = exampleJa;
      final en = exampleEn;
      widgets.add(Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          '例 $ja',
          style: TextStyle(
              fontSize: 13, height: 1.35, color: scheme.onSurface),
        ),
      ));
      if (en != null) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Text(
            en,
            style: TextStyle(
                fontSize: 12.5,
                fontStyle: FontStyle.italic,
                height: 1.3,
                color: scheme.onSurfaceVariant),
          ),
        ));
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }
}

/// Fallback for non-Jitendex glossaries (plain strings, text objects):
/// the old flat numbered list.
class _FlatDefsBody extends StatelessWidget {
  const _FlatDefsBody({required this.entry, required this.scheme});
  final TermEntry entry;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final defs = entry.glossTexts;
    if (defs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text('(no definition)',
            style: TextStyle(
                fontSize: 13,
                fontStyle: FontStyle.italic,
                color: scheme.onSurfaceVariant)),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < defs.length && i < 8; i++)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              defs.length == 1 ? defs[0] : '${i + 1}. ${defs[i]}',
              style: TextStyle(
                fontSize: 15,
                height: 1.3,
                color: scheme.onSurface,
              ),
            ),
          ),
      ],
    );
  }
}

/// A horizontal row of ruby pairs: each segment shows its reading ABOVE its
/// text, centered. Handles the whole-term single-segment case (one column).
class _RubyRow extends StatelessWidget {
  const _RubyRow({required this.segments, required this.scheme});
  final List<FuriganaSegment> segments;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final s in segments)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.reading,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.1,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  s.text,
                  style: TextStyle(
                    fontSize: 24,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}