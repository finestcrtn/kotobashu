// App-wide toast styling (visual only).
//
// The default Flutter SnackBar is a full-width dark slab pinned to the BOTTOM,
// where it lands on top of the talk button and the new-chat button — and
// ScaffoldMessenger has no "position at top" option, so a SnackBar cannot be
// moved there. These helpers keep the same messages but render them in an
// Overlay instead: top-anchored, at most about half the screen wide (with
// sensible limits so a very narrow window still shows the text and a very wide
// one does not get a banner across it), a soft translucent tint instead of
// black, multi-line, and smaller type.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Keeps at most one toast on screen: showing a new one replaces the old.
_ToastHost? _active;

/// Shows [message] as a top-anchored toast. Purely presentational — callers
/// keep whatever behaviour they had around the message.
void showAppToast(
  BuildContext context,
  String message, {
  IconData icon = Icons.check_circle_outline_rounded,
  Duration duration = const Duration(seconds: 3),
  Color? accent,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _active?.dismiss();
  final host = _ToastHost(overlay: overlay);
  _active = host;
  host.show(message: message, icon: icon, accent: accent, duration: duration);
}

class _ToastHost {
  _ToastHost({required this.overlay});

  final OverlayState overlay;
  OverlayEntry? _entry;
  Timer? _timer;

  void show({
    required String message,
    required IconData icon,
    required Duration duration,
    Color? accent,
  }) {
    _timer?.cancel();
    _entry?.remove();
    final entry = OverlayEntry(
      builder: (ctx) => _AppToast(
        message: message,
        icon: icon,
        accent: accent,
        onFinished: dismiss,
      ),
    );
    _entry = entry;
    overlay.insert(entry);
    _timer = Timer(duration, dismiss);
  }

  void dismiss() {
    _timer?.cancel();
    final e = _entry;
    if (e == null) return;
    _entry = null;
    if (identical(_active, this)) _active = null;
    e.remove();
  }
}

class _AppToast extends StatefulWidget {
  const _AppToast({
    required this.message,
    required this.icon,
    required this.onFinished,
    this.accent,
  });

  final String message;
  final IconData icon;
  final Color? accent;
  final VoidCallback onFinished;

  @override
  State<_AppToast> createState() => _AppToastState();
}

class _AppToastState extends State<_AppToast>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMotion.quick,
  )..forward();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) _ctrl.value = 1;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // Inherit the app's own body style (family + letter spacing) and only
    // override size/weight, so the toast is set in exactly the same typeface as
    // the rest of the UI rather than a hand-rolled one.
    final base = theme.textTheme.bodyMedium;
    final media = MediaQuery.of(context);
    // About half the screen, but never a sliver on a narrow window and never a
    // banner across a wide one.
    final width = math.min(
      media.size.width - 24,
      math.max(240.0, math.min(420.0, media.size.width * 0.5)),
    );
    final curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    return Positioned(
      top: media.padding.top + 10,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: curved,
          builder: (context, _) => Opacity(
            opacity: curved.value,
            child: Transform.translate(
              offset: Offset(0, -14 * (1 - curved.value)),
              child: Center(
                child: Container(
                  width: width,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    // Solid surface with a subtle primary tint. A genuinely
                    // translucent fill would let the content behind the toast
                    // show through and reduce text clarity.
                    color: Color.alphaBlend(
                      cs.primary.withValues(alpha: 0.12),
                      cs.surface,
                    ),
                    borderRadius: BorderRadius.circular(AppRadii.control),
                    border: Border.all(
                      color: cs.primary.withValues(alpha: 0.28),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: cs.shadow.withValues(alpha: 0.18),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(
                        widget.icon,
                        size: 22,
                        color: widget.accent ?? cs.primary,
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Text(
                          widget.message,
                          // Multi-line on purpose: longer messages wrap rather
                          // than being cut off.
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: (base ?? const TextStyle()).copyWith(
                            color: cs.onSurface,
                            // Bigger than the original 12.5 (the old toast was
                            // unreadable), but back off 19 -> 17 so a
                            // multi-line block does not dominate the screen.
                            fontSize: 17,
                            height: 1.25,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
