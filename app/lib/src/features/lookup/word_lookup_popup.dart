// Yomitan-style word popup (Phase 11): the bubble shown above a tapped Japanese
// word with the word, its furigana, and its definitions. Plus a close button.
//
// Purely presentational: it receives a resolved [LookupResult] and renders it.
// Ruby segments come from `distributeFurigana` (each segment's reading stacks
// above its text, the whole-term fallback included).
library;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'dictionary_data.dart';
import 'japanese_text.dart';
import 'lookup_engine.dart';
import 'plain_entry.dart';

/// Max senses shown across all groups (Jitendex entries can have many).
const _maxSenses = 6;

/// The card's natural, unscaled size. Placement uses these directly at the
/// full-size scale; the widget keeps its own layout at this size so fonts,
/// padding and buttons all scale together instead of being cramped.
const kWordLookupPopupWidth = 260.0;
const kWordLookupPopupHeight = 300.0;

/// The card is shown at its original full size. [PopupPlacement.fitScale] may
/// reduce it only on a window too small to contain the whole card.
const kWordLookupPopupScale = 1.0;

class WordLookupPopup extends StatelessWidget {
  const WordLookupPopup({
    super.key,
    required this.result,
    this.width = kWordLookupPopupWidth,
    this.height = kWordLookupPopupHeight,
    this.onClose,
    this.onAddToDeck,
    this.onSpeak,
    this.alreadyInDeck = false,
  });

  final LookupResult result;
  final double width;
  final double height;
  final VoidCallback? onClose;
  final VoidCallback? onAddToDeck;
  final VoidCallback? onSpeak;
  final bool alreadyInDeck;

  /// Instant, self-contained card for the translation backend: a spinner while
  /// the request is in flight, and a small friendly message for a miss or when
  /// the device is offline. No definitions means no deck button.
  Widget _statusCard(ColorScheme cs) {
    final loading = result.presentation == LookupCardPresentation.loading;
    final icon = switch (result.presentation) {
      LookupCardPresentation.noDefinition => Icons.translate_outlined,
      LookupCardPresentation.error => Icons.cloud_off_outlined,
      _ => Icons.travel_explore_outlined,
    };
    final message = switch (result.presentation) {
      LookupCardPresentation.noDefinition =>
        'No definition for ${result.presentationDetail ?? 'this language'}',
      LookupCardPresentation.error =>
        result.presentationDetail ?? 'Could not reach the service',
      _ => 'Looking up…',
    };
    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(AppRadii.card),
      color: cs.surface,
      child: Container(
        width: width,
        height: height,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.card),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    result.source.isEmpty ? 'Lookup' : result.source,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                    ),
                  ),
                ),
                if (onClose != null)
                  InkWell(
                    onTap: onClose,
                    borderRadius: BorderRadius.circular(12),
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(Icons.close, size: 20),
                    ),
                  ),
              ],
            ),
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (loading)
                      SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: cs.primary,
                        ),
                      )
                    else
                      Icon(icon, size: 26, color: cs.onSurfaceVariant),
                    const SizedBox(height: 8),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (result.presentation != LookupCardPresentation.definition) {
      return _statusCard(cs);
    }
    final primary = result.primary;
    final segments = distributeFurigana(primary.expression, primary.reading);
    final groups = parseJitendexGroups(primary.glossary);
    final tags = primary.tagList;
    // A near match is a guess, and the learner has no other way to tell. Shown as
    // a banner above the entry, with the word that was tapped, because the whole
    // risk of this feature is that a confident-looking card is quietly wrong.
    final near = result.nearMatch;

    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(AppRadii.card),
      color: cs.surface,
      child: Container(
        width: width,
        height: height,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.card),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (near != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: cs.tertiaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'not in the dictionary — closest is '
                  '"${near.expression}" (${(near.score * 100).round()}%)',
                  style: TextStyle(fontSize: 11, color: cs.onTertiaryContainer),
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: _RubyRow(segments: segments, scheme: cs),
                ),
                if (onSpeak != null)
                  InkWell(
                    key: const ValueKey('speak-lookup-word'),
                    onTap: onSpeak,
                    borderRadius: BorderRadius.circular(12),
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(Icons.volume_up_rounded, size: 20),
                    ),
                  ),
                if (onClose != null)
                  InkWell(
                    onTap: onClose,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Icon(
                        Icons.close,
                        size: 20,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            // Scrollable body
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (groups.isNotEmpty)
                      _SensesBody(groups: groups, scheme: cs)
                    else
                      _PlainEntryBody(entry: primary, scheme: cs),
                    if (tags.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final t in tags.take(6))
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: cs.secondaryContainer.withValues(
                                  alpha: 0.7,
                                ),
                                borderRadius: BorderRadius.circular(
                                  AppRadii.compact,
                                ),
                              ),
                              child: Text(
                                t,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cs.onSecondaryContainer,
                                ),
                              ),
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
              WideAction(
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
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              header,
              style: TextStyle(
                fontSize: 12,
                fontStyle: FontStyle.italic,
                color: scheme.primary,
              ),
            ),
          ),
        );
      }
      for (final r in g.restrictions) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              r,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        );
      }
      for (final s in g.senses) {
        if (shown >= _maxSenses) break;
        shown++;
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '$shown. ${s.glosses.join(', ')}',
              style: TextStyle(
                fontSize: 15,
                height: 1.3,
                color: scheme.onSurface,
              ),
            ),
          ),
        );
        if (s.note != null) {
          widgets.add(
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                s.note!,
                style: TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  height: 1.3,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        }
        exampleJa ??= s.exampleJa;
        exampleEn ??= s.exampleEn;
      }
      if (g.variants.length > 1) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Also: ${g.variants.skip(1).join(', ')}',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        );
      }
    }
    if (exampleJa != null) {
      final ja = exampleJa;
      final en = exampleEn;
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '例 $ja',
            style: TextStyle(
              fontSize: 13,
              height: 1.35,
              color: scheme.onSurface,
            ),
          ),
        ),
      );
      if (en != null) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              en,
              style: TextStyle(
                fontSize: 13,
                fontStyle: FontStyle.italic,
                height: 1.3,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }
}

