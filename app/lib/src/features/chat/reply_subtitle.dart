import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../lookup/lookup_engine.dart';
import '../lookup/word_resolver.dart';
import 'lookable_text.dart';

/// Main-page reply bubble: shows the finished reply as wrapped, readable text
/// (all sentences joined) inside a white rounded card.
///
/// Data-driven and self-contained: it receives plain sentences, renders them
/// joined as one block, and grows/centers them in the available vertical
/// space. It never calls into the brain, TTS or STT — purely presentational.
///
/// - **Size:** the card has a [minHeight] but grows with content; the column
///   is narrower than the full width and centered.
/// - **Text:** one continuous wrapped block (movie-subtitle paging was removed
///   in Phase 10 — the user wants the full reply readable, not one sentence
///   at a time). A translated reply arrives as a single-element list and
///   renders the same way.
/// - **Interaction (Phase 11a):** when [lookupEngine] is provided the text
///   becomes tap-aware. The pixel→character→word mapping lives in
///   [LookableText], shared with the user bubble and the full message list, so
///   every tappable text in the app resolves identically.
class ReplySubtitles extends StatefulWidget {
  const ReplySubtitles({
    super.key,
    required this.sentences,
    this.maxWidth,
    this.fontSize = 22,
    this.minHeight = 110,
    this.lookupEngine,
    this.onLookup,
    this.onMissedTap,
    this.onLookupPending,
  });

  /// Sentences of the reply, joined with no separator for display. A
  /// translated reply passes a single-element list with the full English text.
  final List<String> sentences;

  /// Optional cap for the centered column (narrower than the page).
  final double? maxWidth;

  /// Base text size. 1.5× the previous 15 pt (Phase 10 correction).
  final double fontSize;

  /// Minimum card height; the card grows when the text wraps beyond it.
  final double minHeight;

  /// When set, the text becomes tap-aware (word lookup).
  final WordResolver? lookupEngine;

  /// Fired on a clean tap that resolved a word: the resolved [LookupResult],
  /// the word's bounding rect in GLOBAL coordinates (popup anchoring), the
  /// tap's GLOBAL position (lets the host ignore taps that land on UI it drew
  /// over the card, e.g. the open popup itself), and the full bubble text
  /// (for SRS context sentence extraction).
  final void Function(
    LookupResult result,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )?
  onLookup;

  /// Fired on a clean tap that resolved nothing (dismiss any open popup).
  final VoidCallback? onMissedTap;
  final void Function(
    String word,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )?
  onLookupPending;

  @override
  State<ReplySubtitles> createState() => _ReplySubtitlesState();
}

class _ReplySubtitlesState extends State<ReplySubtitles> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = widget.sentences.join('');

    if (text.trim().isEmpty) {
      return SizedBox(height: widget.minHeight);
    }

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: widget.minHeight),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: widget.maxWidth ?? double.infinity,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadii.feature),
                border: Border.all(color: cs.outlineVariant),
                boxShadow: [
                  // Two layers: a tight contact shadow for the "lifted card"
                  // edge plus a wide soft ambient one. A single 6% layer was
                  // effectively invisible against the near-white page.
                  BoxShadow(
                    color: cs.shadow.withValues(alpha: 0.12),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                  BoxShadow(
                    color: cs.shadow.withValues(alpha: 0.1),
                    blurRadius: 20,
                    spreadRadius: -2,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Center(
                child: LookableText(
                  text: text,
                  textAlign: TextAlign.center,
                  style: _textStyle(cs),
                  lookupEngine: widget.lookupEngine,
                  onLookup: widget.onLookup,
                  onMissedTap: widget.onMissedTap,
                  onLookupPending: widget.onLookupPending,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  TextStyle _textStyle(ColorScheme cs) => TextStyle(
    fontSize: widget.fontSize,
    height: 1.45,
    fontWeight: FontWeight.w500,
    color: cs.onSurface,
  );
}
