// One home for every AI/LLM setting.
//
// There used to be three separate destinations (a Local/Online picker dialog,
// an "LLM" provider page and a "Local model" page) with links scattered between
// them and the chat's empty states. This page puts the Local/Online choice at
// the top and shows the relevant settings inline below, while still embedding
// the exact same bodies the old standalone pages used.
library;

import 'package:flutter/material.dart';

import '../../core/llm/local_model.dart';
import '../../core/llm/provider_store.dart';
import '../../core/models/model_downloader.dart';
import '../../core/platform/app_platform.dart';
import '../../core/theme/app_theme.dart';
import 'local_model_settings.dart';
import 'provider_settings.dart';

/// Keep these in sync with `_providerLocal` / `_providerOnline` in chat_page.
const String llmModeLocal = 'local';
const String llmModeOnline = 'online';

class LlmSettingsPage extends StatefulWidget {
  const LlmSettingsPage({
    super.key,
    required this.mode,
    required this.providerStore,
    required this.selectedModel,
    required this.onSelectModel,
    required this.onModeChanged,
    required this.onProvidersChanged,
    this.initialSection,
    this.downloader,
    this.hfToken,
    this.wordLookupSource = 'google',
    this.onWordLookupSourceChanged,
  });

  /// The provider the app is actually running on right now.
  final String mode;

  /// Preselects a section when the caller is an empty-state button.
  final String? initialSection;

  final ProviderStore providerStore;
  final String selectedModel;
  final Future<void> Function(LocalModel model) onSelectModel;

  /// Applies a real provider switch (stops/starts engines, writes config).
  final Future<void> Function(String mode) onModeChanged;

  /// Reloads provider state in the host after an add/edit/remove/set-active.
  final Future<void> Function() onProvidersChanged;

  final ModelDownloader? downloader;
  final String? hfToken;

  /// Always visible. Dictionary-backed pairs ignore it by design.
  final String wordLookupSource;
  final Future<void> Function(String source)? onWordLookupSourceChanged;

  @override
  State<LlmSettingsPage> createState() => _LlmSettingsPageState();
}

class _LlmSettingsPageState extends State<LlmSettingsPage> {
  late String _section;
  late String _appliedMode;
  bool _busy = false;

  /// Bumped when returning from a dedicated full page, so the embedded body
  /// rebuilds from disk instead of keeping a stale selection of its own.
  int _bodyEpoch = 0;

  @override
  void initState() {
    super.initState();
    // Android has no local engine; force the online section there.
    _section = AppPlatform.isAndroid ? llmModeOnline : (widget.initialSection ?? widget.mode);
    _appliedMode = AppPlatform.isAndroid ? llmModeOnline : widget.mode;
  }

  bool get _onlineIsSetUp => widget.providerStore.activeProvider != null;

  Future<void> _selectSection(String section) async {
    if (_busy || section == _section) return;
    if (AppPlatform.isAndroid && section == llmModeLocal) return;
    setState(() => _section = section);
    if (section == _appliedMode) return;
    // Selecting Online before any provider exists must not fire a doomed
    // warmup. The embedded provider list is right below — set one up there and
    // the switch is applied automatically by _providersChanged.
    if (section == llmModeOnline && !_onlineIsSetUp) return;
    await _applyMode(section);
  }

