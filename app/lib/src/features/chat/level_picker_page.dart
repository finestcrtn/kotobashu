import 'package:flutter/material.dart';

import '../../core/brain/prompts/level_prompt.dart';
import '../../core/theme/app_theme.dart';

/// Picks the player's level, 1 to 5.
///
/// The list shows each level's name AND the sentence that will actually be
/// injected, because "Level: 3" on its own tells the user nothing about what
/// choosing it does. Showing the injected text means the setting is legible
/// before it is chosen, and it doubles as the place to check that an edit to
/// `levels.json` took effect.
///
/// **Stateful on purpose**, for the same reason the voice page is: this is pushed
/// as a route, so its widget is built once at push time and is not rebuilt when
/// the route underneath calls `setState`. A stateless list would fire its
/// callback, write config.json, and then immediately render the old selection —
/// reading as a dead control.
class LevelPickerPage extends StatefulWidget {
  const LevelPickerPage({
    super.key,
    required this.level,
    required this.levels,
    required this.onLevelChanged,
  });

  /// The currently selected level, clamped on the way in.
  final int level;

  /// Everything available, normally 1..5 from `assets/levels.json`.
  final List<LevelInfo> levels;

  final ValueChanged<int> onLevelChanged;

  @override
  State<LevelPickerPage> createState() => _LevelPickerPageState();
}

class _LevelPickerPageState extends State<LevelPickerPage> {
  late int _level;

  @override
  void initState() {
    super.initState();
    _level = clampLevel(widget.level);
  }

  void _select(int v) {
    final c = clampLevel(v);
    if (c == _level) return;
    setState(() => _level = c);
    widget.onLevelChanged(c);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final levels = widget.levels;
    return Scaffold(
      appBar: AppBar(title: const Text('Level'), leading: const BackButton()),
      body: SettingsPageFrame(
        maxWidth: 760,
        child: levels.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'No levels are available. assets/levels.json did not load, so '
                    'nothing can be injected into the master prompt yet.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
              )
            : RadioGroup<int>(
                groupValue: _level,
                onChanged: (v) {
                  if (v != null) _select(v);
                },
                child: ListView(
                  padding: const EdgeInsets.only(top: 12, bottom: 24),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        'This is sent to the model in place of {level} in the '
                        'master prompt. It changes the next reply, not this '
                        'screen.',
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                    for (final l in levels)
                      RadioListTile<int>(
                        key: ValueKey('level-${l.level}'),
                        value: l.level,
                        title: Text('${l.level}. ${l.name}'),
                        // [LevelInfo.blurb], never [LevelInfo.text]: this is the
                        // short "what this level means" line, not the rule block
                        // the model receives. Showing the rules here made the list
                        // unreadable, and it meant a prompt-wording change
                        // silently rewrote the settings copy too.
                        subtitle: Text(
                          l.blurb,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}
