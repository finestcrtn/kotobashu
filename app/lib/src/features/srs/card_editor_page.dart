// Editor for a user-owned study card (front/back/notes).
//
// This is deliberately a different entity from the word-lookup popup: the
// popup renders a read-only dictionary/translation result and its cache, while
// this page edits a row in the SRS `cards` table. Saving here never writes back
// into the lookup cache, and a lookup never overwrites these edits.
library;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'srs_card.dart';
import 'srs_store.dart';

/// Create a card when [card] is null, otherwise edit that card in place.
///
/// Pops with the saved [SrsCard] so callers can refresh a list or replace the
/// card they are currently showing. Popping with null means "cancelled".
class CardEditorPage extends StatefulWidget {
  const CardEditorPage({
    super.key,
    required this.store,
    this.card,
    this.languageCode = '',
  });

  final SrsStore store;
  final SrsCard? card;

  /// Active target language, stamped on a NEW card so its speaker button can
  /// later say the word in the language it was actually learned in.
  final String languageCode;

  @override
  State<CardEditorPage> createState() => _CardEditorPageState();
}

class _CardEditorPageState extends State<CardEditorPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _front;
  late final TextEditingController _reading;
  late final TextEditingController _back;
  late final TextEditingController _example;
  late final TextEditingController _notes;
  String? _error;

  bool get _isNew => widget.card == null;

  @override
  void initState() {
    super.initState();
    final c = widget.card;
    _front = TextEditingController(text: c?.expression ?? '');
    _reading = TextEditingController(text: c?.reading ?? '');
    _back = TextEditingController(text: c?.glossesJson ?? '');
    _example = TextEditingController(text: c?.contextSentence ?? '');
    _notes = TextEditingController(text: c?.notes ?? '');
  }

  @override
  void dispose() {
    _front.dispose();
    _reading.dispose();
    _back.dispose();
    _example.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final front = _front.text.trim();
    final clash = widget.store.findByExpression(front);
    if (clash != null && clash.id != widget.card?.id) {
      setState(() => _error = 'A card with this front already exists.');
      return;
    }

    final reading = _reading.text.trim();
    final back = _back.text.trim();
    final example = _example.text.trim();
    final notes = _notes.text.trim();

    SrsCard saved;
    if (widget.card case final existing?) {
      saved = existing.copyWith(
        expression: front,
        reading: reading,
        glossesJson: back,
        contextSentence: example,
        notes: notes,
      );
      widget.store.updateCard(saved);
    } else {
      final id = widget.store.insertCard(
        expression: front,
        reading: reading,
        glossesJson: back,
        contextSentence: example,
        notes: notes,
        nowMs: DateTime.now().millisecondsSinceEpoch,
        languageCode: widget.languageCode,
      );
      saved =
          widget.store.cardById(id) ??
          SrsCard(
            id: id,
            expression: front,
            reading: reading,
            glossesJson: back,
            contextSentence: example,
            createdAt: DateTime.now().millisecondsSinceEpoch,
            due: DateTime.now().millisecondsSinceEpoch,
            state: SrsCardState.newCard,
            interval: 0,
            ease: 2.5,
            reps: 0,
            lapses: 0,
            remainingSteps: 2,
            notes: notes,
            languageCode: widget.languageCode,
          );
    }
    if (mounted) Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? 'New card' : 'Edit card'),
        centerTitle: true,
        actions: [
          TextButton(
            key: const ValueKey('card-save-button'),
            onPressed: _save,
            child: const Text('Save'),
          ),
        ],
      ),
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [cs.surfaceContainerLow, cs.surface],
          ),
        ),
        child: SafeArea(
          child: SettingsPageFrame(
            maxWidth: 640,
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                children: [
                  Icon(Icons.edit_note_rounded, size: 40, color: cs.primary),
                  const SizedBox(height: 8),
                  Text(
                    _isNew
                        ? 'Add a card to your deck'
                        : 'Make this card your own',
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'These are your cards. Editing them never changes the '
                    'dictionary or the lookup popup.',
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  _field(
                    controller: _front,
                    fieldKey: 'card-front-field',
                    label: 'Front',
                    hint: 'The word or phrase you want to recall',
                    icon: Icons.front_hand_outlined,
                    required: true,
                  ),
                  _field(
                    controller: _reading,
                    fieldKey: 'card-reading-field',
                    label: 'Reading (optional)',
                    hint: 'e.g. ふるい',
                    icon: Icons.text_fields_rounded,
                  ),
                  _field(
                    controller: _back,
                    fieldKey: 'card-back-field',
                    label: 'Back',
                    hint: 'The meaning or translation shown after Reveal',
                    icon: Icons.auto_stories_outlined,
                    required: true,
                    maxLines: 3,
                  ),
                  _field(
                    controller: _example,
                    fieldKey: 'card-example-field',
                    label: 'Example sentence (optional)',
                    hint: 'A short sentence using the word',
                    icon: Icons.chat_bubble_outline_rounded,
                    maxLines: 3,
                  ),
                  _field(
                    controller: _notes,
                    fieldKey: 'card-notes-field',
                    label: 'Your notes (optional)',
                    hint: 'A nuance, a mnemonic, a correction — anything you like',
                    icon: Icons.sticky_note_2_outlined,
                    maxLines: 4,
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.errorContainer.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(AppRadii.control),
                      ),
                      child: Text(
                        _error!,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  WideAction(
                    height: 44,
                    child: FilledButton.icon(
                      key: const ValueKey('card-save-wide-button'),
                      onPressed: _save,
                      icon: const Icon(Icons.check_rounded),
                      label: Text(_isNew ? 'Add card' : 'Save changes'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    required String fieldKey,
    bool required = false,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        key: ValueKey(fieldKey),
        controller: controller,
        maxLines: maxLines,
        textInputAction: maxLines > 1
            ? TextInputAction.newline
            : TextInputAction.next,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: Icon(icon, size: 20),
          border: const OutlineInputBorder(),
          filled: true,
        ),
        validator: required
            ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null
            : null,
      ),
    );
  }
}
