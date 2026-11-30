import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/llm/local_model.dart';
import '../../core/models/download_foreground.dart';
import '../../core/models/download_mode.dart';
import '../../core/debug/debug_log.dart';
import '../../core/models/model_downloader.dart';
import 'app_toast.dart';

/// Settings for choosing which local GGUF runs.
///
/// Three states per row, and the distinction is the whole point of the page:
/// **selected**, **available**, and **missing**. A missing model is shown, not
/// hidden — the user is allowed to know the app can run something it does not
/// have. Hiding it would make the catalogue look like an arbitrary list of two
/// on this machine.
class LocalModelSettingsPage extends StatefulWidget {
  const LocalModelSettingsPage({
    super.key,
    required this.selected,
    required this.onSelect,
    this.downloader,
    this.hfToken,
    this.models = LocalModelCatalog.all,
  });

  /// Platform catalogue. Defaults to the desktop GGUF list; Android passes its
  /// single LiteRT-LM entry.
  final List<LocalModel> models;

  /// When supplied, a model with no file on disk gets a download button.
  ///
  /// Optional so the page is still useful with nothing to download into — the
  /// selection mechanism does not depend on the network, which is why the two
  /// are separate arguments rather than one.
  final ModelDownloader? downloader;

  /// Sent only for a gated artifact. See [ModelArtifact.gated].
  final String? hfToken;

  /// Currently active model id.
  final String selected;

  /// Called with the new model's id. The caller owns restarting the server,
  /// because only it knows whether the app is currently on local AI.
  final Future<void> Function(LocalModel model) onSelect;

  @override
  State<LocalModelSettingsPage> createState() => _LocalModelSettingsPageState();
}

class _LocalModelSettingsPageState extends State<LocalModelSettingsPage> {
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Local model')),
        body: LocalModelSettingsBody(
          selected: widget.selected,
          onSelect: widget.onSelect,
          downloader: widget.downloader,
          hfToken: widget.hfToken,
          models: widget.models,
        ),
      );
}

/// The same model list, without a Scaffold, for embedding in the LLM hub.
class LocalModelSettingsBody extends StatefulWidget {
  const LocalModelSettingsBody({
    super.key,
    required this.selected,
    required this.onSelect,
    this.downloader,
    this.hfToken,
    this.models = LocalModelCatalog.all,
  });

  final ModelDownloader? downloader;
  final String? hfToken;
  final String selected;
  final Future<void> Function(LocalModel model) onSelect;
  final List<LocalModel> models;

  @override
  State<LocalModelSettingsBody> createState() => _LocalModelSettingsBodyState();
}

class _LocalModelSettingsBodyState extends State<LocalModelSettingsBody> {
  /// Resolved once in `initState`, not per build. `locate` stats the filesystem
  /// on every call, and a rebuild happens on every progress tick elsewhere in
  /// the app.
  late final Map<String, String?> _paths;

  /// The model the user last chose here, which may differ from the running one
  /// until the restart finishes. Showing the pending selection is honest about
  /// a switch that is still in progress.
  late String _selected = widget.selected;
  String? _busy;

  /// Live download state per model id, so two downloads can run at once and the
  /// list still rebuilds.
  final Map<String, DownloadProgress> _progress = {};
  final Map<String, String> _failures = {};

  /// Live cancellation tokens, so Cancel actually cancels.
  ///
  /// The first version kept a `Set<String>` of "models being cancelled", which
  /// cancelled nothing at all — the download carried on to 5 GB and the button
  /// did nothing visible. The token has to be the thing stored.
  final Map<String, CancellationToken> _cancels = {};

  @override
  void initState() {
    super.initState();
    _paths = {
      for (final m in widget.models) m.id: LocalModelCatalog.locate(m),
    };
  }

