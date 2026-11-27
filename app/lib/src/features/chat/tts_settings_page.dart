// One home for every TTS setting, shaped like LlmSettingsPage.
//
// The ⋯ menu's "Voice" row opens THIS page. A Local/Online choice sits at the
// top; the matching settings appear inline below. Local shows the same body as
// the old standalone VoiceSettingsPage (voice bank + speed + generated
// previews), Online shows the four Edge personas + their own speed + previews
// generated from the service on tap. No duplicated AppBar, no second route.
library;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/models/model_downloader.dart';
import '../../core/storage/app_paths.dart';
import '../../core/speech/edge_tts_client.dart';
import '../../core/speech/voice_catalog.dart';
import 'app_toast.dart';
import 'online_voice_preview.dart';
import 'voice_preview.dart';
import 'voice_settings_page.dart';

const String ttsModeLocal = 'local';
const String ttsModeOnline = 'online';

class TtsSettingsPage extends StatefulWidget {
  const TtsSettingsPage({
    super.key,
    required this.online,
    required this.onOnlineChanged,
    required this.voiceId,
    required this.speed,
    required this.onVoiceChanged,
    required this.onSpeedChanged,
    required this.onlineVoice,
    required this.onlineSpeed,
    required this.onOnlineVoiceChanged,
    required this.onOnlineSpeedChanged,
    this.voiceCount,
    this.localPlayerFactory,
    this.onlinePlayerFactory,
    this.onBeforePreview,
    this.paths,
    this.ttsDownloader,
    this.onLocalTtsDownloaded,
  });

  /// The provider actually in effect for replies.
  final bool online;
  final Future<void> Function(bool) onOnlineChanged;

  /// Local provider settings.
  final int voiceId;
  final double speed;
  final ValueChanged<int> onVoiceChanged;
  final ValueChanged<double> onSpeedChanged;
  final int? voiceCount;
  final VoicePreviewPlayer Function()? localPlayerFactory;

  /// Online provider settings.
  final String onlineVoice;
  final double onlineSpeed;
  final ValueChanged<String> onOnlineVoiceChanged;
  final ValueChanged<double> onOnlineSpeedChanged;
  final OnlineVoicePreviewPlayer Function()? onlinePlayerFactory;

  /// Stops a live reply before an audition, so two voices never overlap.
  final Future<void> Function()? onBeforePreview;

  /// Offline voice installation, available when onboarding skipped the download.
  final AppPaths? paths;
  final ModelDownloader? ttsDownloader;
  final Future<void> Function()? onLocalTtsDownloaded;

  @override
  State<TtsSettingsPage> createState() => _TtsSettingsPageState();
}

