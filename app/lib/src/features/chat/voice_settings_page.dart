import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/models/download_foreground.dart';
import '../../core/models/model_downloader.dart';
import '../../core/models/tts_model_catalog.dart';
import '../../core/platform/app_platform.dart';
import '../../core/storage/app_paths.dart';
import '../../core/speech/voice_catalog.dart';
import 'app_toast.dart';
import 'voice_preview.dart';

/// Voice settings: pick the speaking voice and the speaking rate.
///
/// Opened from the ⋯ menu. Two things live here, both cosmetic and both applied
/// immediately — a voice is a bank index (`sid`) and a rate is a multiplier the
/// model applies to its own predicted duration, so neither disturbs a
/// conversation in progress or anything already saved.
///
/// **Stateful on purpose.** The obvious version — a StatelessWidget handed
/// `voiceId`/`speed` and calling back on change — is broken in this exact screen
/// and was shipped broken once. The page is pushed as a route, so its widget is
/// built once, at push time, and is NOT rebuilt when the route *underneath* it
/// calls setState. A stateless page therefore keeps rendering the values it was
/// constructed with forever: taps animate, the callbacks fire (the voice and
/// config.json really do change) and then the UI snaps straight back, which
/// reads as "the buttons don't work". The page owns the selection while it is
/// open; the parent's job is only to supply the starting value and to persist
/// what comes back.
///
/// The stateful body is split out so [TtsSettingsPage] can embed the exact same
/// local controls under its Local/Online switch without a second AppBar.
class VoiceSettingsPage extends StatefulWidget {
  const VoiceSettingsPage({
    super.key,
    required this.voiceId,
    required this.speed,
    required this.onVoiceChanged,
    required this.onSpeedChanged,
    this.voiceCount,
    this.playerFactory,
    this.onBeforePreview,
    this.paths,
    this.ttsDownloader,
    this.onLocalTtsDownloaded,
  });

  /// Starting voice (an index into the bank).
  final int voiceId;

  /// Starting rate, 0.6–2.0.
  final double speed;

  final ValueChanged<int> onVoiceChanged;
  final ValueChanged<double> onSpeedChanged;

  /// How many voices the loaded bank actually has. When it is smaller than the
  /// catalog the extra rows are hidden rather than offered, because selecting one
  /// would be silently clamped back to the last valid voice.
  final int? voiceCount;

  /// Creates the audition player. Null disables the play buttons entirely —
  /// used by tests, where the audio plugin is unavailable.
  final VoicePreviewPlayer Function()? playerFactory;

  /// Called before a clip starts, so the host can stop a reply that is still
  /// speaking. Without it the two would talk over each other.
  final Future<void> Function()? onBeforePreview;

  /// Seam for installing the offline voice after onboarding skipped it.
  final AppPaths? paths;
  final ModelDownloader? ttsDownloader;
  final Future<void> Function()? onLocalTtsDownloaded;

  @override
  State<VoiceSettingsPage> createState() => _VoiceSettingsPageState();
}

class _VoiceSettingsPageState extends State<VoiceSettingsPage> {
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Voice'), leading: const BackButton()),
    body: VoiceSettingsBody(
      voiceId: widget.voiceId,
      speed: widget.speed,
      voiceCount: widget.voiceCount,
      playerFactory: widget.playerFactory,
      onBeforePreview: widget.onBeforePreview,
      onVoiceChanged: widget.onVoiceChanged,
      onSpeedChanged: widget.onSpeedChanged,
      paths: widget.paths,
      ttsDownloader: widget.ttsDownloader,
      onLocalTtsDownloaded: widget.onLocalTtsDownloaded,
    ),
  );
}

/// The local voice picker and speed control, without a Scaffold, so the TTS
/// settings hub can show it inline under its Local/Online switch.
///
/// Stateful for the same reason [VoiceSettingsPage] is: a pushed route does not
/// rebuild when the host does, and a stateless control would snap back after
/// every tap.
class VoiceSettingsBody extends StatefulWidget {
  const VoiceSettingsBody({
    super.key,
    required this.voiceId,
    required this.speed,
    required this.onVoiceChanged,
    required this.onSpeedChanged,
    this.voiceCount,
    this.playerFactory,
    this.onBeforePreview,
    this.paths,
    this.ttsDownloader,
    this.onLocalTtsDownloaded,
  });

  final int voiceId;
  final double speed;
  final ValueChanged<int> onVoiceChanged;
  final ValueChanged<double> onSpeedChanged;
  final int? voiceCount;
  final VoicePreviewPlayer Function()? playerFactory;
  final Future<void> Function()? onBeforePreview;
  final AppPaths? paths;
  final ModelDownloader? ttsDownloader;
  final Future<void> Function()? onLocalTtsDownloaded;

