import 'package:flutter/material.dart';

import '../../core/stt/language_pair.dart';
import '../../core/theme/app_theme.dart';
import '../../core/personality/personality_store.dart';

class PersonalitySettingsPage extends StatefulWidget {
  const PersonalitySettingsPage({
    super.key,
    required this.store,
    this.availablePairs = const [],
  });
  final PersonalityStore store;
  final List<String> availablePairs;

  @override
  State<PersonalitySettingsPage> createState() =>
      _PersonalitySettingsPageState();
}

class _PersonalitySettingsPageState extends State<PersonalitySettingsPage> {
  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return Scaffold(
      appBar: AppBar(title: const Text('Personalities')),
      body: SettingsPageFrame(
        maxWidth: 900,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Text(
                'The selected personality is injected into the master prompt in place '
                'of {personality}. Prompts must be in English and must not mention any '
                'language-specific content, so they work across language pairs. A '
                'personality scoped to languages is used only when learning one of '
                'those languages; otherwise the default is used. Tap a persona to '
                'use it; the default persona shows its full prompt.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.only(bottom: 20),
                itemCount: store.personalities.length,
                itemBuilder: (context, i) {
                  final p = store.personalities[i];
                  final isActive = p.id == store.activeId;
                  return ListTile(
                    selected: isActive,
                    leading: Icon(
                      isActive ? Icons.check_circle : Icons.circle_outlined,
                      color: isActive
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                    title: Text(
                      p.name +
                          (p.builtin ? ' (default)' : '') +
                          (p.scope.isEmpty ? '' : '  [${p.scope.map(LanguagePair.nameOf).join(', ')}]'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      p.prompt,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () async {
                      if (p.builtin) {
                        await _viewPersonality(context, p, isActive);
                        return;
                      }
                      await store.setActive(p.id);
                      if (mounted) setState(() {});
                    },
                    trailing: p.builtin
                        ? null
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Edit ${p.name}',
                                icon: const Icon(Icons.edit, size: 20),
                                onPressed: () => _edit(context, p),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: 'Delete ${p.name}',
                                icon: const Icon(Icons.delete, size: 20),
                                onPressed: () async {
                                  await store.delete(p.id);
                                  if (mounted) setState(() {});
                                },
                              ),
                            ],
                          ),
                  );
                },
              ),
            ),
            // Same shape as "Add provider" on the AI settings page. It sits
            // below the list, but with a real gap and bottom inset so it does
            // not look glued to the bottom edge of the window.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: WideAction(
                child: FilledButton.tonalIcon(
                  key: const ValueKey('add-persona-button'),
                  onPressed: () => _edit(context, null),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add new persona'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _viewPersonality(
    BuildContext context,
    Personality personality,
    bool isActive,
  ) async {
    final activate = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('personality-view-dialog'),
        scrollable: true,
        title: Text(personality.name),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            child: SelectableText(personality.prompt),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Close'),
          ),
          if (!isActive)
            FilledButton(
              key: const ValueKey('personality-use-default'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Use this persona'),
            ),
        ],
      ),
    );
    if (activate == true) {
      await widget.store.setActive(personality.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _edit(BuildContext context, Personality? existing) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final promptCtrl = TextEditingController(text: existing?.prompt ?? '');
    bool allLangs = existing == null || existing.scope.isEmpty;
    final selectedPairs = <String>{...?existing?.scope};

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(
            existing == null ? 'New personality' : 'Edit personality',
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Name'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Checkbox(
                        value: allLangs,
                        onChanged: (v) => setS(() => allLangs = v ?? true),
                      ),
                      const Text('All language pairs'),
                    ],
                  ),
                  if (!allLangs) ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'When learning:',
                        style: Theme.of(ctx).textTheme.labelLarge,
                      ),
                    ),
                    ...widget.availablePairs.map(
                      (pairId) => CheckboxListTile(
                        dense: true,
                        title: Text(LanguagePair.nameOf(pairId)),
                        value: selectedPairs.contains(pairId),
                        onChanged: (v) => setS(() {
                          if (v == true) {
                            selectedPairs.add(pairId);
                          } else {
                            selectedPairs.remove(pairId);
                          }
                        }),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    'The intro "Personality - you are:" is added automatically. '
                    'Write only what follows it.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: promptCtrl,
                    minLines: 6,
                    maxLines: 12,
                    decoration: const InputDecoration(
                      labelText: 'Personality prompt (English)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Discard'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (saved != true) return;
    final name = nameCtrl.text.trim();
    final prompt = promptCtrl.text.trim();
    if (name.isEmpty || prompt.isEmpty) return;
    final scope = allLangs ? <String>[] : selectedPairs.toList();
    if (existing == null) {
      await widget.store.create(name: name, prompt: prompt, scope: scope);
    } else {
      await widget.store.update(
        Personality(
          id: existing.id,
          name: name,
          prompt: prompt,
          scope: scope,
          builtin: existing.builtin,
        ),
      );
    }
    if (mounted) setState(() {});
  }
}