/// Body for a dictionary that ships plain text rather than structured content.
///
/// This replaced a renderer that handed the entry's raw text to a single `Text`
/// widget. The sloppiness was not a style choice — the source text carries its own
/// layout: blank lines separate blocks, leading spaces indent, and lines are
/// hard-wrapped at a fixed column. Rendering that verbatim reproduced the
/// dictionary's spacing decisions as visible gaps and ragged indents, and for the
/// longest entry in this archive — 227 lines, 11,341 characters — it produced a
/// wall.
///
/// So the entry is parsed once (see plain_entry.dart) and laid out here:
/// pronunciation on its own line, part-of-speech as a chip, senses numbered with
/// a hanging indent so wrapped lines align under the text rather than under the
/// number, and a cap with an honest count of what was left out.
class _PlainEntryBody extends StatelessWidget {
  const _PlainEntryBody({required this.entry, required this.scheme});

  final TermEntry entry;
  final ColorScheme scheme;

  /// Senses shown before the rest are summarised. Twelve is enough to be useful
  /// and short enough that the card is never a wall; entries run to 227 lines, so
  /// some cap is needed and a count of the remainder is better than silence.
  static const int _maxSenses = 12;

  @override
  Widget build(BuildContext context) {
    final cs = scheme;
    final glosses = entry.glossTexts;

    // The translation API supplies the part of speech as a labelled first
    // gloss ("pronoun:"). It is metadata, NOT a translation — leaving it in
    // the numbered list made users read "Meine = pronoun". Peel it off first.
    final posTags = <String>[];
    final senses = <String>[];
    for (final g in glosses) {
      if (_isPosGloss(g)) {
        posTags.add(g.substring(0, g.length - 1).trim());
      } else {
        senses.add(g);
      }
    }
    Widget tagged(Widget body) {
      if (posTags.isEmpty) return body;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [_posChips(posTags, cs), body],
      );
    }

