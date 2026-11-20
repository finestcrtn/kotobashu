import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/theme/app_theme.dart';
import '../lookup/lookup_engine.dart';
import '../lookup/lookup_text.dart';
import '../lookup/word_resolver.dart';

/// Word-lookup plumbing shared by every tappable text bubble.
///
/// The pixel → character → word mapping lives in ONE place so the AI reply
/// bubble, the user bubble and the full-session message list cannot drift apart.
/// It deliberately uses the REAL [RenderParagraph] that rendered the text, not
/// a mirrored [TextPainter]: the mapping is bit-identical to what is on screen,
/// including at line-wrap boundaries.
class WordLookupTap {
  const WordLookupTap._();

  /// Maps [globalPosition] to a character in [text] as rendered by [root],
  /// resolves the word there through [resolver], and reports it through
  /// [onLookup] together with the word's GLOBAL bounding box, the tap's GLOBAL
  /// position (lets the host ignore taps on UI drawn over the bubble) and the
  /// full [text] (for SRS context-sentence extraction).
  ///
  /// A local-dictionary hit is delivered synchronously. Only a cache miss on
  /// the translation backend defers, in which case [onLookup] fires when the
  /// answer arrives. A miss calls [onMissedTap] so the popup can be dismissed.
  static void resolve({
    required RenderObject? root,
    required String text,
    required Offset globalPosition,
    required WordResolver resolver,
    required void Function(
      LookupResult result,
      Rect anchorGlobal,
      Offset tapGlobal,
      String bubbleText,
    )
    onLookup,
    required VoidCallback onMissedTap,
    void Function(
      String word,
      Rect anchorGlobal,
      Offset tapGlobal,
      String bubbleText,
    )?
    onLookupPending,
  }) {
    // SelectionArea wraps the paragraph in RenderMouseRegion wrappers, so walk
    // down from the keyed render object to the actual RenderParagraph.
    final para = firstParagraph(root);
    if (para == null || !para.attached) {
      onMissedTap();
      return;
    }
    final local = para.globalToLocal(globalPosition);

    // getPositionForOffset snaps to the nearest CARET boundary, which at a glyph
    // edge can round to the NEXT character (a tap on ー in 東京タワー would land
    // on へ). Prefer the glyph that GEOMETRICALLY contains the point — the caret
    // index and its predecessor are the only candidates.
    var idx = para.getPositionForOffset(local).offset.clamp(0, text.length);
    for (final candidate in [idx - 1, idx]) {
      if (candidate < 0 || candidate >= text.length) continue;
      final box = para.getBoxesForSelection(
        TextSelection(baseOffset: candidate, extentOffset: candidate + 1),
      );
      if (box.isNotEmpty &&
          local.dx >= box.first.left &&
          local.dx <= box.first.right) {
        idx = candidate;
        break;
      }
    }
    if (idx >= text.length) {
      // Point resolved past the last character — nothing to look up.
      onMissedTap();
      return;
    }
    // idx 0 (first character) proceeds to resolve(), which handles word-start.

    // The local engine answers here, so existing behaviour (and tests) stay
    // synchronous. A cached API translation does too. Only an uncached API
    // lookup defers.
    final sync = resolver.resolveSync(text, idx);
    if (sync != null) {
      _report(para, sync, globalPosition, text, onLookup, onMissedTap);
      return;
    }
    if (resolver.isKnownMiss(text, idx)) {
      // Previously cached as having no definition: stay silent this time.
      onMissedTap();
      return;
    }

    // Network-backed resolvers open a "looking up…" card on the same tap so the
    // UI never feels dead while the request is in flight.
    final pending = onLookupPending;
    if (pending != null && resolver.showsLoadingCard) {
      // A boundary-aware backend (Japanese) gives the real headword span here;
      // otherwise fall back to the Unicode word run as before.
      final tapped = resolver.tappedAt(text, idx) ?? tappedWord(text, idx);
      if (tapped == null) {
        onMissedTap();
        return;
      }
      final anchor = _anchor(para, tapped.start, tapped.end);
      if (anchor == null) {
        onMissedTap();
        return;
      }
      pending(tapped.word, anchor, globalPosition, text);
    }

    resolver.resolveAsync(text, idx).then((result) {
      if (result == null) {
        onMissedTap();
        return;
      }
      // The bubble may have been rebuilt while the request was in flight.
      if (!para.attached) return;
      _report(para, result, globalPosition, text, onLookup, onMissedTap);
    });
  }

