// The vertical chunk reel used by TextTutor's reading/watching view.
//
// This is a "fake scroll" reel rather than a free-scrolling page: one mouse
// wheel burst, one swipe or one drag moves exactly ONE chunk forward/backward.
// That makes scrolling behave like clicking the legacy arrows on every
// platform (mouse wheel, trackpad, touch drag all share it) and keeps the
// active chunk fixed in its slot instead of letting the viewport drift.
//
// The active chunk sits in the centre of attention; previous chunks are above
// it (the first chunk starts at the top — there is nothing above it) and
// following chunks are below. Cached translations render directly under each
// chunk's text. Only the active chunk's text is interactive for word lookup;
// tapping any inactive chunk selects it.
//
// This widget owns view mechanics only (gesture/wheel handling, scroll
// controller, geometry). The page keeps all state and decides when to replace
// the reel with the single-chunk Explain/Chat panel.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'text_tutor_chunk.dart';

typedef ChunkTextBuilder =
    Widget Function(String text, TextStyle style, bool isCurrent);

class TextTutorChunkReel extends StatefulWidget {
  const TextTutorChunkReel({
    super.key,
    required this.chunks,
    required this.currentIndex,
    required this.translations,
    required this.showCurrentTranslation,
    required this.onSelected,
    required this.textBuilder,
    this.mainFontSize = 20,
    this.toolFontSize = 14,
  });

  final List<TextTutorChunk> chunks;
  final int currentIndex;

  /// Cached translations keyed by chunk index string (`'0'`, `'1'`, ...).
  final Map<String, String> translations;

  /// Whether the current chunk's translation is currently toggled on.
  /// Neighbour chunks always show their cached translation when one exists.
  final bool showCurrentTranslation;

  /// Called when a wheel/swipe/tap asks for another chunk.
  final ValueChanged<int> onSelected;

  /// Builds the interactive text for the current chunk (word lookup); neighbour
  /// chunks use plain text and a tap selects them.
  final ChunkTextBuilder textBuilder;

  /// Learner-chosen sizes: chunk text and tool text (translations).
  final double mainFontSize;
  final double toolFontSize;

  @override
  State<TextTutorChunkReel> createState() => _TextTutorChunkReelState();
}

class _TextTutorChunkReelState extends State<TextTutorChunkReel> {
  final ScrollController _scroll = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  final List<GlobalKey> _chunkKeys = [];

  // Wheel/trackpad burst state: one step per burst, reset after a short pause.
  Timer? _wheelBurstTimer;
  double _wheelAccum = 0;
  bool _wheelSteppedInBurst = false;

  // Swipe/drag state: one step per vertical drag.
  double _dragDy = 0;

  @override
  void initState() {
    super.initState();
    _scheduleCenter(animate: false);
  }

  @override
  void didUpdateWidget(covariant TextTutorChunkReel old) {
    super.didUpdateWidget(old);
    if (old.chunks.length != widget.chunks.length) {
      _chunkKeys.clear();
    }
    if (old.chunks.length != widget.chunks.length ||
        old.currentIndex != widget.currentIndex) {
      _scheduleCenter(animate: true);
    }
  }

  @override
  void dispose() {
    _wheelBurstTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _ensureKeys(int count) {
    if (_chunkKeys.length == count) return;
    _chunkKeys.clear();
    for (var i = 0; i < count; i++) {
      _chunkKeys.add(GlobalKey());
    }
  }

  void _scheduleCenter({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _centerOn(widget.currentIndex, animate: animate);
    });
  }

  RenderBox? _viewportBox() {
    final ro = _viewportKey.currentContext?.findRenderObject();
    return ro is RenderBox && ro.hasSize ? ro : null;
  }