    // Several glosses are several DEFINITIONS, not one formatted entry. Joining
    // them and parsing the result merged "cat" and "feline" into a single line and
    // lost the numbering — caught by the test that used to assert "1. cat".
    if (senses.length > 1) {
      return tagged(_flatList(senses, cs));
    }
    final parsed = parsePlainEntry(
      senses.isEmpty ? '' : senses.first,
      headword: entry.expression,
    );

    if (parsed.isEmpty) {
      return tagged(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '(no definition)',
            style: TextStyle(
              fontSize: 13,
              fontStyle: FontStyle.italic,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    final widgets = <Widget>[];

    // Pronunciation: its own line, muted, so it reads as metadata about the word
    // rather than as the first sense.
    final ipa = parsed.pronunciation;
    if (ipa != null && ipa.isNotEmpty) {
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          child: Text(
            '/ $ipa /',
            style: TextStyle(
              fontSize: 13,
              color: cs.onSurfaceVariant,
              letterSpacing: 0.2,
            ),
          ),
        ),
      );
    }

    // Part of speech as a chip, so `_n.` stops being something the reader has to
    // decode and becomes the label it was always meant to be.
    if (parsed.partOfSpeech.isNotEmpty) {
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final tag in parsed.partOfSpeech.take(6))
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    tag,
                    style: TextStyle(
                      fontSize: 11,
                      fontStyle: FontStyle.italic,
                      color: cs.onSecondaryContainer,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    // The header's own definition — for entries with no numbering at all, like
    // "adding machine", this is the entire meaning.
    final note = parsed.headerNote;
    if (note != null && note.isNotEmpty) {
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            note,
            style: TextStyle(fontSize: 15, height: 1.35, color: cs.onSurface),
          ),
        ),
      );
    }

    var shown = 0;
    for (final sense in parsed.senses) {
      if (shown >= _maxSenses) break;
      shown++;
      // A hanging indent: the number sits in its own column and the text wraps
      // aligned beneath it. Without this the second line of a long sense starts
      // under the digit, which is the single ugliest thing a numbered list can do.
      widgets.add(
        Padding(
          padding: EdgeInsets.only(
            top: shown == 1 ? 0 : 8,
            left: 4.0 + sense.depth * 12.0,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 22,
                child: Text(
                  sense.marker,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  sense.text,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.35,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final hidden = parsed.senses.length - shown;
    if (hidden > 0) {
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(top: 8, left: 4),
          child: Text(
            '+$hidden more ${hidden == 1 ? "sense" : "senses"}',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
      );
    }

    // Text that matched no pattern is shown rather than dropped. Losing a
    // definition is worse than showing one that looks plain.
    for (final raw in parsed.unstructured) {
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            raw,
            style: TextStyle(fontSize: 14, height: 1.35, color: cs.onSurface),
          ),
        ),
      );
    }

    return tagged(
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: widgets,
      ),
    );
  }

  /// True for a label like "pronoun:" that came from the translation API.
  /// Deliberately narrow: a real sense ending in a colon is unlikely, and a
  /// function-word label is short and made of letters, spaces and hyphens.
  static bool _isPosGloss(String text) {
    if (text.length < 3 || text.length > 28 || !text.endsWith(':'))
      return false;
    final label = text.substring(0, text.length - 1).trim();
    return RegExp(r'^[a-zA-Z][a-zA-Z \-]*$').hasMatch(label);
  }

  Widget _posChips(List<String> tags, ColorScheme cs) => Padding(
    padding: const EdgeInsets.only(bottom: 6, top: 2),
    child: Wrap(
      spacing: 8,
      children: [
        for (final tag in tags)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: cs.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              tag,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: cs.onSecondaryContainer,
              ),
            ),
          ),
      ],
    ),
  );

  /// One numbered row per gloss, for entries that ship several separate strings.
  Widget _flatList(List<String> glosses, ColorScheme cs) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < glosses.length && i < _maxSenses; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 8, left: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    '${i + 1}.',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    glosses[i],
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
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
