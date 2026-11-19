import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

enum SpeakMode { idle, recording, thinking, playing }

class SpeakButton extends StatefulWidget {
  const SpeakButton({
    super.key,
    required this.mode,
    required this.onTap,
    this.size = 120,
  });

  final SpeakMode mode;
  final VoidCallback onTap;
  final double size;

  @override
  State<SpeakButton> createState() => _SpeakButtonState();
}

class _SpeakButtonState extends State<SpeakButton>
    with TickerProviderStateMixin {
  late AnimationController _pulseCtrl;
  late AnimationController _recordCtrl;
  late AnimationController _thinkCtrl;
  late AnimationController _playCtrl;
  bool _reduceMotion = false;
  bool _pressed = false;
  bool _animationsInitialized = false;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );
    _recordCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _thinkCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _playCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.of(context).disableAnimations;
    _syncAnimations();
  }

  @override
  void didUpdateWidget(SpeakButton old) {
    super.didUpdateWidget(old);
    if (old.mode != widget.mode) {
      _syncAnimations();
    }
  }

  void _syncAnimations() {
    if (!_animationsInitialized) {
      _animationsInitialized = true;
    } else {
      _pulseCtrl.stop();
      _recordCtrl.stop();
      _thinkCtrl.stop();
      _playCtrl.stop();
    }
    if (_reduceMotion) return;
    switch (widget.mode) {
      case SpeakMode.idle:
        _pulseCtrl.repeat();
        break;
      case SpeakMode.recording:
        _recordCtrl.repeat();
        break;
      case SpeakMode.thinking:
        _thinkCtrl.repeat();
        break;
      case SpeakMode.playing:
        _playCtrl.repeat();
        break;
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _recordCtrl.dispose();
    _thinkCtrl.dispose();
    _playCtrl.dispose();
    super.dispose();
  }

  Color _getBaseColor(ColorScheme cs) {
    switch (widget.mode) {
      case SpeakMode.idle:
        return cs.primary;
      case SpeakMode.recording:
        return cs.error;
      case SpeakMode.thinking:
        return cs.primary;
      case SpeakMode.playing:
        return cs.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final semanticLabel = switch (widget.mode) {
      SpeakMode.idle => 'Speak',
      SpeakMode.recording => 'Recording. Tap to finish.',
      SpeakMode.thinking => 'Thinking',
      SpeakMode.playing => 'Speaking',
    };
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (_) {
          if (!_reduceMotion) setState(() => _pressed = true);
        },
        onTapUp: (_) {
          if (_pressed) setState(() => _pressed = false);
        },
        onTapCancel: () {
          if (_pressed) setState(() => _pressed = false);
        },
        child: AnimatedScale(
          scale: _pressed ? 0.97 : 1,
          duration: AppMotion.durationFor(context, AppMotion.tap),
          curve: Curves.easeOutCubic,
          child: SizedBox(
            width: widget.size + 40,
            height: widget.size + 40,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (!_reduceMotion && widget.mode == SpeakMode.idle)
                  _buildPulseRing(cs),
                if (!_reduceMotion && widget.mode == SpeakMode.recording)
                  _buildRecordRipple(cs),
                _buildMainButton(context, cs),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPulseRing(ColorScheme cs) {
    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (context, _) {
        final v = _pulseCtrl.value;
        return Container(
          width: widget.size + 40 + v * 30,
          height: widget.size + 40 + v * 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: cs.primary.withValues(alpha: 0.24 * (1 - v)),
              width: 2,
            ),
          ),
        );
      },
    );
  }

  Widget _buildRecordRipple(ColorScheme cs) {
    return AnimatedBuilder(
      animation: _recordCtrl,
      builder: (context, _) {
        final v = _recordCtrl.value;
        return Container(
          width: widget.size + 40 + v * 50,
          height: widget.size + 40 + v * 50,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: cs.error.withValues(alpha: 0.14 * (1 - v)),
          ),
        );
      },
    );
  }

  Widget _buildMainButton(BuildContext context, ColorScheme cs) {
    final color = _getBaseColor(cs);
    final s = widget.size;

    return AnimatedContainer(
      duration: AppMotion.durationFor(context, AppMotion.standard),
      width: s,
      height: s,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [color.withValues(alpha: 0.9), color],
          center: const Alignment(-0.3, -0.3),
        ),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.3),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: AnimatedBuilder(
        animation: _getCurrentAnim(),
        builder: (context, _) => CustomPaint(
          painter: _ButtonContentPainter(
            mode: widget.mode,
            animValue: _getCurrentAnim().value,
            color: cs.onPrimary,
          ),
        ),
      ),
    );
  }

  Animation<double> _getCurrentAnim() {
    switch (widget.mode) {
      case SpeakMode.idle:
        return _pulseCtrl;
      case SpeakMode.recording:
        return _recordCtrl;
      case SpeakMode.thinking:
        return _thinkCtrl;
      case SpeakMode.playing:
        return _playCtrl;
    }
  }
}

