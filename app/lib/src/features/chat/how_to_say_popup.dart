// Small in-page popup for the "How to say that" tool.
//
// Unlike the other chat tools this is a window, not another card added to the
// conversation: the chat stays visible behind it. The caller owns the phase
// state (two independent LLM calls), the text controller and cancellation —
// this widget only presents them and reports taps.
import 'package:flutter/material.dart';

import '../lookup/lookup_engine.dart';
import '../lookup/word_resolver.dart';
import 'lookable_text.dart';

/// Where the tool is between the two calls.
enum HowToSayPhase {
  idle,
  translating,
  translated,
  explaining,
  explained,
  error,
}

/// [autoExplain] mirrors the persisted setting. When it is false the popup
/// shows a manual "Explain translation" button after the translation instead of
/// running the second call by itself.
class HowToSayPopup extends StatelessWidget {
  const HowToSayPopup({
    super.key,
    required this.nativeLanguageName,
    required this.targetLanguageName,
    required this.controller,
    required this.focusNode,
    required this.phase,
    required this.autoExplain,
    required this.listening,
    required this.onClose,
    required this.onTranslate,
    required this.onExplain,
    required this.onUse,
    required this.onMic,
    this.translation,
    this.explanation,
    this.lookupEngine,
    this.onLookup,
    this.onMissedTap,
    this.onLookupPending,
  });

  final String nativeLanguageName;
  final String targetLanguageName;
  final TextEditingController controller;
  final FocusNode focusNode;
  final HowToSayPhase phase;
  final bool autoExplain;
  final bool listening;
  final String? translation;
  final String? explanation;

  /// The translation is real target-language text, so its words are tappable
  /// exactly like words in a reply bubble.
  final WordResolver? lookupEngine;
  final void Function(
    LookupResult result,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )?
  onLookup;
  final VoidCallback? onMissedTap;
  final void Function(
    String word,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )?
  onLookupPending;

  final VoidCallback onClose;
  final VoidCallback onTranslate;
  final VoidCallback onExplain;
  final VoidCallback onUse;
  final VoidCallback onMic;

  bool get _busy =>
      phase == HowToSayPhase.translating || phase == HowToSayPhase.explaining;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasTranslation =
        phase == HowToSayPhase.translated ||
        phase == HowToSayPhase.explaining ||
        phase == HowToSayPhase.explained;
    final showExplanation =
        phase == HowToSayPhase.explained &&
        explanation != null &&
        explanation!.trim().isNotEmpty;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 430),
      child: Material(
        color: cs.surface,
        elevation: 10,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: cs.outlineVariant),
          ),
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.auto_stories_outlined,
                    size: 20,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'How to say that',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  InkWell(
                    key: const ValueKey('how-to-say-close'),
                    onTap: onClose,
                    customBorder: const CircleBorder(),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        Icons.close,
                        size: 20,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Say it in $nativeLanguageName — see it in $targetLanguageName.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('how-to-say-input'),
                controller: controller,
                focusNode: focusNode,
                maxLines: 3,
                minLines: 1,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => onTranslate(),
                decoration: InputDecoration(
                  hintText: 'What do you want to say in $nativeLanguageName?',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('how-to-say-mic'),
                    onPressed: onMic,
                    tooltip: listening
                        ? 'Stop listening'
                        : 'Say it in $nativeLanguageName',
                    icon: Icon(
                      listening ? Icons.stop_rounded : Icons.mic_none_rounded,
                      color: cs.primary,
                    ),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const ValueKey('how-to-say-translate-button'),
                    onPressed: _busy ? null : onTranslate,
                    icon: const Icon(Icons.translate_outlined, size: 18),
                    label: const Text('Translate'),
                  ),
                ],
              ),
              if (phase != HowToSayPhase.idle) ...[
                const SizedBox(height: 6),
                const Divider(height: 1),
                const SizedBox(height: 12),
              ],
              if (phase == HowToSayPhase.translating)
                _spinner(cs, 'Translating…', 'how-to-say-translating'),
              if (hasTranslation) ...[
                Text(
                  '$targetLanguageName:',
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  key: const ValueKey('how-to-say-translation'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: LookableText(
                    text: translation ?? '',
                    style: TextStyle(
                      color: cs.onPrimaryContainer,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                    lookupEngine: lookupEngine,
                    onLookup: onLookup,
                    onMissedTap: onMissedTap,
                    onLookupPending: onLookupPending,
                  ),
                ),
                const SizedBox(height: 10),
                // The spinner must show for BOTH paths: the automatic one and
                // the manual "Explain translation" tap. Keying it on
                // autoExplain hid it whenever the setting was off, so the
                // window looked stuck after the button was pressed.
                if (phase == HowToSayPhase.explaining ||
                    (autoExplain && phase == HowToSayPhase.translated))
                  _spinner(cs, 'Explaining…', 'how-to-say-explaining'),
                if ((!autoExplain && phase == HowToSayPhase.translated) ||
                    (phase == HowToSayPhase.explained && !showExplanation))
                  Center(
                    child: OutlinedButton.icon(
                      key: const ValueKey('how-to-say-explain-button'),
                      onPressed: onExplain,
                      icon: const Icon(Icons.lightbulb_outline, size: 18),
                      label: Text(
                        phase == HowToSayPhase.explained && !showExplanation
                            ? 'Retry explanation'
                            : 'Explain translation',
                      ),
                    ),
                  ),
                if (showExplanation) ...[
                  Text(
                    'How it works:',
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    explanation!,
                    key: const ValueKey('how-to-say-explanation'),
                    style: TextStyle(fontSize: 13, color: cs.onSurface),
                  ),
                  const SizedBox(height: 10),
                ],
                Center(
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('how-to-say-use-button'),
                    onPressed: onUse,
                    icon: const Icon(Icons.send_rounded, size: 17),
                    label: const Text('Use in conversation'),
                  ),
                ),
              ],
              if (phase == HowToSayPhase.error)
                Text(
                  'Could not translate that. Try again.',
                  key: const ValueKey('how-to-say-error'),
                  style: TextStyle(color: cs.error, fontSize: 13),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _spinner(ColorScheme cs, String label, String key) => Center(
    child: Padding(
      key: ValueKey(key),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary),
          ),
          const SizedBox(width: 10),
          Text(label, style: TextStyle(color: cs.onSurfaceVariant)),
        ],
      ),
    ),
  );
}