  @override
  State<VoiceSettingsBody> createState() => _VoiceSettingsBodyState();
}

class _VoiceSettingsBodyState extends State<VoiceSettingsBody> {
  late int _voiceId;
  late double _speed;

  /// Null when the host passes no [VoiceSettingsBody.playerFactory] — the
  /// tests use that to keep audio plugins out of a unit test.
  VoicePreviewPlayer? _previews;

  @override
  void initState() {
    super.initState();
    _voiceId = widget.voiceId;
    _speed = clampSpeechSpeed(widget.speed);
    final factory = widget.playerFactory;
    if (factory != null) _previews = factory();
  }

  @override
  void dispose() {
    // Leaving the page must not leave a voice talking behind it.
    _previews?.dispose();
    super.dispose();
  }

  void _selectVoice(int id) {
    if (id == _voiceId) return;
    setState(() => _voiceId = id);
    widget.onVoiceChanged(id);
  }

  void _setSpeed(double v) {
    final clamped = clampSpeechSpeed(v);
    setState(() => _speed = clamped);
    widget.onSpeedChanged(clamped);
  }

  List<VoiceInfo> get _available => voicesForDisplay(widget.voiceCount);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final voices = _available;
    final current = voiceById(_voiceId);
    final playing = _previews?.playing;

    return SettingsPageFrame(
      maxWidth: 820,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          // A user who picked the online voice in onboarding has no local
          // model. Offer the same verified, resumable download the LLM page
          // uses, right where they now need it.
          if (widget.paths != null && widget.ttsDownloader != null)
            LocalTtsDownloadCard(
              paths: widget.paths!,
              downloader: widget.ttsDownloader!,
              onDownloaded: widget.onLocalTtsDownloaded,
            ),
          // Speed first: it is the control most likely to be nudged, and the
          // voice list below is long, so putting it at the top saves a scroll.
          const SettingsSectionLabel('Speed'),
          SpeechSpeedControl(speed: _speed, onChanged: _setSpeed),
          const Divider(height: 24),
          const SettingsSectionLabel('Speaking voice'),
          for (final v in voices)
            _VoiceTile(
              voice: v,
              selected: v.id == _voiceId,
              playing: playing == v.id,
              onTap: () => _selectVoice(v.id),
              onPreview: _previews == null
                  ? null
                  : () async {
                      // Never talk over a reply: the page cannot stop the TTS
                      // itself, so the host does it when it hands us a hook.
                      await widget.onBeforePreview?.call();
                      await _previews!.toggle(v.id);
                      if (!mounted) return;
                      final err = _previews!.lastError;
                      if (err != null) {
                        // A failed tap must not look like a broken button.
                        showAppToast(
                          context,
                          'Preview unavailable for ${v.name}.',
                          icon: Icons.volume_off_outlined,
                          duration: const Duration(seconds: 3),
                        );
                      }
                      setState(() {});
                    },
            ),
          if (current != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Now speaking as ${current.name}.',
                style: TextStyle(fontSize: 13, color: cs.outline),
              ),
            ),
        ],
      ),
    );
  }
}

class SettingsSectionLabel extends StatelessWidget {
  const SettingsSectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _VoiceTile extends StatelessWidget {
  const _VoiceTile({
    required this.voice,
    required this.selected,
    required this.onTap,
    required this.playing,
    required this.onPreview,
  });

  final VoiceInfo voice;
  final bool selected;
  final VoidCallback onTap;

  /// This voice's clip is currently sounding.
  final bool playing;

  /// Null hides the play button (no player available).
  final Future<void> Function()? onPreview;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      key: ValueKey('voice-${voice.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: selected ? cs.primaryContainer : cs.surface,
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.card),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.card),
              border: Border.all(
                color: selected ? cs.primary : cs.outlineVariant,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Keep the single-choice mark in the same leading position.
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 20,
                  color: selected ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        voice.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: selected ? cs.primary : cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${voice.gender} · ${voice.tagline} — ${voice.description}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: selected
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onPreview != null) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    key: ValueKey('preview-${voice.id}'),
                    icon: Icon(
                      playing
                          ? Icons.stop_circle_outlined
                          : Icons.play_circle_outline_rounded,
                      size: 24,
                      color: playing ? cs.primary : cs.onSurfaceVariant,
                    ),
                    tooltip: playing ? 'Stop preview' : 'Hear ${voice.name}',
                    onPressed: () => onPreview!(),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The speed slider and reset button, shared by the local and online TTS
/// bodies so the two feel identical. The range stays the local model's safe
/// 0.5–1.0; SSML accepts more, but an inconsistent second scale would be worse
/// than the extra headroom.
class SpeechSpeedControl extends StatelessWidget {
  const SpeechSpeedControl({
    super.key,
    required this.speed,
    required this.onChanged,
  });

