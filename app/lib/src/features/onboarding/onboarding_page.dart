import 'package:flutter/material.dart';

import '../../core/llm/local_model.dart';
import '../../core/models/model_downloader.dart';
import '../../core/models/resource_manifest.dart';
import '../../core/storage/app_paths.dart';

/// First-launch setup: choose a chat model, then fetch what is missing.
///
/// **Always runs on first launch, and never auto-downloads.** Jan stopped
/// auto-downloading in v0.8.3 so the user gets "a moment to review the
/// selection" — and with a 4.87 GB default, starting without being asked is not
/// defensible on any platform.
///
/// What it does before the click, because nothing else in the surveyed set does:
/// **checks free disk and free RAM** and says so plainly. Ollama only discovers
/// `ENOSPC` by hitting it mid-write, which with this model means an hour of
/// download ending at 99%.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({
    super.key,
    required this.paths,
    required this.selectedModelId,
    required this.onComplete,
    this.onUseCloud,
  });

  final AppPaths paths;

  /// Pre-selected. The recommendation, so the common case is one tap.
  final String selectedModelId;

  /// Called with the chosen model id. Persisting and booting is the caller's
  /// job — this widget owns the conversation, not the app's startup.
  final void Function(String modelId, bool fetched) onComplete;

  /// "Skip and use a cloud provider instead."
  final VoidCallback? onUseCloud;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  late String _modelId = widget.selectedModelId;
  final Map<String, DownloadProgress> _progress = {};
  final Map<String, String> _failures = {};
  final Map<String, CancellationToken> _cancels = {};
  bool _busy = false;
  bool _fetchedAnything = false;

  LocalModel get _model => LocalModelCatalog.resolveId(_modelId);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final manifest = ResourceManifest(paths: widget.paths, chatModel: _model);
    final preflight = ResourcePreflight.measure(
      needBytes: manifest.totalBytes,
      ramRequiredBytes: _model.sizeBytes,
    );

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
          children: [
            Text('Welcome to Kotoba',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text(
              'Everything runs on this machine. Kotoba needs to download the '
              'models first — once, then never again.',
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 26),
            _section(context, 'Chat model'),
            const SizedBox(height: 10),
            for (final m in LocalModelCatalog.all) ...[
              _modelRow(context, m, manifest),
              const SizedBox(height: 10),
            ],
            const SizedBox(height: 20),
            _section(context, 'Also needed'),
            const SizedBox(height: 10),
            for (final item in manifest.items().where((i) => i.id != 'llm'))
              _resourceRow(context, item, cs),
            if (_model.artifact == null)
              _notice(context,
                  'No download source is known for this model, so it cannot be '
                  'set up automatically. Pick another, or use a cloud provider.',
                  cs),
            const SizedBox(height: 18),
            _preflight(context, preflight, manifest, cs),
            const SizedBox(height: 18),
            _notice(
              context,
              'Running the chat model on this machine also needs the local '
              'inference engine, which is not yet available for this platform. '
              'Voice and dictation work either way.',
              cs,
              icon: Icons.info_outline_rounded,
            ),
            const SizedBox(height: 22),
            _actions(context, preflight, cs),
            if (_failures.isNotEmpty) ...[
              const SizedBox(height: 14),
              for (final e in _failures.entries)
                _notice(context, '${_label(e.key)}: ${e.value}', cs,
                    icon: Icons.error_outline_rounded, isError: true),
            ],
          ],
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String t) => Text(
        t,
        style: Theme.of(context)
            .textTheme
            .titleSmall
            ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 0.4),
      );

  Widget _modelRow(BuildContext context, LocalModel m, ResourceManifest manifest) {
    final cs = Theme.of(context).colorScheme;
    final selected = m.id == _modelId;
    final has = m.artifact != null && _llmPresent(m);
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: selected ? cs.primary.withValues(alpha: 0.08) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
            color: selected ? cs.primary : cs.outlineVariant,
            width: selected ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: _busy ? null : () => setState(() => _modelId = m.id),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 6),
                child: Icon(
                  selected
                      ? Icons.check_circle
                      : Icons.circle_outlined,
                  color: selected ? cs.primary : cs.outline,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(m.displayName,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600)),
                        ),
                        const SizedBox(width: 8),
                        Text(m.sizeLabel,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: cs.outline)),
                        if (has) ...[
                          const SizedBox(width: 8),
                          Icon(Icons.offline_pin_outlined,
                              size: 14, color: cs.outline),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(m.blurb,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _llmPresent(LocalModel m) =>
      LocalModelCatalog.locate(m) != null && m.artifact != null;

  Widget _resourceRow(BuildContext context, ResourceItem item, ColorScheme cs) {
    final done = item.isPresent(widget.paths);
    final prog = _progress[item.id];
    final failing = _failures[item.id];

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                done
                    ? Icons.check_circle_outline
                    : (prog != null ? Icons.downloading : Icons.circle_outlined),
                size: 20,
                color: done ? cs.primary : cs.outline,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.label,
                        style: Theme.of(context).textTheme.titleSmall),
                    Text(item.why,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
              Text(formatBytes(item.bytes),
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.outline)),
            ],
          ),
          if (prog != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: prog.total > 0 ? prog.fraction : null,
                minHeight: 5,
              ),
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${(prog.fraction * 100).toStringAsFixed(0)}%'
                    '${prog.eta != null ? '  ·  ${_dur(prog.eta!)} left' : ''}',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
                TextButton(
                  onPressed: () => _cancels[item.id]?.cancel(),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ] else if (failing != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 30),
              child: Text(failing,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.error)),
            ),
        ],
      ),
    );
  }

  Widget _preflight(BuildContext context, ResourcePreflight pre,
      ResourceManifest manifest, ColorScheme cs) {
    if (pre.freeBytes == 0 && pre.ramTotalBytes == 0) {
      return const SizedBox.shrink();
    }
    final pending = manifest.pending;
    final ok = pre.ok || pending.isEmpty;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ok
            ? cs.primary.withValues(alpha: 0.06)
            : cs.errorContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(ok ? Icons.check_circle_outline : Icons.warning_amber_rounded,
                  size: 18, color: ok ? cs.primary : cs.onErrorContainer),
              const SizedBox(width: 8),
              Text(ok ? 'Ready to download' : 'Not enough space',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(color: ok ? cs.primary : cs.onErrorContainer)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${formatBytes(manifest.totalBytes)} to download'
            '${pre.freeBytes > 0 ? '  ·  ${formatBytes(pre.freeBytes)} free on disk' : ''}'
            '${pre.ramTotalBytes > 0 ? '  ·  ${formatBytes(pre.ramTotalBytes)} RAM' : ''}',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
          for (final p in pre.problems)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(p,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onErrorContainer)),
            ),
        ],
      ),
    );
  }

  Widget _actions(
      BuildContext context, ResourcePreflight pre, ColorScheme cs) {
    final manifest = ResourceManifest(paths: widget.paths, chatModel: _model);
    final pending = manifest.pending;
    final canGo = pending.isEmpty || (pre.ok && !_busy);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton(
          onPressed: !canGo
              ? null
              : () => pending.isEmpty
                  ? widget.onComplete(_modelId, _fetchedAnything)
                  : _fetchAll(manifest),
          child: _busy
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(pending.isEmpty
                  ? 'Start'
                  : 'Download ${formatBytes(manifest.totalBytes)} and start'),
        ),
        const SizedBox(height: 8),
        if (widget.onUseCloud != null)
          TextButton(
            onPressed: _busy ? null : widget.onUseCloud,
            child: const Text('Skip for now and use a cloud provider'),
          ),
      ],
    );
  }

  Widget _notice(BuildContext context, String text, ColorScheme cs,
      {IconData icon = Icons.info_outline_rounded, bool isError = false}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isError
            ? cs.errorContainer.withValues(alpha: 0.35)
            : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: isError ? cs.onErrorContainer : cs.outline),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: isError ? cs.onErrorContainer : cs.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }

  String _label(String id) => switch (id) {
        'llm' => 'Chat model',
        'tts' => 'Voice',
        'stt' => 'Dictation',
        _ => id,
      };

  String _dur(Duration d) => d.inMinutes >= 1
      ? '${d.inMinutes}m ${d.inSeconds.remainder(60)}s'
      : '${d.inSeconds}s';

  /// Fetches every pending required item, one at a time.
  ///
  /// Sequential, not parallel: three concurrent multi-hundred-MB downloads on a
  /// fresh connection is how you get three slow ones instead of one fast one,
  /// and the voice is small enough that it should be finished before the chat
  /// model starts.
  Future<void> _fetchAll(ResourceManifest manifest) async {
    setState(() => _busy = true);
    for (final item in manifest.pending) {
      final token = CancellationToken();
      _cancels[item.id] = token;
      try {
        for (final a in item.artifacts) {
          if (!ResourceItem.present(widget.paths, a, item.family)) {
            await item.downloaderFor(widget.paths).download(
                  a,
                  cancel: token,
                  onProgress: (p) {
                    if (mounted) setState(() => _progress[item.id] = p);
                  },
                );
          }
        }
        if (mounted) {
          setState(() {
            _progress.remove(item.id);
            _failures.remove(item.id);
            _fetchedAnything = true;
          });
        }
      } on DownloadException catch (e) {
        if (mounted) {
          setState(() {
            _progress.remove(item.id);
            _failures[item.id] = e.message;
          });
        }
        break;
      } finally {
        _cancels.remove(item.id);
      }
    }
    if (mounted) setState(() => _busy = false);
    if (_failures.isEmpty && mounted) widget.onComplete(_modelId, _fetchedAnything);
  }
}
