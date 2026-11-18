import 'package:flutter/material.dart';

import 'message.dart';

import 'package:intl/intl.dart';

import '../../core/brain/output/reply_parser.dart';
import '../../core/brain/translate_reply.dart';
import '../lookup/lookup_engine.dart';
import 'lookable_text.dart';

class ChatHistoryView extends StatefulWidget {
  const ChatHistoryView({
    super.key,
    required this.messages,
    required this.onReplay,
    required this.onClose,
    this.replayingMessageId,
    this.replayLoading = false,
    this.translatedById = const {},
    this.showingTranslatedId,
    this.translateLoadingId,
    this.onTranslateToggle,
    required this.targetLang,
    this.lookupEngine,
    this.onLookup,
    this.onMissedTap,
  });

  final List<ChatMessage> messages;
  final Future<void> Function(String? path, String text, String messageId)
  onReplay;
  final VoidCallback onClose;
  final String? replayingMessageId;
  final bool replayLoading;

  /// Visual-only LLM-C translate results keyed by assistant message id.
  final Map<String, String> translatedById;

  /// Assistant message id whose bubble currently shows the translated text.
  final String? showingTranslatedId;

  /// Message id whose hidden translate call is in flight.
  final String? translateLoadingId;

  /// Tap handler for the bubble's translate button (visual-only flip).
  final Future<void> Function(ChatMessage message)? onTranslateToggle;

  /// The language being learned, which decides whether a bubble is worth
  /// offering a translation of. Required rather than defaulted: the wrong value
  /// here puts a translate chip on every bubble of the wrong language, and a
  /// default would make that a silent choice instead of a compile error.
  final String targetLang;

  /// Word lookup for every bubble in the full-session list — both the user's
  /// own messages and the assistant replies. Forwarded to each [LookableText].
  final LookupEngine? lookupEngine;
  final void Function(
    LookupResult result,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )?
  onLookup;
  final VoidCallback? onMissedTap;

  @override
  State<ChatHistoryView> createState() => _ChatHistoryViewState();
}

class _ChatHistoryViewState extends State<ChatHistoryView> {
  final ScrollController _scrollController = ScrollController();
  int _lastMessageCount = 0;

