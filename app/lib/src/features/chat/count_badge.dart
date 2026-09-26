// Small count badge for the left rail's icon buttons (Cards / Mistakes).
//
// Visual only — it shows a count and never changes behaviour. Shape follows
// the mobile convention: a red circle for 1–2 digits that widens into a pill for
// more, with the label clamped so the badge can never grow past a sane width
// (the number is then abbreviated, e.g. "99+").
import 'package:flutter/material.dart';

/// Overlay that pins a [CountBadge] to the top-right of [child].
///
/// [count] <= 0 renders nothing at all (no empty dot), so a rail icon with
/// nothing to report looks untouched.
class BadgedIcon extends StatelessWidget {
  const BadgedIcon({super.key, required this.child, this.count = 0});

  final Widget child;
  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return child;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(top: -2, right: -6, child: CountBadge(count: count)),
      ],
    );
  }
}

/// The badge itself: red, white number, circle that becomes a pill.
class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count});

  final int count;

  /// Kept in sync with the clamp below; a longer label would be clipped.
  static const double _minWidth = 16;
  static const double _maxWidth = 30;
  static const double _height = 16;
  static const double _pad = 5;

  /// Abbreviates so the pill stays narrow: 1..99 verbatim, 100+ -> "99+".
  static String label(int n) {
    if (n < 0) return '';
    if (n <= 99) return '$n';
    return '99+';
  }

  @override
  Widget build(BuildContext context) {
    final text = label(count);
    return Container(
      constraints: const BoxConstraints(
        minWidth: _minWidth,
        maxWidth: _maxWidth,
        minHeight: _height,
        maxHeight: _height,
      ),
      padding: const EdgeInsets.symmetric(horizontal: _pad),
      decoration: BoxDecoration(
        color: const Color(0xFFE53935),
        borderRadius: BorderRadius.circular(_height / 2),
        border: Border.all(color: Colors.white, width: 1.5),
      ),
      // NO `alignment:` on purpose — a Container with a non-null alignment
      // expands to its maxWidth, which would make every badge the same width
      // instead of hugging its number. The line height below fills the 16px
      // box instead, so the digit still sits centred.
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.clip,
        softWrap: false,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          height: 1.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
