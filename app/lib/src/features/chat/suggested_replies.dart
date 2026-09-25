import 'package:flutter/material.dart';

/// Pop-up row of replies the model suggested for what to say next.
///
/// Data-driven and purely presentational: it takes plain reply strings and an
/// [onSelect] callback (the parent sends the chosen one through the normal
/// input pipeline — same as if the user had spoken it). The user can also
/// just read the chips and say them out loud.
///
/// - **Popup entrance:** the bar rises in with a spring while chips cascade in
///   one after another.
/// - Tapping a chip calls [onSelect] once with its text.
/// - When [replies] becomes empty the whole bar hides.
class SuggestedReplies extends StatefulWidget {
  const SuggestedReplies({
    super.key,
    required this.replies,
    this.onSelect,
  });

  final List<String> replies;
  final ValueChanged<String>? onSelect;

  @override
  State<SuggestedReplies> createState() => _SuggestedRepliesState();
}

class _SuggestedRepliesState extends State<SuggestedReplies>
    with TickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _selected = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    if (widget.replies.isNotEmpty) _ctrl.forward();
  }

  @override
  void didUpdateWidget(SuggestedReplies old) {
    super.didUpdateWidget(old);
    // A fresh set of suggestions re-pops the bar even if it was dismissed by a
    // previous tap (different contents → same controller re-runs).
    if (old.replies != widget.replies && widget.replies.isNotEmpty) {
      _selected = false;
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  List<String> get _capped => widget.replies.take(4).toList();

  @override
  Widget build(BuildContext context) {
    final replies = _capped;
    if (replies.isEmpty || _selected) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final pop = Curves.easeOutBack.transform(_ctrl.value);
        return FadeTransition(
          opacity: CurvedAnimation(parent: _ctrl, curve: Curves.easeOut),
          child: Transform.translate(
            offset: Offset(0, 24 * (1 - pop)),
            child: Transform.scale(
              scale: 0.9 + 0.1 * pop,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Try saying one of these',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: cs.outline,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < replies.length; i++)
                        _chip(replies[i], i, cs),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _chip(String reply, int index, ColorScheme cs) {
    final staggered = CurvedAnimation(
      parent: _ctrl,
      curve: Interval(
        index * 0.08,
        index * 0.08 + 0.65,
        curve: Curves.easeOutBack,
      ),
    );
    return ScaleTransition(
      scale: staggered,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(100),
          onTap: () {
            setState(() => _selected = true);
            widget.onSelect?.call(reply);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            constraints: const BoxConstraints(
              minHeight: 40,
            ),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cs.primary.withValues(alpha: 0.3)),
            ),
            child: Text(
              reply,
              softWrap: true,
              maxLines: null,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: cs.primary,
                height: 1.4,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The cap applied to how many chips are shown at once.
const int kMaxSuggestedReplies = 4;

/// Deterministic guard against "mirroring" chips: drops any suggestion that
/// repeats the user's own message, the assistant's reply, or an earlier chip
/// (normalized: lower-cased, punctuation/spaces stripped, so 「今日は。」 and
/// "今日は" compare equal). The model is told not to mirror, but the UI never
/// trusts it — mirrors can't reach the chips even if it slips.
List<String> dedupeSuggestions({
  required String userText,
  required String replyText,
  required List<String> chips,
}) {
  final user = _norm(userText);
  final reply = _norm(replyText);
  final seen = <String>{};
  final out = <String>[];
  for (final chip in chips) {
    final trimmed = chip.trim();
    if (trimmed.isEmpty) continue;
    final key = _norm(trimmed);
    if (key.isEmpty || key == user || key == reply) continue;
    if (!seen.add(key)) continue;
    out.add(trimmed);
    if (out.length >= kMaxSuggestedReplies) break;
  }
  return out;
}

String _norm(String s) {
  final sb = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    if (r == 0x20 || r == 0x3000 || r == 0x3001 || r == 0x3002 ||
        r == 0x3000) {
      continue; // spaces + Japanese punctuation
    }
    if (r >= 0x21 && r <= 0x2F || r >= 0x3A && r <= 0x40 ||
        r >= 0x5B && r <= 0x60 || r >= 0x7B && r <= 0x7E) {
      continue; // ASCII punctuation
    }
    if (r == 0xFF01 || r == 0xFF1F || r == 0xFF1C || r == 0xFF1E) continue;
    sb.writeCharCode(r);
  }
  return sb.toString();
}