  Widget _forcedBanner(BuildContext context, ColorScheme cs) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: cs.errorContainer.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.science_outlined, size: 18, color: cs.onErrorContainer),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Re-download mode is on: files already on disk will be fetched '
            'again. Delete the "force-download" file to switch it off.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: cs.onErrorContainer),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SettingsPageFrame(
      maxWidth: 920,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        children: [
          // Forcing applies here too, not just in onboarding — so the switch
          // has to announce itself here as well, or switching models on this
          // screen silently re-fetches a gigabyte.
          if (DownloadMode.force) ...[
            _forcedBanner(context, cs),
            const SizedBox(height: 12),
          ],
          for (final m in widget.models) ...[
            _card(context, m, cs),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 8),
          Text(
            'Searched:\n${LocalModelCatalog.searchedPaths().join('\n')}',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: cs.outline),
          ),
          const SizedBox(height: 8),
          Text(
            'Set KOTOBA_MODELS_DIR to use a different folder.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: cs.outline),
          ),
        ],
      ),
    );
  }

  bool get _canDownload => widget.downloader != null;

  Widget _card(BuildContext context, LocalModel m, ColorScheme cs) {
    // Re-read presence on each build: after a download the row must flip from
    // "not downloaded" to selectable without the user leaving the page.
    final path = _paths[m.id] ?? LocalModelCatalog.locate(m);
    final available = path != null;
    final isSelected = m.id == _selected;
    final busy = _busy == m.id;
    final prog = _progress[m.id];
    final failure = _failures[m.id];
    final artifact = m.artifact;
    final downloading = prog != null;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: isSelected ? cs.primaryContainer : cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: isSelected ? cs.primary : cs.outlineVariant,
          width: isSelected ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        // A missing model is not selectable: selecting it would take the app
        // from a working model to no model at all.
        onTap: (!available || isSelected || busy) ? null : () => _select(m),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(
                  isSelected
                      ? Icons.check_circle
                      : available
                      ? Icons.circle_outlined
                      : Icons.cloud_download_outlined,
                  color: isSelected
                      ? cs.primary
                      : available
                      ? cs.outline
                      : cs.outlineVariant,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            m.displayName,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          m.sizeLabel,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: cs.outline),
                        ),
                        if (busy) ...[
                          const SizedBox(width: 8),
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      m.blurb,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    if (!available || downloading || failure != null)
                      ..._availability(
                        context,
                        m,
                        cs,
                        available,
                        artifact,
                        downloading,
                        prog,
                        failure,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The strip under a model that cannot be used yet: a download button, a live
  /// progress bar, or the reason it could not be fetched.
  List<Widget> _availability(
    BuildContext context,
    LocalModel m,
    ColorScheme cs,
    bool available,
    ModelArtifact? artifact,
    bool downloading,
    DownloadProgress? prog,
    String? failure,
  ) {
    if (downloading) {
      final pct = (prog!.fraction * 100).clamp(0.0, 100.0);
      final mbps = prog.bytesPerSecond / 1000000;
      return [
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: prog.total > 0 ? prog.fraction : null,
            minHeight: 6,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                '${pct.toStringAsFixed(0)}%  ·  '
                '${_humanBytes(prog.received)} of ${_humanBytes(prog.total)}  ·  '
                '${mbps.toStringAsFixed(1)} MB/s'
                '${prog.eta != null ? '  ·  ${_humanDuration(prog.eta!)} left' : ''}'
                '${prog.resumed ? '  ·  resumed' : ''}',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            TextButton(
              onPressed: () => _cancel(m),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ];
    }

    if (available) return const [];

    return [
      const SizedBox(height: 8),
      if (failure != null)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: cs.errorContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            failure,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: cs.onErrorContainer),
          ),
        ),
      if (artifact == null)
        Text(
          'Not downloaded. There is no verified download source for this model'
          '\n(${m.fileName}). Put the file in the models folder, or pick a '
          'different model.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: cs.outline),
        )
      else if (_canDownload)
        Row(
          children: [
            FilledButton.tonalIcon(
              onPressed: () => _download(m, artifact),
              icon: const Icon(Icons.download_rounded, size: 18),
              label: Text('Download ${m.sizeLabel}'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                artifact.gated
                    ? 'Requires a Hugging Face token and licence acceptance.'
                    : 'Free to download. ${artifact.licence} licence.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: cs.outline),
              ),
            ),
          ],
        )
      else
        Text(
          'Not downloaded — ${m.fileName}',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: cs.outline),
        ),
    ];
  }

  String _humanBytes(int b) {
    if (b >= 1000000000) return '${(b / 1e9).toStringAsFixed(2)} GB';
    if (b >= 1000000) return '${(b / 1e6).toStringAsFixed(0)} MB';
    if (b >= 1000) return '${(b / 1e3).toStringAsFixed(0)} kB';
    return '$b B';
  }

  String _humanDuration(Duration d) {
    if (d.inHours >= 1) return '${d.inHours}h ${d.inMinutes.remainder(60)}m';
    if (d.inMinutes >= 1) return '${d.inMinutes}m';
    return '${d.inSeconds}s';
  }

  Future<void> _download(LocalModel m, ModelArtifact a) async {
    final dl = widget.downloader;
    if (dl == null) return;
    _failures.remove(m.id);
    // Reaped up front: an abandoned `.part` from a previous session is dead
    // weight, and the one on this machine sat there for two months.
    await dl.reapAbandonedParts();
    final token = CancellationToken();
    _cancels[m.id] = token;
    await DownloadForeground.start(
      'Downloading ${m.displayName}',
      totalBytes: a.sizeBytes,
    );
    try {
      await dl.download(
        a,
        hfTokenOverride: widget.hfToken,
        cancel: token,
        onProgress: (p) {
          DownloadForeground.update(p);
          if (mounted) setState(() => _progress[m.id] = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _progress.remove(m.id);
        _paths[m.id] = LocalModelCatalog.locate(m);
      });
      showAppToast(
        context,
        'Downloaded ${m.displayName}.',
        icon: Icons.check_circle_outline_rounded,
      );
    } on DownloadException catch (e) {
      if (!mounted) return;
      setState(() {
        _progress.remove(m.id);
        _failures[m.id] = e.message;
      });
    } catch (e, st) {
      // Not a DownloadException — network, filesystem, SSL. Show it rather
      // than swallowing it: a button that does nothing is worse than a button
      // that says what went wrong.
      DebugLog.log('MODEL-DL', 'unexpected: $e\n$st');
      if (!mounted) return;
      setState(() {
        _progress.remove(m.id);
        _failures[m.id] = '$e';
      });
    } finally {
      _cancels.remove(m.id);
      await DownloadForeground.stop();
    }
  }

  void _cancel(LocalModel m) {
    // The token is polled between chunks, so cancelling takes effect within one
    // chunk rather than after a 5 GB transfer finishes.
    _cancels[m.id]?.cancel();
  }

  Future<void> _select(LocalModel m) async {
    setState(() => _busy = m.id);
    try {
      await widget.onSelect(m);
      if (!mounted) return;
      setState(() => _selected = m.id);
      showAppToast(
        context,
        'Switched to ${m.displayName}.',
        icon: Icons.memory_rounded,
      );
    } catch (e) {
      if (!mounted) return;
      showAppToast(
        context,
        'Could not switch: $e',
        icon: Icons.error_outline_rounded,
        duration: const Duration(seconds: 6),
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }
}