class _ButtonContentPainter extends CustomPainter {
  _ButtonContentPainter({
    required this.mode,
    required this.animValue,
    required this.color,
  });

  final SpeakMode mode;
  final double animValue;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;

    switch (mode) {
      case SpeakMode.idle:
        _paintMic(canvas, cx, cy, size);
        break;
      case SpeakMode.recording:
        _paintWaveform(canvas, cx, cy, size);
        break;
      case SpeakMode.thinking:
        _paintDots(canvas, cx, cy, size);
        break;
      case SpeakMode.playing:
        _paintBars(canvas, cx, cy, size);
        break;
    }
  }

  void _paintMic(Canvas canvas, double cx, double cy, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    final s = size.width * 0.07;

    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, cy - s * 0.5),
        width: s * 1.6,
        height: s * 3.2,
      ),
      Radius.circular(s * 0.8),
    );
    canvas.drawRRect(bodyRect, paint);

    final arcPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(cx, cy - s * 0.2),
        width: s * 3,
        height: s * 2.6,
      ),
      pi * 0.8,
      pi * 1.4,
      false,
      arcPaint,
    );

    canvas.drawLine(Offset(cx, cy + s * 1.1), Offset(cx, cy + s * 2.0), paint);
    canvas.drawLine(
      Offset(cx - s * 0.8, cy + s * 2.0),
      Offset(cx + s * 0.8, cy + s * 2.0),
      paint,
    );
  }

  void _paintWaveform(Canvas canvas, double cx, double cy, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..strokeCap = StrokeCap.round;

    final barCount = 5;
    final barWidth = size.width * 0.04;
    final maxH = size.height * 0.35;
    final spacing = size.width * 0.08;
    final startX = cx - (barCount - 1) * spacing / 2;

    for (var i = 0; i < barCount; i++) {
      final phase = animValue * 2 * pi + i * 0.8;
      final h = maxH * (0.3 + 0.7 * (0.5 + 0.5 * sin(phase)));
      final x = startX + i * spacing;
      final r = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, cy), width: barWidth, height: h),
        Radius.circular(barWidth / 2),
      );
      canvas.drawRRect(r, paint);
    }
  }

  void _paintDots(Canvas canvas, double cx, double cy, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    for (var i = 0; i < 3; i++) {
      final phase = animValue * 2 * pi + i * (2 * pi / 3);
      final dy = sin(phase) * size.height * 0.06;
      final opacity = 0.4 + 0.6 * (0.5 + 0.5 * sin(phase));
      canvas.drawCircle(
        Offset(cx + (i - 1) * size.width * 0.14, cy + dy),
        size.width * 0.05,
        paint..color = color.withValues(alpha: opacity),
      );
    }
  }

  void _paintBars(Canvas canvas, double cx, double cy, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..strokeCap = StrokeCap.round;

    final barCount = 7;
    final barWidth = size.width * 0.035;
    final maxH = size.height * 0.3;
    final spacing = size.width * 0.065;
    final startX = cx - (barCount - 1) * spacing / 2;

    for (var i = 0; i < barCount; i++) {
      final phase = animValue * 2 * pi + i * 0.6;
      final h = maxH * (0.2 + 0.8 * (0.5 + 0.5 * sin(phase)));
      final r = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(startX + i * spacing, cy),
          width: barWidth,
          height: h,
        ),
        Radius.circular(barWidth / 2),
      );
      canvas.drawRRect(r, paint);
    }
  }

  @override
  bool shouldRepaint(_ButtonContentPainter old) =>
      old.mode != mode || old.animValue != animValue;
}
