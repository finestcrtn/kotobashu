// Settings → Dictation: TinyASR is not part of the APK, so an existing
// install (or a user who skipped/migrated models) can download/repair the
// 17 grouped language packs + shared LID/VAD/paragraph files here.
//
// Uses the same verified, resumable ModelDownloader as onboarding and the
// LLM/Voice cards; the language packs the active pair needs are highlighted.
library;

import 'package:flutter/material.dart';

import '../../core/models/download_foreground.dart';
import '../../core/models/model_downloader.dart';
import '../../core/models/stt_model_catalog.dart';
import '../../core/stt/language_pair.dart';
import '../../core/theme/app_theme.dart';
import '../chat/app_toast.dart';

class DictationSettingsPage extends StatelessWidget {
  const DictationSettingsPage({
    super.key,
    required this.pair,
    required this.missing,
    required this.neededBytes,
    required this.downloader,
    required this.onDownloaded,
  });

  final LanguagePair pair;

  /// Artifacts currently missing on disk.
  final List<ModelArtifact> missing;
  final int neededBytes;
  final ModelDownloader downloader;
  final Future<void> Function()? onDownloaded;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ready = missing.isEmpty;
    final pairPacks =
        SttModelCatalog.packsForPair(pair.native_, pair.target);
    return Scaffold(
      appBar: AppBar(title: const Text('Dictation'), centerTitle: true),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              cs.surfaceContainerLow,
              cs.surface,
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    '${pair.native_}/${pair.target}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Language packs for this pair: '
                    '${pairPacks.isEmpty ? 'none' : pairPacks.map((p) => p.fileName).join(', ')}',
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  if (ready)
                    Row(
                      children: [
                        Icon(Icons.check_circle_outline_rounded,
                            color: cs.primary, size: 20),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'TinyASR language packs are installed. '
                            'Offline dictation is ready.',
                          ),
                        ),
                      ],
                    )
                  else ...[
                    Text(
                      'TinyASR listens through Silero VAD, identifies the '
                      'spoken language with tinylid (restricted to your two '
                      'selected languages), and decodes with the single '
                      'grouped pack for that language.',
                      style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${missing.length} of ${SttModelCatalog.all.length} '
                      'files missing · ${formatBytes(neededBytes)} · '
                      'Apache-2.0 weights (Silero VAD MIT).',
                      style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 12),
                    _DictationDownloadCard(
                      missing: missing,
                      neededBytes: neededBytes,
                      downloader: downloader,
                      onDownloaded: onDownloaded,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DictationDownloadCard extends StatefulWidget {
  const _DictationDownloadCard({
    required this.missing,
    required this.neededBytes,
    required this.downloader,
    this.onDownloaded,
  });

  final List<ModelArtifact> missing;
  final int neededBytes;
  final ModelDownloader downloader;
  final Future<void> Function()? onDownloaded;

  @override
  State<_DictationDownloadCard> createState() => _DictationDownloadCardState();
}

class _DictationDownloadCardState extends State<_DictationDownloadCard> {
  DownloadProgress? _progress;
  String? _failure;
  String? _currentFile;
  CancellationToken? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _download() async {
    final dl = widget.downloader;
    setState(() {
      _failure = null;
      _currentFile = null;
    });
    await dl.reapAbandonedParts();
    final token = CancellationToken();
    _cancel = token;
    await DownloadForeground.start(
      'Downloading dictation models',
      totalBytes: widget.neededBytes,
    );
    try {
      for (final a in widget.missing) {
        if (token.isCancelled) break;
        if (mounted) setState(() => _currentFile = a.path.split('/').last);
        await dl.download(
          a,
          cancel: token,
          onProgress: (p) {
            DownloadForeground.update(p);
            if (mounted) setState(() => _progress = p);
          },
        );
      }
      if (!mounted) return;
      setState(() {
        _progress = null;
        _currentFile = null;
      });
      showAppToast(
        context,
        'Dictation models installed. Ready to use.',
        icon: Icons.check_circle_outline_rounded,
      );
      await widget.onDownloaded?.call();
    } on DownloadException catch (e) {
      if (!mounted) return;
      setState(() {
        _progress = null;
        _currentFile = null;
        _failure = e.reason == DownloadFailure.cancelled
            ? 'Download cancelled.'
            : e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _progress = null;
        _currentFile = null;
        _failure = '$e';
      });
    } finally {
      _cancel = null;
      await DownloadForeground.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final prog = _progress;
    return Material(
      color: cs.errorContainer.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.card),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.download_rounded, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Offline dictation models are not installed',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (prog != null) ...[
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
                      '${_currentFile ?? ''}\n'
                      '${formatBytes(prog.received)} of '
                      '${formatBytes(prog.total)}'
                      '${prog.resumed ? '  ·  resumed' : ''}',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _cancel?.cancel(),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ] else ...[
              FilledButton.tonalIcon(
                key: const ValueKey('download-dictation-models'),
                onPressed: _download,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(
                  'Download ${formatBytes(widget.neededBytes)}',
                ),
              ),
            ],
            if (_failure != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _failure!,
                  style: TextStyle(fontSize: 12, color: cs.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
