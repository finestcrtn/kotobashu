import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../lookup/lookup_engine.dart';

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
/// - **Interaction (Phase 11a):** when [lookupEngine] is provided the bubble
///   becomes interactive — the text is selectable (SelectionArea) and a plain
///   tap maps pixel → character via a bit-identical TextPainter, resolves the
///   word under the cursor, and reports it up as `(result, anchorGlobalRect)`.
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

  /// When set, the bubble becomes tap-aware (word lookup).
  final LookupEngine? lookupEngine;

  /// Fired on a clean tap that resolved a word: the resolved [LookupResult],
  /// the word's bounding rect in GLOBAL coordinates (popup anchoring), the
  /// tap's GLOBAL position (lets the host ignore taps that land on UI it drew
  /// over the card, e.g. the open popup itself), and the full bubble text
  /// (for SRS context sentence extraction).
  final void Function(LookupResult result, Rect anchorGlobal, Offset tapGlobal, String bubbleText)?
      onLookup;

  /// Fired on a clean tap that resolved nothing (dismiss any open popup).
  final VoidCallback? onMissedTap;

  @override
  State<ReplySubtitles> createState() => _ReplySubtitlesState();
}

class _ReplySubtitlesState extends State<ReplySubtitles> {
  /// Keys the inner Text so its render box can be located for the
  /// pixel→character mapping. Held in state so it is stable across rebuilds.
  final GlobalKey _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = widget.sentences.join('');

    if (text.trim().isEmpty) {
      return SizedBox(height: widget.minHeight);
    }

    final card = ConstrainedBox(
      constraints: BoxConstraints(minHeight: widget.minHeight),
      child: Center(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxWidth: widget.maxWidth ?? double.infinity),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: cs.outline.withValues(alpha: 0.12)),
                boxShadow: [
                  // Two layers: a tight contact shadow for the "lifted card"
                  // edge plus a wide soft ambient one. A single 6% layer was
                  // effectively invisible against the near-white page.
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.16),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.10),
                    blurRadius: 22,
                    spreadRadius: -2,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              padding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Center(
                child: Text(
                  text,
                  key: _textKey,
                  textAlign: TextAlign.center,
                  style: _textStyle(cs),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.lookupEngine == null) return card;

    // Gesture split: SelectionArea (outer) claims drags so text stays
    // selectable; the inner GestureDetector claims clean taps (lookup).
    return SelectionArea(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => _handleTap(context, text, d.globalPosition),
        child: card,
      ),
    );
  }

  TextStyle _textStyle(ColorScheme cs) => TextStyle(
        fontSize: widget.fontSize,
        height: 1.45,
        fontWeight: FontWeight.w500,
        color: cs.onSurface,
      );

  /// Maps a tap's global pixel position to the character under it, resolves
  /// the word there, and reports the result + the word's global bounding box.
  ///
  /// Uses the REAL rendered [RenderParagraph] (not a mirrored TextPainter) for
  /// both hit-testing and geometry — the pixel mapping can never drift from
  /// what is actually displayed, including at line-wrapping boundaries.
  void _handleTap(BuildContext context, String text, Offset globalPosition) {
    final engine = widget.lookupEngine;
    if (engine == null) return;
    // SelectionArea wraps the paragraph in a RenderMouseRegion, so walk down
    // from the keyed render object to the actual RenderParagraph.
    final para = _firstParagraph(_textKey.currentContext?.findRenderObject());
    if (para == null || !para.attached) return;
    final local = para.globalToLocal(globalPosition);

    // getPositionForOffset snaps to the nearest CARET boundary, which at a
    // glyph edge can round to the NEXT character (a tap on ー in 東京タワー
    // would land on へ). Prefer the glyph that GEOMETRICALLY contains the
    // point — the caret index and its predecessor are the only candidates.
    var idx = para.getPositionForOffset(local).offset.clamp(0, text.length);
    for (final candidate in [idx - 1, idx]) {
      if (candidate < 0 || candidate >= text.length) continue;
      final box = para.getBoxesForSelection(
          TextSelection(baseOffset: candidate, extentOffset: candidate + 1));
      if (box.isNotEmpty &&
          local.dx >= box.first.left &&
          local.dx <= box.first.right) {
        idx = candidate;
        break;
      }
    }
    if (idx >= text.length) {
      // Point resolved past the last character — nothing to look up.
      widget.onMissedTap?.call();
      return;
    }
    // idx 0 (first character) proceeds to resolve(), which handles word-start.

    final result = engine.resolve(text, idx);
    if (result == null) {
      widget.onMissedTap?.call();
      return;
    }

    // Bounding box of the resolved word, converted to global coordinates.
    final boxes = para.getBoxesForSelection(
      TextSelection(baseOffset: result.start, extentOffset: result.end),
    );
    if (boxes.isEmpty) {
      widget.onMissedTap?.call();
      return;
    }
    var left = boxes.first.left, top = boxes.first.top;
    var right = boxes.first.right, bottom = boxes.first.bottom;
    for (final b in boxes.skip(1)) {
      left = math.min(left, b.left);
      top = math.min(top, b.top);
      right = math.max(right, b.right);
      bottom = math.max(bottom, b.bottom);
    }
    final anchor = Rect.fromLTRB(left, top, right, bottom)
        .shift(para.localToGlobal(Offset.zero));
    widget.onLookup?.call(result, anchor, globalPosition, text);
  }

  /// Depth-first search for the first [RenderParagraph] under [root] (the
  /// SelectionArea may insert RenderMouseRegion wrappers above the paragraph).
  static RenderParagraph? _firstParagraph(RenderObject? root) {
    if (root is RenderParagraph) return root;
    RenderParagraph? found;
    root?.visitChildren((child) {
      found ??= _firstParagraph(child);
    });
    return found;
  }
}