import 'package:flutter/material.dart';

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
class VoiceSettingsPage extends StatefulWidget {
  const VoiceSettingsPage({
    super.key,
    required this.voiceId,
    required this.speed,
    required this.onVoiceChanged,
    required this.onSpeedChanged,
    this.tagsEnabled = kDefaultExpressionTags,
    this.onTagsEnabledChanged,
    this.voiceCount,
    this.playerFactory,
    this.onBeforePreview,
  });

  /// Starting voice (an index into the bank).
  final int voiceId;

  /// Starting rate, 0.6–2.0.
  final double speed;

  final ValueChanged<int> onVoiceChanged;
  final ValueChanged<double> onSpeedChanged;

  /// Whether replies start with breath/laugh/cough sounds.
  final bool tagsEnabled;

  /// Fired when the sounds are switched on or off. Null renders the row as
  /// read-only, so a host that does not offer the setting is unaffected.
  final ValueChanged<bool>? onTagsEnabledChanged;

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

  @override
  State<VoiceSettingsPage> createState() => _VoiceSettingsPageState();
}

class _VoiceSettingsPageState extends State<VoiceSettingsPage> {
  late int _voiceId;
  late double _speed;
  late bool _tagsEnabled;

  /// Null when the host passes no [VoiceSettingsPage.playerFactory] — the
  /// tests use that to keep audio plugins out of a unit test.
  VoicePreviewPlayer? _previews;

  @override
  void initState() {
    super.initState();
    _voiceId = widget.voiceId;
    _speed = clampSpeechSpeed(widget.speed);
    _tagsEnabled = widget.tagsEnabled;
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

  void _setTagsEnabled(bool v) {
    if (v == _tagsEnabled) return;
    setState(() => _tagsEnabled = v);
    widget.onTagsEnabledChanged?.call(v);
  }

  List<VoiceInfo> get _available => voicesForDisplay(widget.voiceCount);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final voices = _available;
    final current = voiceById(_voiceId);
    final playing = _previews?.playing;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Voice'),
        leading: const BackButton(),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          // Speed first: it is the control most likely to be nudged, and the
          // voice list below is long, so putting it at the top saves a scroll.
          const _SectionLabel('Speed'),
          _SpeedControl(speed: _speed, onChanged: _setSpeed),
          const Divider(height: 32),
          // The breath/laugh/cough switch, directly under the speed slider
          // because it is the other per-reply control. A learner following the
          // grammar of a sentence should be able to switch the embellishment
          // off without leaving the screen or editing config.json.
          _TagToggle(
            enabled: _tagsEnabled,
            onChanged: widget.onTagsEnabledChanged == null
                ? null
                : _setTagsEnabled,
          ),
          const Divider(height: 32),
          const _SectionLabel('Speaking voice'),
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
                        showAppToast(context,
                            'Preview unavailable for ${v.name}.',
                            icon: Icons.volume_off_outlined,
                            duration: const Duration(seconds: 3));
                      }
                      setState(() {});
                    },
            ),
          if (current != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text(
                'Now speaking as ${current.name}.',
                style: TextStyle(fontSize: 12.5, color: cs.outline),
              ),
            ),
        ],
      ),
    );
  }
}

/// The breath / laugh / cough switch.
///
/// Rendered as a disabled row rather than hidden when [onChanged] is null, so a
/// host that does not wire the setting still shows that the capability exists.
class _TagToggle extends StatelessWidget {
  const _TagToggle({required this.enabled, required this.onChanged});

  final bool enabled;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final on = onChanged != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('Extra sounds'),
        SwitchListTile(
          key: const ValueKey('expression-tags-switch'),
          value: enabled,
          onChanged: on ? onChanged : null,
          // Disabled at the default of 0.0 opacity would be all but invisible,
          // and a row nobody can see is a row that does not exist.
          activeThumbColor: on ? cs.primary : cs.outline,
          title: const Text('Breath, laugh and cough'),
          subtitle: Text(
            enabled
                ? 'Replies occasionally end with a small sound.'
                : 'Off. Replies are spoken with no added sounds.',
            style: TextStyle(fontSize: 12.5, color: cs.outline),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
            color: Theme.of(context).colorScheme.outline,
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
    return ListTile(
      key: ValueKey('voice-${voice.id}'),
      onTap: onTap,
      selected: selected,
      selectedTileColor: cs.primary.withValues(alpha: 0.06),
      title: Row(
        children: [
          // The tick is the "this is the one" marker, and it sits on the same
          // side as the radio so the list reads as a single-choice group.
          Icon(
            selected
                ? Icons.radio_button_checked_rounded
                : Icons.radio_button_unchecked_rounded,
            size: 20,
            color: selected ? cs.primary : cs.outline.withValues(alpha: 0.5),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  voice.name,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? cs.primary : cs.onSurface,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  '${voice.gender} · ${voice.tagline}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: selected
                        ? cs.primary.withValues(alpha: 0.85)
                        : cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  voice.description,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.3,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (onPreview != null) ...[
            const SizedBox(width: 6),
            // Audition the voice WITHOUT selecting it: picking a voice by ear
            // means hearing the ones you did not pick.
            IconButton(
              key: ValueKey('preview-${voice.id}'),
              icon: Icon(
                  playing
                      ? Icons.stop_circle_outlined
                      : Icons.play_circle_outline_rounded,
                  size: 26,
                  color: playing ? cs.primary : cs.outline),
              tooltip: playing
                  ? 'Stop preview'
                  : 'Hear ${voice.name}',
              onPressed: () => onPreview!(),
            ),
          ],
        ],
      ),
    );
  }
}

class _SpeedControl extends StatelessWidget {
  const _SpeedControl({required this.speed, required this.onChanged});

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
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Text(
                speed.toStringAsFixed(2),
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: atDefault ? cs.primary : cs.onSurface,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '×',
                style: TextStyle(fontSize: 17, color: cs.outline),
              ),
              const Spacer(),
              // "1 is easier to select" — the natural rate has to be one tap
              // away, because dragging back onto an exact value is fiddly and
              // users will want to undo an experiment.
              TextButton.icon(
                key: const ValueKey('speed-reset'),
                onPressed:
                    atDefault ? null : () => onChanged(kDefaultSpeechSpeed),
                icon: const Icon(Icons.restart_alt_rounded, size: 17),
                label: Text('Reset to ${kDefaultSpeechSpeed.toStringAsFixed(2)}'),
              ),
            ],
          ),
        ),
        Slider(
          key: const ValueKey('speed-slider'),
          value: clampSpeechSpeed(speed),
          min: kMinSpeechSpeed,
          max: kMaxSpeechSpeed,
          // A tenth per stop over 0.5..1.0: every value a user would want is
          // reachable by dragging, and a tap lands on a usable one.
          divisions: 10,
          label: speed.toStringAsFixed(2),
          onChanged: onChanged,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Slower ${kMinSpeechSpeed.toStringAsFixed(1)}',
                  style: TextStyle(fontSize: 12, color: cs.outline)),
              Text('Faster ${kMaxSpeechSpeed.toStringAsFixed(1)}',
                  style: TextStyle(fontSize: 12, color: cs.outline)),
            ],
          ),
        ),
      ],
    );
  }
}