  /// Scroll offset that places [index] in its slot: normal chunks target the
  /// centre (clamp makes the first chunk sit at the top and the last at the
  /// bottom); tall chunks align to the top so their beginning is visible.
  double? _targetOffsetFor(int index, RenderBox box, RenderBox viewport,
      ScrollPosition position) {
    final vh = viewport.size.height;
    final viewportTop = viewport.localToGlobal(Offset.zero).dy;
    final boxTopAtZero = box.localToGlobal(Offset.zero).dy -
        viewportTop +
        position.pixels;
    final alignment = box.size.height > vh * 0.82 ? 0.0 : 0.5;
    final target = boxTopAtZero - (vh - box.size.height) * alignment;
    return target.clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  Future<void> _centerOn(int index, {required bool animate}) async {
    if (index < 0 || index >= _chunkKeys.length || !_scroll.hasClients) {
      return;
    }
    final context = _chunkKeys[index].currentContext;
    final box = context?.findRenderObject();
    final viewport = _viewportBox();
    if (box is! RenderBox || !box.hasSize || viewport == null) return;
    final target = _targetOffsetFor(index, box, viewport, _scroll.position);
    if (target == null) return;
    if ((_scroll.position.pixels - target).abs() < 0.5) return;
    if (animate) {
      try {
        await _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      } catch (_) {
        // Disposed mid-animation: nothing to restore.
      }
    } else {
      _scroll.jumpTo(target);
    }
  }

  void _step(int delta) {
    if (delta == 0) return;
    final target =
        (widget.currentIndex + delta).clamp(0, widget.chunks.length - 1);
    if (target == widget.currentIndex) return;
    widget.onSelected(target);
  }

  // Mouse wheel / trackpad: one burst (until a short pause) steps one chunk.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    if (dy == 0) return;
    _wheelBurstTimer?.cancel();
    _wheelBurstTimer = Timer(const Duration(milliseconds: 140), () {
      _wheelAccum = 0;
      _wheelSteppedInBurst = false;
      _wheelBurstTimer = null;
    });
    // Continuous trackpad/wheel events in the same burst must not skip chunks.
    if (_wheelSteppedInBurst) return;
    _wheelAccum += dy;
    if (_wheelAccum.abs() < 24) return;
    _wheelSteppedInBurst = true;
    final direction = _wheelAccum > 0 ? 1 : -1;
    _wheelAccum = 0;
    _step(direction);
  }

  void _onVerticalDragStart(DragStartDetails _) {
    _dragDy = 0;
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    _dragDy += details.delta.dy;
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    // Drag up / fling up => next chunk; drag down => previous chunk.
    if (_dragDy <= -36 || velocity <= -250) {
      _step(1);
    } else if (_dragDy >= 36 || velocity >= 250) {
      _step(-1);
    }
    _dragDy = 0;
  }

  Widget _buildChunk(int i, int current, ColorScheme cs) {
    final chunk = widget.chunks[i];
    final isCurrent = i == current;
    final translation = widget.translations['$i'];
    final showTranslation = translation != null &&
        translation.trim().isNotEmpty &&
        (!isCurrent || widget.showCurrentTranslation);
    final textStyle = TextStyle(
      fontSize: isCurrent
          ? widget.mainFontSize
          : (widget.mainFontSize - 2).clamp(10.0, 40.0),
      height: 1.45,
      fontWeight: isCurrent ? FontWeight.w500 : FontWeight.w400,
      color: cs.onSurface.withValues(alpha: isCurrent ? 1 : 0.55),
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isCurrent)
          widget.textBuilder(chunk.text, textStyle, true)
        else
          Text(chunk.text, style: textStyle),
        if (showTranslation) ...[
          const SizedBox(height: 8),
          SelectionArea(
            key: ValueKey('text-tutor-reel-translation-$i'),
            child: Text(
              translation,
              style: TextStyle(
                fontSize: widget.toolFontSize,
                height: 1.4,
                color: cs.onSurfaceVariant.withValues(
                  alpha: isCurrent ? 1 : 0.55,
                ),
              ),
            ),
          ),
        ],
      ],
    );
    final padded = Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: content,
    );
    final card = SizedBox(
      width: double.infinity,
      child: Card(
        key: ValueKey('text-tutor-reel-chunk-$i'),
        elevation: 0,
        margin: EdgeInsets.zero,
        color: isCurrent
            ? cs.secondaryContainer.withValues(alpha: 0.55)
            : Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: isCurrent
              ? BorderSide(color: cs.outlineVariant.withValues(alpha: 0.75))
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        // Inactive chunks select on tap; the active chunk keeps its text's
        // word-lookup/tap gestures.
        child: isCurrent
            ? padded
            : InkWell(
                onTap: () => widget.onSelected(i),
                borderRadius: BorderRadius.circular(16),
                child: padded,
              ),
      ),
    );
    return Padding(
      key: _chunkKeys[i],
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Semantics(
        selected: isCurrent,
        button: !isCurrent,
        label: 'Chunk ${i + 1} of ${widget.chunks.length}',
        child: AnimatedOpacity(
          opacity: isCurrent ? 1 : 0.62,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          child: card,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _ensureKeys(widget.chunks.length);
    final cs = Theme.of(context).colorScheme;
    final current = widget.currentIndex.clamp(
      0,
      widget.chunks.isEmpty ? 0 : widget.chunks.length - 1,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        return Listener(
          onPointerSignal: _onPointerSignal,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragStart: _onVerticalDragStart,
            onVerticalDragUpdate: _onVerticalDragUpdate,
            onVerticalDragEnd: _onVerticalDragEnd,
            child: SizedBox(
              key: _viewportKey,
              width: constraints.maxWidth,
              height: constraints.maxHeight,
              child: SingleChildScrollView(
                key: const ValueKey('text-tutor-chunk-reel'),
                controller: _scroll,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < widget.chunks.length; i++)
                      _buildChunk(i, current, cs),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
