// A tiny generic host for settings rows. The Speak miniapp's gear menu already
// owns every global setting (theme, AI, voice, pair, about) plus its own rows.
// Extracting the rows (not their wiring) lets any miniapp open the SAME global
// settings entries in a full page without re-implementing the callbacks.
library;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

class SettingsEntry {
  const SettingsEntry({
    this.value,
    required this.child,
    this.height,
  });

  /// Null for inline widgets (switches) that do not navigate.
  final String? value;
  final Widget child;
  final double? height;
}

class SettingsEntriesPage extends StatelessWidget {
  const SettingsEntriesPage({
    super.key,
    required this.title,
    required this.entries,
    required this.onSelected,
  });

  final String title;
  final List<SettingsEntry> entries;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title), centerTitle: true),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Theme.of(context).colorScheme.surfaceContainerLow,
              Theme.of(context).colorScheme.surface,
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: entries.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final entry = entries[i];
                  if (entry.value == null) {
                    return SizedBox(height: entry.height ?? 56, child: entry.child);
                  }
                  return InkWell(
                    onTap: () => onSelected(entry.value!),
                    child: entry.child,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
