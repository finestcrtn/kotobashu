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
        // Pushed further out than a "tacked on" offset so the badge really
        // sits ON the corner rather than beside the icon.
        Positioned(top: -3, right: -7, child: CountBadge(count: count)),
      ],
    );
  }
}

/// The badge itself: red, white number, circle that becomes a pill.
class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count});

  final int count;

  /// Kept in sync with the clamp below; a longer label would be clipped.
  static const double _minWidth = 12.5;
  static const double _maxWidth = 23;
  static const double _height = 12.5;
  static const double _pad = 3.5;

  /// Abbreviates so the pill stays narrow: 1..99 verbatim, 100+ -> "99+".
  static String label(int n) {
    if (n < 0) return '';
    if (n <= 99) return '$n';
    return '99+';
  }

  @override
  Widget build(BuildContext context) {
    final text = label(count);
    final cs = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(
        minWidth: _minWidth,
        maxWidth: _maxWidth,
        minHeight: _height,
        maxHeight: _height,
      ),
      padding: const EdgeInsets.symmetric(horizontal: _pad),
      decoration: BoxDecoration(
        color: cs.error,
        borderRadius: BorderRadius.circular(_height / 2),
        border: Border.all(color: cs.surface, width: 1),
      ),
      // Align (not Center) with BOTH factors set: it hugs the digit instead of
      // expanding to maxWidth — a Center here would make every badge the same
      // width — while still positioning the digit at the centre of whatever box
      // the min/max constraints produce. That is what actually centres the
      // number on both axes; the earlier line-height trick sat a couple of
      // pixels low.
      child: Align(
        alignment: Alignment.center,
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.clip,
          softWrap: false,
          style: TextStyle(
            color: cs.onError,
            fontSize: 8.5,
            height: 1,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
