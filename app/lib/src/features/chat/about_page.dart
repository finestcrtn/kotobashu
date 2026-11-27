// About / Sources page (Phase 11f): persistent in-app acknowledgment of the
// dictionary data the tap-to-look-up feature uses.
//
// Kotoba ships with JMnedict (Japanese proper nouns). JMnedict is published by
// the Electronic Dictionary Research and Development Group (EDRDG) under CC
// BY-SA 4.0 — this page is that license's "reasonable manner" attribution.
// It also shows the stats of the installed dictionary when one is open.
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../lookup/dictionary_data.dart';
import '../lookup/dictionary_store.dart';

/// About/Sources page: app credits + dictionary data attribution.
class AboutPage extends StatelessWidget {
  const AboutPage({super.key, this.store});

  /// The open dictionary store (optional) — used only to display the installed
  /// dictionary's stats (title, revision, term count).
  final DictionaryStore? store;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final info = store?.info;

    return Scaffold(
      appBar: AppBar(title: const Text('About & Sources')),
      body: SettingsPageFrame(
        maxWidth: 760,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // One-colour mark, tinted to the active theme as the brand
            // guidelines require inside the app (the two-colour master is for
            // marketing and the GitHub page).
            Center(
              child: Image.asset(
                'assets/brand/kotobashu-symbol.png',
                width: 44,
                height: 44,
                color: cs.primary,
                colorBlendMode: BlendMode.srcIn,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Kotobashu',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'A language-learning speaking partner.',
              style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Text(
              'Dictionaries',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            _AttributionCard(
              scheme: cs,
              title: info?.title ?? 'JMnedict / Jitendex',
              body:
                  'The tap-a-word dictionary look-up uses Jitendex — a free, '
                  'open, CC BY-SA 4.0 licensed Japanese-to-English dictionary '
                  'by Stephen Kraus. Jitendex is built on material from the '
                  'EDRG (Electronic Dictionary Research and Development Group) '
                  'JMdict/EDICT database and from Tatoeba example sentences '
                  '(CC BY 2.0 FR).\n\n'
                  'Jitendex data is used with permission and distributed under '
                  'the Creative Commons Attribution-ShareAlike 4.0 International '
                  'licence (CC BY-SA 4.0).\n\n'
                  'https://jitendex.org\n'
                  'https://www.edrdg.org/jmdict/edict_doc.html\n'
                  'https://tatoeba.org/',
            ),
            if (info != null) ...[
              const SizedBox(height: 16),
              _InstalledCard(scheme: cs, info: info),
            ],
            const SizedBox(height: 20),
            Text(
              'Everything else',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'All other text, speech, and transcription in this app is '
              'generated locally on your machine by the models and services you '
              'configure. No third-party data files are bundled.',
              style: TextStyle(fontSize: 14, height: 1.5, color: cs.onSurface),
            ),
          ],
        ),
      ),
    );
  }
}

class _AttributionCard extends StatelessWidget {
  const _AttributionCard({
    required this.scheme,
    required this.title,
    required this.body,
  });

  final ColorScheme scheme;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: scheme.primary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows the actually-installed dictionary metadata when a store is open.
class _InstalledCard extends StatelessWidget {
  const _InstalledCard({required this.scheme, required this.info});

  final ColorScheme scheme;
  final DictionaryInfo info;

  @override
  Widget build(BuildContext context) {
    final entries = [
      ('Dictionary', info.title),
      ('Revision', info.revision),
      ('Format', 'v${info.format}'),
      ('Terms', '${info.termCount}'),
      ('Tags', '${info.tagCount}'),
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, value) in entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