class _TtsSettingsPageState extends State<TtsSettingsPage> {
  late bool _sectionOnline;
  late bool _appliedOnline;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _sectionOnline = widget.online;
    _appliedOnline = widget.online;
  }

  Future<void> _select(bool online) async {
    if (_busy || online == _sectionOnline) return;
    setState(() => _sectionOnline = online);
    if (online == _appliedOnline) return;
    // Switching TTS is cheap — no engine warmup — so the choice can be applied
    // immediately, exactly like the Local/Online cards in AI Settings.
    setState(() => _busy = true);
    try {
      await widget.onOnlineChanged(online);
      if (mounted) setState(() => _appliedOnline = online);
    } catch (_) {
      // Host reports the failure. Keep the chosen section visible so the user
      // can see what they picked rather than being bounced back.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final online = _sectionOnline;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Voice'),
        centerTitle: true,
        leading: const BackButton(),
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
                      Text(
                        'How should replies be spoken?',
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: _modeCard(
                              key: const ValueKey('tts-mode-local'),
                              online: false,
                              icon: Icons.memory_rounded,
                              title: 'Local',
                              subtitle: 'Offline · runs on this device',
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _modeCard(
                              key: const ValueKey('tts-mode-online'),
                              online: true,
                              icon: Icons.cloud_outlined,
                              title: 'Online',
                              subtitle: 'Edge neural · needs internet',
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
                    ? OnlineTtsSettingsBody(
                        key: const ValueKey('tts-online-body'),
                        speed: widget.onlineSpeed,
                        persona: widget.onlineVoice,
                        onSpeedChanged: widget.onOnlineSpeedChanged,
                        onPersonaChanged: widget.onOnlineVoiceChanged,
                        playerFactory: widget.onlinePlayerFactory,
                        onBeforePreview: widget.onBeforePreview,
                      )
                    : VoiceSettingsBody(
                        key: const ValueKey('tts-local-body'),
                        voiceId: widget.voiceId,
                        speed: widget.speed,
                        voiceCount: widget.voiceCount,
                        playerFactory: widget.localPlayerFactory,
                        onBeforePreview: widget.onBeforePreview,
                        onVoiceChanged: widget.onVoiceChanged,
                        onSpeedChanged: widget.onSpeedChanged,
                        paths: widget.paths,
                        ttsDownloader: widget.ttsDownloader,
                        onLocalTtsDownloaded: widget.onLocalTtsDownloaded,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeCard({
    required Key key,
    required bool online,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final cs = Theme.of(context).colorScheme;
    final selected = _sectionOnline == online;
    final active = _appliedOnline == online;
    return InkWell(
      key: key,
      onTap: _busy ? null : () => _select(online),
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: AnimatedContainer(
        duration: AppMotion.durationFor(context, AppMotion.tap),
        padding: const EdgeInsets.all(14),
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
            const SizedBox(width: 10),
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
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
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

/// Online-only controls, with no Scaffold so the hub can embed it.
///
/// Stateful for the same reason as the local body: a pushed route does not
/// rebuild when the host does, and a stateless control would snap back after a
/// tap.
class OnlineTtsSettingsBody extends StatefulWidget {
  const OnlineTtsSettingsBody({
    super.key,
    required this.speed,
    required this.persona,
    required this.onSpeedChanged,
    required this.onPersonaChanged,
    this.playerFactory,
    this.onBeforePreview,
  });

  final double speed;
  final String persona;
  final ValueChanged<double> onSpeedChanged;
  final ValueChanged<String> onPersonaChanged;
  final OnlineVoicePreviewPlayer Function()? playerFactory;
  final Future<void> Function()? onBeforePreview;

  @override
  State<OnlineTtsSettingsBody> createState() => _OnlineTtsSettingsBodyState();
}

class _OnlineTtsSettingsBodyState extends State<OnlineTtsSettingsBody> {
  late double _speed;
  late String _persona;
  OnlineVoicePreviewPlayer? _previews;

  @override
  void initState() {
    super.initState();
    _speed = clampSpeechSpeed(widget.speed);
    _persona = edgePersonaFromConfig(widget.persona);
    final factory = widget.playerFactory;
    if (factory != null) _previews = factory();
  }

  @override
  void dispose() {
    _previews?.dispose();
    super.dispose();
  }

  void _setSpeed(double v) {
    final clamped = clampSpeechSpeed(v);
    setState(() => _speed = clamped);
    widget.onSpeedChanged(clamped);
  }

  void _selectPersona(String id) {
    if (id == _persona) return;
    setState(() => _persona = id);
    widget.onPersonaChanged(id);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final playing = _previews?.playing;
    final busy = _previews?.busy ?? false;
    final generating = _previews?.generating;

    return SettingsPageFrame(
      maxWidth: 820,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 28),
        children: [
          const SettingsSectionLabel('Speed'),
          SpeechSpeedControl(speed: _speed, onChanged: _setSpeed),
          const Divider(height: 32),
          const SettingsSectionLabel('Online voices'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(
              'One speaker for every language. Clips are generated when you '
              'tap play, so this needs internet.',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          ),
          for (final p in kEdgePersonaInfo)
            _PersonaTile(
              persona: p,
              selected: p.id == _persona,
              playing: playing == p.id,
              busy: busy && generating == p.id,
              onTap: () => _selectPersona(p.id),
              onPreview: _previews == null || busy
                  ? null
                  : () async {
                      await widget.onBeforePreview?.call();
                      await _previews!.toggle(p.id, speed: _speed);
                      if (!mounted) return;
                      final err = _previews!.lastError;
                      if (err != null) {
                        showAppToast(
                          context,
                          'Preview unavailable for ${p.name}. Check your '
                          'connection and try again.',
                          icon: Icons.volume_off_outlined,
                          duration: const Duration(seconds: 4),
                        );
                      }
                      setState(() {});
                    },
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: Text(
              'Now speaking as ${edgePersonaDisplayName(_persona)} in every '
              'language.',
              style: TextStyle(fontSize: 12.5, color: cs.outline),
            ),
          ),
        ],
      ),
    );
  }
}

class _PersonaTile extends StatelessWidget {
  const _PersonaTile({
    required this.persona,
    required this.selected,
    required this.playing,
    required this.busy,
    required this.onTap,
    required this.onPreview,
  });

  final EdgePersonaInfo persona;
  final bool selected;
  final bool playing;
  final bool busy;
  final VoidCallback onTap;
  final Future<void> Function()? onPreview;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      key: ValueKey('online-voice-${persona.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Material(
        color: selected ? cs.primaryContainer : cs.surface,
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.card),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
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
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 21,
                  color: selected ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        persona.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: selected ? cs.primary : cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${persona.gender} · ${persona.tagline}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: selected
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        persona.description,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onPreview != null) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    key: ValueKey('online-preview-${persona.id}'),
                    icon: playing
                        ? Icon(Icons.stop_circle_outlined,
                            size: 26, color: cs.primary)
                        : const Icon(Icons.play_circle_outline_rounded, size: 26),
                    color: cs.onSurfaceVariant,
                    tooltip: playing ? 'Stop preview' : 'Hear ${persona.name}',
                    onPressed: () => onPreview!(),
                  ),
                ] else if (busy || playing)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: cs.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