  @override
  void initState() {
    super.initState();
    _lastMessageCount = widget.messages.length;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToBottom(animated: false),
    );
  }

  @override
  void didUpdateWidget(ChatHistoryView old) {
    super.didUpdateWidget(old);
    if (widget.messages.length != _lastMessageCount) {
      _lastMessageCount = widget.messages.length;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToBottom(animated: true),
      );
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom({required bool animated}) {
    if (!_scrollController.hasClients) return;
    final target = _scrollController.position.maxScrollExtent;
    if (animated) {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scrollController.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 24,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        children: [
          _buildHeader(context, cs),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: widget.messages.length,
              itemBuilder: (context, i) => _MessageBubble(
                message: widget.messages[i],
                onReplay: widget.onReplay,
                isReplaying: widget.replayingMessageId == widget.messages[i].id,
                isLoading:
                    widget.replayingMessageId == widget.messages[i].id &&
                    widget.replayLoading,
                translatedText: widget.translatedById[widget.messages[i].id],
                showingTranslated:
                    widget.showingTranslatedId == widget.messages[i].id,
                translateLoading:
                    widget.translateLoadingId == widget.messages[i].id,
                onTranslateToggle: widget.onTranslateToggle,
                targetLang: widget.targetLang,
                lookupEngine: widget.lookupEngine,
                onLookup: widget.onLookup,
                onMissedTap: widget.onMissedTap,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          GestureDetector(
            onTap: widget.onClose,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFFF3F4F6),
              ),
              child: const Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 22,
                color: Color(0xFF4A5568),
              ),
            ),
          ),
          const Spacer(),
          Text(
            'Messages',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF2D3748),
            ),
          ),
          const Spacer(),
          const SizedBox(width: 34),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.onReplay,
    this.isReplaying = false,
    this.isLoading = false,
    this.translatedText,
    this.showingTranslated = false,
    this.translateLoading = false,
    this.onTranslateToggle,
    required this.targetLang,
    this.lookupEngine,
    this.onLookup,
    this.onMissedTap,
  });

  final ChatMessage message;
  final Future<void> Function(String? path, String text, String messageId)
  onReplay;
  final bool isReplaying;
  final bool isLoading;

  /// All-English version of this assistant bubble (LLM-C result), if any.
  final String? translatedText;

  /// True when this bubble's display is currently the translated text.
  final bool showingTranslated;

  /// True while the hidden translate call for this bubble is in flight.
  final bool translateLoading;

  /// Tap handler (visual-only flip, never touches TTS / context).
  final Future<void> Function(ChatMessage message)? onTranslateToggle;

  final String targetLang;

  /// When set, this bubble's text becomes tappable for word lookup.
  final LookupEngine? lookupEngine;
  final void Function(
    LookupResult result,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )?
  onLookup;
  final VoidCallback? onMissedTap;

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;
    final cs = Theme.of(context).colorScheme;
    // Visual-only swap: when this bubble is showing its translation, render
    // the LLM-C all-English text instead of the original (lexical only — the
    // ChatMessage itself is never mutated, so TTS/context stay untouched).
    final displayText = (showingTranslated && translatedText != null)
        ? translatedText!
        : message.text;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: isUser
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!isUser) _Avatar(icon: Icons.auto_awesome_rounded, cs: cs),
              const SizedBox(width: 8),
              Flexible(
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.of(context).size.width * 0.68,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: isUser ? cs.primary : const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(22),
                      topRight: const Radius.circular(22),
                      bottomLeft: Radius.circular(isUser ? 22 : 6),
                      bottomRight: Radius.circular(isUser ? 6 : 22),
                    ),
                    boxShadow: isUser
                        ? null
                        : [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.04),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                  ),
                  child: LookableText(
                    text: displayText,
                    style: TextStyle(
                      color: isUser ? Colors.white : const Color(0xFF2D3748),
                      fontSize: 14,
                      height: 1.4,
                    ),
                    lookupEngine: lookupEngine,
                    onLookup: onLookup,
                    onMissedTap: onMissedTap,
                  ),
                ),
              ),
              if (isUser) ...[
                const SizedBox(width: 8),
                _Avatar(icon: Icons.person_rounded, cs: cs),
              ],
            ],
          ),
          if (message.isAssistant && (message.meta?.hasContent ?? false))
            _TeacherNotes(meta: message.meta!, cs: cs),
          _MessageMetaRow(
            message: message,
            onReplay: onReplay,
            isReplaying: isReplaying,
            isLoading: isLoading,
            translatedText: translatedText,
            showingTranslated: showingTranslated,
            translateLoading: translateLoading,
            onTranslateToggle: onTranslateToggle,
            targetLang: targetLang,
            cs: cs,
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.icon, required this.cs});
  final IconData icon;
  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    final isUser = icon == Icons.person_rounded;
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: isUser
            ? cs.secondary.withValues(alpha: 0.12)
            : cs.primary.withValues(alpha: 0.1),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 16, color: isUser ? cs.secondary : cs.primary),
    );
  }
}

class _TeacherNotes extends StatelessWidget {
  const _TeacherNotes({required this.meta, required this.cs});

  final ReplyMeta meta;
  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    final sections = <(String, IconData, List<String>)>[
      ('Corrected', Icons.edit_rounded, meta.corrections),
      ('Meaning', Icons.translate_rounded, meta.translations),
      ('Notes', Icons.menu_book_rounded, meta.notes),
      ('Try saying', Icons.lightbulb_rounded, meta.suggestions),
    ];