  static Rect? _anchor(RenderParagraph para, int start, int end) {
    final boxes = para.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: end),
    );
    if (boxes.isEmpty) return null;
    var left = boxes.first.left, top = boxes.first.top;
    var right = boxes.first.right, bottom = boxes.first.bottom;
    for (final b in boxes.skip(1)) {
      left = math.min(left, b.left);
      top = math.min(top, b.top);
      right = math.max(right, b.right);
      bottom = math.max(bottom, b.bottom);
    }
    return Rect.fromLTRB(
      left,
      top,
      right,
      bottom,
    ).shift(para.localToGlobal(Offset.zero));
  }

  static void _report(
    RenderParagraph para,
    LookupResult result,
    Offset globalPosition,
    String text,
    void Function(
      LookupResult result,
      Rect anchorGlobal,
      Offset tapGlobal,
      String bubbleText,
    )
    onLookup,
    VoidCallback onMissedTap,
  ) {
    final anchor = _anchor(para, result.start, result.end);
    if (anchor == null) {
      onMissedTap();
      return;
    }
    onLookup(result, anchor, globalPosition, text);
  }

  /// Depth-first search for the first [RenderParagraph] under [root].
  static RenderParagraph? firstParagraph(RenderObject? root) {
    if (root is RenderParagraph) return root;
    RenderParagraph? found;
    root?.visitChildren((child) {
      found ??= firstParagraph(child);
    });
    return found;
  }
}

/// A plain text run that becomes a word-lookup target when [lookupEngine] is
/// provided. With no engine it is an ordinary [Text] — no gesture, no overlay,
/// no behaviour change for callers that do not opt in.
///
/// Drags are left to [SelectionArea] so the text stays selectable; the inner
/// [GestureDetector] claims only clean taps (lookup).
class LookableText extends StatefulWidget {
  const LookableText({
    super.key,
    required this.text,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.lookupEngine,
    this.onLookup,
    this.onMissedTap,
    this.onLookupPending,
  });

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;

  /// When set, the text becomes tap-aware (word lookup). A [LookupEngine]
  /// resolves locally; a translation resolver answers from its cache or API.
  final WordResolver? lookupEngine;

  /// Fired on a clean tap that resolved a word.
  final void Function(
    LookupResult result,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )?
  onLookup;

  /// Fired on a clean tap that resolved nothing (dismiss any open popup).
  final VoidCallback? onMissedTap;

  /// Fired immediately on tap for network-backed resolvers, before the answer
  /// is known, so the host can show a card with a spinner.
  final void Function(
    String word,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )?
  onLookupPending;

  @override
  State<LookableText> createState() => _LookableTextState();
}

class _LookableTextState extends State<LookableText> {
  /// Held in state so the key is stable across rebuilds — the render object is
  /// located through it at tap time.
  final GlobalKey _textKey = GlobalKey();
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      widget.text,
      key: _textKey,
      textAlign: widget.textAlign,
      style: widget.style,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      softWrap: widget.softWrap,
    );
    final resolver = widget.lookupEngine;
    if (resolver == null) return text;

    return SelectionArea(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) {
          if (!MediaQuery.of(context).disableAnimations) {
            setState(() => _pressed = true);
          }
        },
        onTapCancel: () {
          if (_pressed) setState(() => _pressed = false);
        },
        onTapUp: (d) {
          if (_pressed) setState(() => _pressed = false);
          _handleTap(globalPosition: d.globalPosition, resolver: resolver);
        },
        child: AnimatedOpacity(
          duration: AppMotion.durationFor(context, AppMotion.tap),
          opacity: _pressed ? 0.72 : 1,
          child: text,
        ),
      ),
    );
  }

  void _handleTap({
    required Offset globalPosition,
    required WordResolver resolver,
  }) {
    final onLookup = widget.onLookup;
    final onMissedTap = widget.onMissedTap ?? () {};
    if (onLookup == null) return;
    WordLookupTap.resolve(
      root: _textKey.currentContext?.findRenderObject(),
      text: widget.text,
      globalPosition: globalPosition,
      resolver: resolver,
      onLookup: onLookup,
      onMissedTap: onMissedTap,
      onLookupPending: widget.onLookupPending,
    );
  }
}
