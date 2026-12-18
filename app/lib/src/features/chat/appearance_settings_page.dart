// Appearance settings — dedicated page for choosing a color theme and the
// light/dark mode. Visual only: selection is persisted by the host via the two
// callbacks, and the active MaterialApp rebuilds through AppThemeController.
import 'package:flutter/material.dart';

import '../../core/lang/pair_config.dart';
import '../../core/theme/app_theme.dart';

/// Compact switch for running the grammar proofreader after every reply.
/// Off by default; when it is off the last user bubble offers a manual button
/// instead. Listens to the notifier so it flips inside the open settings menu.
class AutoGrammarCheckSwitch extends StatelessWidget {
  const AutoGrammarCheckSwitch({super.key, required this.onChanged});

  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AutoGrammarCheckController.enabled,
      builder: (context, enabled, _) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: const Text('Auto grammar check'),
        secondary: const Icon(Icons.spellcheck_rounded),
        value: enabled,
        onChanged: onChanged,
      ),
    );
  }
}

/// Compact switch for the optional online TTS provider. Mirrors the other two
/// toggles in the settings hub: it listens to the static notifier so it flips
/// inside the already-open popup, while the host persists the choice.
/// Compact switch for the "How to say that" tool's automatic explanation.
/// On by default; when off, the popup offers a manual "Explain translation"
/// button instead. Listens to the notifier so it flips inside the open menu.
class HowToSayAutoExplainSwitch extends StatelessWidget {
  const HowToSayAutoExplainSwitch({super.key, required this.onChanged});

  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: HowToSayAutoExplainController.enabled,
      builder: (context, enabled, _) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: const Text('Auto-explain phrases'),
        secondary: const Icon(Icons.auto_stories_outlined),
        value: enabled,
        onChanged: onChanged,
      ),
    );
  }
}

class OnlineTtsSwitch extends StatelessWidget {
  const OnlineTtsSwitch({super.key, required this.onChanged});

  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: OnlineTtsController.enabled,
      builder: (context, enabled, _) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: const Text('Online voice'),
        secondary: const Icon(Icons.cloud_outlined),
        value: enabled,
        onChanged: onChanged,
      ),
    );
  }
}

class AppearanceSettingsPage extends StatefulWidget {
  const AppearanceSettingsPage({
    super.key,
    required this.preset,
    required this.mode,
    required this.onPresetChanged,
    required this.onModeChanged,
  });

  final ThemePreset preset;
  final ThemeMode mode;
  final ValueChanged<ThemePreset> onPresetChanged;
  final ValueChanged<ThemeMode> onModeChanged;

  @override
  State<AppearanceSettingsPage> createState() => _AppearanceSettingsPageState();
}

/// The compact switch used in the main settings menu. It listens directly to
/// [AppThemeController.themeMode] so tapping it updates immediately even while
/// the popup menu route is open (the parent does not rebuild that route).
class ThemeModeSwitch extends StatelessWidget {
  const ThemeModeSwitch({super.key, required this.onChanged});

  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppThemeController.themeMode,
      builder: (context, mode, _) {
        final isDark = mode == ThemeMode.dark;
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Dark theme'),
          secondary: Icon(
            isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
          ),
          value: isDark,
          onChanged: (enabled) =>
              onChanged(enabled ? ThemeMode.dark : ThemeMode.light),
        );
      },
    );
  }
}

/// The compact switch in the settings menu. Mirrors [ThemeModeSwitch]: the
/// popup route does not rebuild with the page, so it listens to the static
/// notifier and updates immediately when tapped.
class OnlineTranslationsSwitch extends StatelessWidget {
  const OnlineTranslationsSwitch({super.key, required this.onChanged});

  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: OnlineTranslationsController.enabled,
      builder: (context, enabled, _) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: const Text('Online translations'),
        secondary: const Icon(Icons.translate_rounded),
        value: enabled,
        onChanged: onChanged,
      ),
    );
  }
}

