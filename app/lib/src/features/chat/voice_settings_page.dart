import 'package:flutter/material.dart';

import '../../core/speech/voice_catalog.dart';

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
    this.voiceCount,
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

  @override
  State<VoiceSettingsPage> createState() => _VoiceSettingsPageState();
}

class _VoiceSettingsPageState extends State<VoiceSettingsPage> {
  late int _voiceId;
  late double _speed;

  @override
  void initState() {
    super.initState();
    _voiceId = widget.voiceId;
    _speed = clampSpeechSpeed(widget.speed);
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

  List<VoiceInfo> get _available {
    final count = widget.voiceCount;
    if (count == null) return kVoices;
    return kVoices.where((v) => v.id < count).toList();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final voices = _available;
    final current = voiceById(_voiceId);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Voice'),
        leading: const BackButton(),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const _SectionLabel('Speaking voice'),
          for (final v in voices)
            _VoiceTile(
              voice: v,
              selected: v.id == _voiceId,
              onTap: () => _selectVoice(v.id),
            ),
          if (current != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text(
                'Now speaking as ${current.name}.',
                style: TextStyle(fontSize: 12.5, color: cs.outline),
              ),
            ),
          const Divider(height: 32),
          const _SectionLabel('Speed'),
          _SpeedControl(speed: _speed, onChanged: _setSpeed),
        ],
      ),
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
  });

  final VoiceInfo voice;
  final bool selected;
  final VoidCallback onTap;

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
                label: const Text('Reset to 1.00'),
              ),
            ],
          ),
        ),
        Slider(
          key: const ValueKey('speed-slider'),
          value: clampSpeechSpeed(speed),
          min: kMinSpeechSpeed,
          max: kMaxSpeechSpeed,
          // Enough stops that 1.00 is reachable by dragging near the middle,
          // and slow enough that a tap lands on a usable value.
          divisions: 28,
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