  Future<void> _applyMode(String mode) async {
    setState(() => _busy = true);
    try {
      await widget.onModeChanged(mode);
      if (!mounted) return;
      setState(() => _appliedMode = mode);
    } catch (_) {
      // The host reports switch failures; keep the section the user picked so
      // they can fix the underlying setup here instead of being bounced out.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _providersChanged() async {
    await widget.onProvidersChanged();
    if (!mounted) return;
    setState(() {});
    if (_section == llmModeOnline &&
        _onlineIsSetUp &&
        _appliedMode != llmModeOnline) {
      await _applyMode(llmModeOnline);
    }
  }

  Future<void> _openFullPage() async {
    final Widget page = (AppPlatform.isAndroid || _section == llmModeOnline)
        ? ProviderSettingsPage(store: widget.providerStore)
        : LocalModelSettingsPage(
            selected: widget.selectedModel,
            onSelect: widget.onSelectModel,
            downloader: widget.downloader,
            hfToken: widget.hfToken,
          );
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    await _providersChanged();
    if (mounted) setState(() => _bodyEpoch++);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final online = AppPlatform.isAndroid || _section == llmModeOnline;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Settings'),
        centerTitle: true,
        actions: [
          IconButton(
            key: const ValueKey('open-dedicated-settings'),
            tooltip: 'Open this section as a full page',
            icon: const Icon(Icons.open_in_full_rounded),
            onPressed: _openFullPage,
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
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: SettingsPageFrame(
                  maxWidth: 920,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Word lookup first: it is a separate decision from how
                      // replies are generated. Putting it in the middle split
                      // the LLM section in two and made the model/provider
                      // choices below read like a continuation of lookup.
                      Text(
                        'Word lookup',
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _sourceCard(
                              key: const ValueKey('lookup-source-google'),
                              source: 'google',
                              icon: Icons.flash_on_outlined,
                              title: 'Online API',
                              subtitle: 'Fast · cached · needs internet',
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _sourceCard(
                              key: const ValueKey('lookup-source-llm'),
                              source: 'llm',
                              icon: Icons.psychology_outlined,
                              title: 'LLM lookup',
                              subtitle: 'Context-aware · slower than API',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Pairs with a bundled dictionary always use it; this '
                        'choice applies to pairs without one.',
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const Divider(height: 24),
                      Text(
                        'How should replies be generated?',
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          if (!AppPlatform.isAndroid) ...[
                            Expanded(
                              child: _modeCard(
                                key: const ValueKey('llm-mode-local'),
                                mode: llmModeLocal,
                                icon: Icons.memory_rounded,
                                title: 'Local',
                                subtitle: 'Offline · runs on this device',
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: _modeCard(
                              key: const ValueKey('llm-mode-online'),
                              mode: llmModeOnline,
                              icon: Icons.cloud_outlined,
                              title: 'Online',
                              subtitle: _onlineIsSetUp
                                  ? widget.providerStore.activeProvider!.name
                                  : 'Cloud · not set up yet',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: online
                    ? ProviderSettingsBody(
                        key: ValueKey('online-body-$_bodyEpoch'),
                        store: widget.providerStore,
                        onChanged: _providersChanged,
                      )
                    : LocalModelSettingsBody(
                        key: ValueKey('local-body-$_bodyEpoch'),
                        selected: widget.selectedModel,
                        onSelect: widget.onSelectModel,
                        downloader: widget.downloader,
                        hfToken: widget.hfToken,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sourceCard({
    required Key key,
    required String source,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final cs = Theme.of(context).colorScheme;
    final selected = widget.wordLookupSource == source;
    return InkWell(
      key: key,
      onTap: widget.onWordLookupSourceChanged == null
          ? null
          : () => widget.onWordLookupSourceChanged!(source),
      borderRadius: BorderRadius.circular(AppRadii.control),
      child: AnimatedContainer(
        duration: AppMotion.durationFor(context, AppMotion.tap),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? cs.primaryContainer : cs.surface,
          borderRadius: BorderRadius.circular(AppRadii.control),
          border: Border.all(
            color: selected ? cs.primary : cs.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: selected ? cs.primary : cs.outline),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: selected ? cs.onPrimaryContainer : cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_circle_rounded, size: 20, color: cs.primary),
          ],
        ),
      ),
    );
  }

  Widget _modeCard({
    required Key key,
    required String mode,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final cs = Theme.of(context).colorScheme;
    final selected = _section == mode;
    final active = _appliedMode == mode;
    return InkWell(
      key: key,
      onTap: _busy ? null : () => _selectSection(mode),
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: AnimatedContainer(
        duration: AppMotion.durationFor(context, AppMotion.tap),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: selected ? cs.primaryContainer : cs.surface,
          borderRadius: BorderRadius.circular(AppRadii.card),
          border: Border.all(
            color: selected ? cs.primary : cs.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: selected ? cs.primary : cs.outline),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: selected ? cs.onPrimaryContainer : cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (active)
              Icon(Icons.check_circle_rounded, size: 18, color: cs.primary),
          ],
        ),
      ),
    );
  }
}
