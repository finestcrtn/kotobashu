// The lookup card must ALWAYS be fully visible. These tests pin the geometry:
//  - it keeps one uniform scale for the whole card (full size normally)
//  - it prefers above the word, flips below near the top edge
//  - it is clamped into the safe area near every screen edge, even when the
//    word sits where neither side has full room.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/popup_placement.dart';
import 'package:kotoba/src/features/lookup/word_lookup_popup.dart';

void main() {
  const screen = Size(400, 800);
  const noPadding = EdgeInsets.zero;
  const natural = Size(kWordLookupPopupWidth, kWordLookupPopupHeight);
  const scale = kWordLookupPopupScale;
  const w = kWordLookupPopupWidth * scale; // 260
  const h = kWordLookupPopupHeight * scale; // 300
  const gap = 10.0;
  const margin = 8.0;

  Offset place(Rect anchor, {Size size = screen, EdgeInsets pad = noPadding}) =>
      PopupPlacement.place(
        anchor: anchor,
        screen: size,
        padding: pad,
        naturalSize: natural,
        scale: scale,
      );

  void expectFullyVisible(Offset pos, Rect anchor) {
    expect(pos.dx, greaterThanOrEqualTo(margin), reason: 'left edge');
    expect(pos.dy, greaterThanOrEqualTo(margin), reason: 'top edge');
    expect(
      pos.dx + w,
      lessThanOrEqualTo(screen.width - margin),
      reason: 'right edge',
    );
    expect(
      pos.dy + h,
      lessThanOrEqualTo(screen.height - margin),
      reason: 'bottom edge',
    );
  }

  test('the card is shown at its original full size', () {
    expect(scale, 1.0);
    expect(w, 260);
    expect(h, 300);
  });

  test('fitScale only reduces the card on a window too small for it', () {
    expect(
      PopupPlacement.fitScale(
        screen: screen,
        padding: noPadding,
        naturalSize: natural,
        scale: scale,
      ),
      1.0,
    );
    final tinyScale = PopupPlacement.fitScale(
      screen: const Size(400, 300),
      padding: noPadding,
      naturalSize: natural,
      scale: scale,
    );
    expect(tinyScale, lessThan(1.0));
    expect(natural.height * tinyScale, lessThanOrEqualTo(300 - 16));
  });

  test('word near the bottom -> card ABOVE it, fully visible', () {
    final pos = place(const Rect.fromLTRB(150, 700, 250, 720));
    expect(
      pos.dy + h,
      closeTo(700 - gap, 0.01),
      reason: 'card bottom sits just above the word',
    );
    expectFullyVisible(pos, const Rect.fromLTRB(150, 700, 250, 720));
  });

  test('word near the top -> card BELOW it, fully visible', () {
    final pos = place(const Rect.fromLTRB(150, 30, 250, 50));
    expect(
      pos.dy,
      closeTo(50 + gap, 0.01),
      reason: 'card top sits just below the word',
    );
    expect(pos.dy, greaterThan(50), reason: 'card must be below the word');
    expectFullyVisible(pos, const Rect.fromLTRB(150, 30, 250, 50));
  });

  test('word in the middle -> still prefers ABOVE', () {
    final pos = place(const Rect.fromLTRB(150, 400, 250, 420));
    expect(pos.dy + h, closeTo(400 - gap, 0.01));
    expectFullyVisible(pos, const Rect.fromLTRB(150, 400, 250, 420));
  });

  test('word at the left edge -> card clamped inside', () {
    final anchor = Rect.fromCenter(
      center: const Offset(20, 400),
      width: 20,
      height: 20,
    );
    final pos = place(anchor);
    expect(pos.dx, margin);
    expectFullyVisible(pos, anchor);
  });

  test('word at the right edge -> card clamped inside', () {
    final anchor = Rect.fromCenter(
      center: const Offset(390, 400),
      width: 20,
      height: 20,
    );
    final pos = place(anchor);
    expect(pos.dx + w, closeTo(screen.width - margin, 0.01));
    expectFullyVisible(pos, anchor);
  });

  test(
    'neither side fits -> larger side chosen, card clamped fully on-screen',
    () {
      // Short screen: the word sits where neither 300px side fits, so the
      // fallback (larger side + clamp) must keep the whole card visible.
      final anchor = const Rect.fromLTRB(150, 150, 250, 170);
      final pos = place(anchor, size: const Size(400, 340));
      expect(pos.dy, greaterThanOrEqualTo(margin));
      expect(pos.dy + h, lessThanOrEqualTo(340 - margin));
    },
  );

  test('safe-area padding is respected', () {
    final pos = place(
      const Rect.fromLTRB(150, 400, 250, 420),
      pad: const EdgeInsets.fromLTRB(30, 40, 30, 40),
    );
    expect(pos.dx, greaterThanOrEqualTo(30 + margin));
    expect(pos.dx + w, lessThanOrEqualTo(400 - 30 - margin));
    expect(pos.dy, greaterThanOrEqualTo(40 + margin));
    expect(pos.dy + h, lessThanOrEqualTo(800 - 40 - margin));
  });
}