    final items = <Widget>[
      for (final (label, icon, lines) in sections)
        if (lines.isNotEmpty)
          _NotesSection(label: label, icon: icon, lines: lines, cs: cs),
    ];
    if (items.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 40),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.primary.withValues(alpha: 0.15)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: items,
        ),
      ),
    );
  }
}

class _NotesSection extends StatelessWidget {
  const _NotesSection({
    required this.label,
    required this.icon,
    required this.lines,
    required this.cs,
  });

  final String label;
  final IconData icon;
  final List<String> lines;
  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: cs.primary),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: cs.primary.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                line,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: Color(0xFF2D3748),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MessageMetaRow extends StatelessWidget {
  const _MessageMetaRow({
    required this.message,
    required this.onReplay,
    this.isReplaying = false,
    this.isLoading = false,
    this.translatedText,
    this.showingTranslated = false,
    this.translateLoading = false,
    this.onTranslateToggle,
    required this.targetLang,
    required this.cs,
  });

  final ChatMessage message;
  final Future<void> Function(String? path, String text, String messageId)
  onReplay;
  final bool isReplaying;
  final bool isLoading;
  final String? translatedText;
  final bool showingTranslated;
  final bool translateLoading;
  final Future<void> Function(ChatMessage message)? onTranslateToggle;
  final String targetLang;
  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: isUser
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: [
          Text(
            DateFormat('HH:mm').format(message.timestamp),
            style: TextStyle(
              color: cs.outline.withValues(alpha: 0.7),
              fontSize: 11,
            ),
          ),
          if (message.isAssistant && message.text.isNotEmpty) ...[
            const SizedBox(width: 8),
            if ((onTranslateToggle != null) &&
                (translatedText != null ||
                    hasAnyTarget(message.text, targetLang))) ...[
              _TranslateButton(
                onTap: () => onTranslateToggle!(message),
                isActive: showingTranslated,
                isLoading: translateLoading,
              ),
              const SizedBox(width: 8),
            ],
            _ReplayButton(
              onTap: () =>
                  onReplay(message.audioPath, message.text, message.id),
              isReplaying: isReplaying,
              isLoading: isLoading,
            ),
          ],
        ],
      ),
    );
  }
}

class _ReplayButton extends StatelessWidget {
  const _ReplayButton({
    required this.onTap,
    this.isReplaying = false,
    this.isLoading = false,
  });

  final VoidCallback onTap;
  final bool isReplaying;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isReplaying
              ? const Color(0xFFEF4444).withValues(alpha: 0.1)
              : const Color(0xFF4F46E5).withValues(alpha: 0.1),
        ),
        child: Center(
          child: isLoading
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: const Color(0xFF4F46E5),
                  ),
                )
              : Icon(
                  isReplaying ? Icons.stop_rounded : Icons.volume_up_rounded,
                  size: 16,
                  color: isReplaying
                      ? const Color(0xFFEF4444)
                      : const Color(0xFF4F46E5),
                ),
        ),
      ),
    );
  }
}

/// Small translate toggle next to an LLM-A bubble's replay button. First tap:
/// runs the hidden LLM-C call and shows the all-English text; tap again →
/// back to the original. VISUAL ONLY — TTS/context are never touched.
class _TranslateButton extends StatelessWidget {
  const _TranslateButton({
    required this.onTap,
    this.isActive = false,
    this.isLoading = false,
  });

  final VoidCallback onTap;
  final bool isActive;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: isLoading ? null : onTap,
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: (isActive ? const Color(0xFF10B981) : const Color(0xFF4F46E5))
              .withValues(alpha: 0.1),
        ),
        child: Center(
          child: isLoading
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: const Color(0xFF10B981),
                  ),
                )
              : Icon(
                  isActive ? Icons.translate_rounded : Icons.translate_outlined,
                  size: 16,
                  color: isActive
                      ? const Color(0xFF10B981)
                      : const Color(0xFF4F46E5),
                ),
        ),
      ),
    );
  }
}