  final double speed;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final atDefault = (speed - kDefaultSpeechSpeed).abs() < 0.005;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: LayoutBuilder(
            builder: (context, _) => Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      speed.toStringAsFixed(2),
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: atDefault ? cs.primary : cs.onSurface,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '×',
                      style: TextStyle(fontSize: 16, color: cs.outline),
                    ),
                  ],
                ),
                // "1 is easier to select" — the natural rate stays one tap
                // away. Wrap it below the value rather than clipping on narrow
                // windows.
                TextButton.icon(
                  key: const ValueKey('speed-reset'),
                  onPressed: atDefault
                      ? null
                      : () => onChanged(kDefaultSpeechSpeed),
                  icon: const Icon(Icons.restart_alt_rounded, size: 18),
                  label: Text(
                    'Reset to ${kDefaultSpeechSpeed.toStringAsFixed(2)}',
                  ),
                ),
              ],
            ),
          ),
        ),
        Slider(
          key: const ValueKey('speed-slider'),
          value: clampSpeechSpeed(speed),
          min: kMinSpeechSpeed,
          max: kMaxSpeechSpeed,
          divisions: 10,
          label: speed.toStringAsFixed(2),
          onChanged: onChanged,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Slower ${kMinSpeechSpeed.toStringAsFixed(1)}',
                style: TextStyle(fontSize: 12, color: cs.outline),
              ),
              Text(
                'Faster ${kMaxSpeechSpeed.toStringAsFixed(1)}',
                style: TextStyle(fontSize: 12, color: cs.outline),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Installs the pinned Supertonic voice set after a setup that skipped it.
///
/// Uses exactly the same downloader as onboarding and the LLM model page:
/// resumable, SHA-256 verified before the `.part` is renamed, cancellable, and
/// with actionable failure messages. It disappears on its own once all seven
/// files are present, including after a successful download.
class LocalTtsDownloadCard extends StatefulWidget {
  const LocalTtsDownloadCard({
    super.key,
    required this.paths,
    required this.downloader,
    this.onDownloaded,
  });

  final AppPaths paths;
  final ModelDownloader downloader;
  final Future<void> Function()? onDownloaded;

  @override
  State<LocalTtsDownloadCard> createState() => _LocalTtsDownloadCardState();
}

class _LocalTtsDownloadCardState extends State<LocalTtsDownloadCard> {
  DownloadProgress? _progress;
  String? _failure;
  CancellationToken? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _download() async {
    final dl = widget.downloader;
    // Android uses the ARM-optimized ONNX pack; desktop keeps the int8 one.
    final models = TtsModelCatalog.modelsFor(android: AppPlatform.isAndroid);
    final totalBytes = TtsModelCatalog.totalBytesFor(
      android: AppPlatform.isAndroid,
    );
    setState(() => _failure = null);
    // A `.part` left by an abandoned download is dead weight; the LLM page
    // does the same before starting.
    await dl.reapAbandonedParts();
    final token = CancellationToken();
    _cancel = token;
    await DownloadForeground.start('Downloading voice', totalBytes: totalBytes);
    try {
      for (final a in models) {
        if (widget.paths.artifactExistsWithSize(
          TtsModelCatalog.localPath(widget.paths, a),
          a.sizeBytes,
        )) {
          continue;
        }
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
      setState(() => _progress = null);
      showAppToast(
        context,
        'Offline voice installed. Ready to use.',
        icon: Icons.check_circle_outline_rounded,
      );
      await widget.onDownloaded?.call();
    } on DownloadException catch (e) {
      if (!mounted) return;
      setState(() {
        _progress = null;
        _failure = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _progress = null;
        _failure = '$e';
      });
    } finally {
      _cancel = null;
      await DownloadForeground.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final android = AppPlatform.isAndroid;
    if (TtsModelCatalog.isCompleteFor(widget.paths, android: android)) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;
    final missing = TtsModelCatalog.missingFor(
      widget.paths,
      android: android,
    ).length;
    final prog = _progress;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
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
                      'Offline voice is not installed',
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
              Text(
                '${formatBytes(TtsModelCatalog.totalBytesFor(android: android))} · '
                '$missing of '
                '${TtsModelCatalog.modelsFor(android: android).length} files '
                'missing · ${android ? 'OpenRAIL-M' : 'MIT'} licence. '
                'Online voice works without it.',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
              if (prog != null) ...[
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
                        '${(prog.fraction * 100).toStringAsFixed(0)}%  ·  '
                        '${formatBytes(prog.received)} of '
                        '${formatBytes(prog.total)}',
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
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  key: const ValueKey('download-local-tts'),
                  onPressed: _download,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(
                    'Download ${formatBytes(TtsModelCatalog.totalBytesFor(android: android))}',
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
      ),
    );
  }
}
