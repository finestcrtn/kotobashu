import 'package:flutter/material.dart';

/// Where the word-lookup card goes relative to the word that was tapped.
///
/// Two rules, both about keeping the WHOLE card visible:
///  1. The card is scaled down uniformly (see [scale]) so all proportions hold.
///  2. It flips below the word when there is no room above, and above when
///     there is no room below. If neither side fits, the larger side is used
///     and the card is clamped fully inside the safe area.
///
/// Pure geometry — no Flutter widgets — so placement can be unit-tested for
/// words near every edge of the screen.
class PopupPlacement {
  const PopupPlacement._();

  /// Returns the top-left corner of the (scaled) card.
  static Offset place({
    required Rect anchor,
    required Size screen,
    required EdgeInsets padding,
    required Size naturalSize,
    required double scale,
    double gap = 10,
    double margin = 8,
  }) {
    final w = naturalSize.width * scale;
    final h = naturalSize.height * scale;

    // Horizontal: centred on the word, clamped into the safe area.
    final leftBound = padding.left + margin;
    final rightBound = screen.width - padding.right - margin;
    final maxLeft = leftBound > rightBound - w ? leftBound : rightBound - w;
    final left = (anchor.center.dx - w / 2).clamp(leftBound, maxLeft);

    // Vertical: prefer above (the historical behaviour), fall back to below,
    // and clamp so the card is always entirely on-screen.
    final topBound = padding.top + margin;
    final bottomBound = screen.height - padding.bottom - margin;
    final roomAbove = anchor.top - gap - topBound;
    final roomBelow = bottomBound - anchor.bottom - gap;

    final rawTop = roomAbove >= h
        ? anchor.top - gap - h
        : (roomBelow >= h
              ? anchor.bottom + gap
              : (roomAbove >= roomBelow
                    ? anchor.top - gap - h
                    : anchor.bottom + gap));

    final maxTop = topBound > bottomBound - h ? topBound : bottomBound - h;
    final top = rawTop.clamp(topBound, maxTop);

    return Offset(left, top);
  }
}
