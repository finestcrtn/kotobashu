// TextTutor settings page, opened from the gear icon. Its own keys and page —
// nothing here touches the main app's settings.
library;

import 'package:flutter/material.dart';

class TextTutorSettingsPage extends StatefulWidget {
  const TextTutorSettingsPage({
    super.key,
    required this.speakAnswers,
    required this.autoTranslate,
    required this.autoExplain,
    required this.onChanged,
  });

  final bool speakAnswers;
  final bool autoTranslate;
  final bool autoExplain;

  /// Called with the complete new triple after any toggle.
  final void Function(bool speakAnswers, bool autoTranslate, bool autoExplain)
  onChanged;

  @override
  State<TextTutorSettingsPage> createState() => _TextTutorSettingsPageState();
}

class _TextTutorSettingsPageState extends State<TextTutorSettingsPage> {
  late bool _speak;
  late bool _autoTranslate;
  late bool _autoExplain;

  @override
  void initState() {
    super.initState();
    _speak = widget.speakAnswers;
    _autoTranslate = widget.autoTranslate;
    _autoExplain = widget.autoExplain;
  }

  void _notify() => widget.onChanged(_speak, _autoTranslate, _autoExplain);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('TextTutor settings')),
      body: ListView(
        children: [
          SwitchListTile(
            key: const ValueKey('text-tutor-setting-speak'),
            value: _speak,
            title: const Text('Speak answers'),
            subtitle: const Text(
              'Read the tutor reply aloud, using the same multi-language voice '
              'as the chat partner.',
            ),
            onChanged: (v) {
              setState(() => _speak = v);
              _notify();
            },
          ),
          SwitchListTile(
            key: const ValueKey('text-tutor-setting-auto-translate'),
            value: _autoTranslate,
            title: const Text('Auto translate'),
            subtitle: const Text(
              'Translate each new chunk automatically, as if you tapped '
              'Translate.',
            ),
            onChanged: (v) {
              setState(() => _autoTranslate = v);
              _notify();
            },
          ),
          SwitchListTile(
            key: const ValueKey('text-tutor-setting-auto-explain'),
            value: _autoExplain,
            title: const Text('Auto explain'),
            subtitle: const Text(
              'Explain each new chunk automatically — right after auto '
              'translate, or right away when auto translate is off.',
            ),
            onChanged: (v) {
              setState(() => _autoExplain = v);
              _notify();
            },
          ),
        ],
      ),
    );
  }
}