/// Quick switch for the tap-to-translate backend. The full choice also lives
/// in AI Settings → Word lookup; this compact version listens to the same
/// notifier so it flips inside the open popup menu without a page rebuild.
class WordLookupSourceSwitch extends StatelessWidget {
  const WordLookupSourceSwitch({super.key, required this.onChanged});

  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: WordLookupSourceController.source,
      builder: (context, source, _) {
        final isLlm = source == kWordLookupSourceLlm;
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('LLM word lookup'),
          secondary: const Icon(Icons.psychology_outlined),
          value: isLlm,
          onChanged: (value) =>
              onChanged(value ? kWordLookupSourceLlm : kWordLookupSourceGoogle),
        );
      },
    );
  }
}

class _AppearanceSettingsPageState extends State<AppearanceSettingsPage> {
  late ThemePreset _preset = widget.preset;
  late ThemeMode _mode = widget.mode;

  void _selectPreset(ThemePreset value) {
    if (value.id == _preset.id) return;
    setState(() => _preset = value);
    widget.onPresetChanged(value);
  }

  void _selectMode(ThemeMode value) {
    if (value == _mode) return;
    setState(() => _mode = value);
    widget.onModeChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Appearance')),
      body: SettingsPageFrame(
        maxWidth: 820,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            // Brightness first, as on the onboarding theme page: it changes
            // every swatch below, so it has to be read before them.
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'Brightness',
                style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            Padding(
              padding: EdgeInsets.zero,
              child: SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: Icon(Icons.light_mode_outlined),
                    label: Text('Light'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: Icon(Icons.dark_mode_outlined),
                    label: Text('Dark'),
                  ),
                ],
                selected: <ThemeMode>{_mode},
                onSelectionChanged: (values) {
                  if (values.isNotEmpty) _selectMode(values.first);
                },
              ),
            ),
            const Divider(height: 24),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'Color theme',
                style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'Every theme has a light and dark variant. Tool actions keep '
                'their own color in every theme, so Hint, Translate, Suggest '
                'and Replay are always easy to tell apart.',
                style: text.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            for (final preset in kThemePresets)
              _PresetTile(
                preset: preset,
                selected: preset.id == _preset.id,
                onTap: () => _selectPreset(preset),
              ),
            const SizedBox(height: 8),
            _ToolPreview(palette: _preset.paletteFor(_brightness)),
          ],
        ),
      ),
    );
  }

  Brightness get _brightness =>
      _mode == ThemeMode.dark ? Brightness.dark : Brightness.light;
}

class _PresetTile extends StatelessWidget {
  const _PresetTile({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final ThemePreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final palette = preset.paletteFor(Theme.of(context).brightness);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.control),
        side: BorderSide(
          color: selected ? cs.primary : cs.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: ListTile(
        selected: selected,
        onTap: onTap,
        leading: _Swatch(palette: palette),
        title: Text(
          preset.label,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: selected ? cs.primary : cs.onSurface,
          ),
        ),
        subtitle: Text(
          preset.description,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
        trailing: selected
            ? Icon(Icons.check_circle_rounded, color: cs.primary, size: 22)
            : Icon(Icons.circle_outlined, color: cs.onSurfaceVariant, size: 20),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.palette});

  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40,
      height: 40,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(child: ColoredBox(color: palette.primary)),
                  Expanded(child: ColoredBox(color: palette.secondary)),
                ],
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(child: ColoredBox(color: palette.translate)),
                  Expanded(child: ColoredBox(color: palette.suggest)),
                  Expanded(child: ColoredBox(color: palette.hint)),
                  Expanded(child: ColoredBox(color: palette.replay)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolPreview extends StatelessWidget {
  const _ToolPreview({required this.palette});

  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Tool colors',
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(context, 'Hint', palette.hint, brightness),
              _chip(context, 'Translate', palette.translate, brightness),
              _chip(context, 'Suggest', palette.suggest, brightness),
              _chip(context, 'Replay', palette.replay, brightness),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(
    BuildContext context,
    String label,
    Color color,
    Brightness brightness,
  ) {
    final surface = Theme.of(context).colorScheme.surface;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          color.withValues(alpha: brightness == Brightness.dark ? 0.18 : 0.14),
          surface,
        ),
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
