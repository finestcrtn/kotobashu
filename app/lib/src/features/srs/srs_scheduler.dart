// SM-2 scheduler port (Phase 12) — faithful to Anki rslib SM-2 path.
//
// References:
//  - rslib/src/scheduler/states/review.rs:16-20 constants
//  - rslib/src/deckconfig/mod.rs:41-102 defaults
//  - rslib/src/scheduler/states/steps.rs:7-101 learn steps
//  - rslib/src/scheduler/states/review.rs:220-289 passing intervals
//  - rslib/src/scheduler/states/review.rs:76-136 failing
//  - rslib/src/scheduler/states/learning.rs:29-195
//  - rslib/src/scheduler/states/relearning.rs:37-203
//  - rslib/src/scheduler/states/fuzz.rs:16-32
//
// Pure Dart, no Flutter imports. Clock injected via nowMs.
// Simplified: due is unix ms uniformly (Anki uses days-since-creation for review;
// we use ms for all states and convert interval days → ms on scheduling).
library;

import 'dart:math' as math;

import 'srs_card.dart';

class DeckConfig {
  const DeckConfig({
    this.learnSteps = const [1.0, 10.0],
    this.relearnSteps = const [10.0],
    this.graduatingGood = 1,
    this.graduatingEasy = 4,
    this.initialEase = 2.5,
    this.easyMultiplier = 1.3,
    this.hardMultiplier = 1.2,
    this.lapseMultiplier = 0.0,
    this.intervalMultiplier = 1.0,
    this.maximumInterval = 36500,
    this.minimumLapse = 1,
    this.leechThreshold = 8,
  });

  final List<double> learnSteps;
  final List<double> relearnSteps;
  final int graduatingGood;
  final int graduatingEasy;
  final double initialEase;
  final double easyMultiplier;
  final double hardMultiplier;
  final double lapseMultiplier;
  final double intervalMultiplier;
  final int maximumInterval;
  final int minimumLapse;
  final int leechThreshold;
}

class SrsScheduler {
  const SrsScheduler({this.config = const DeckConfig(), this.fuzzFactor});

  final DeckConfig config;

  /// 0..1 fuzz seed; null = deterministic (no fuzz, for tests).
  final double? fuzzFactor;

  static const _minEase = 1.3;
  static const _againDelta = -0.2;
  static const _hardDelta = -0.15;
  static const _easyDelta = 0.15;

  // --- fuzz ---

  int _withFuzz(int interval) {
    if (fuzzFactor == null) return interval.clamp(1, config.maximumInterval);
    if (interval < 2) return interval;
    final f = fuzzFactor!;
    // from fuzz.rs: delta = 1 + 0.15*(min(n,7)-2.5)+0.1*(min(n,20)-7)+0.05*(n-20)
    double delta = 1;
    delta += 0.15 * (math.min(interval, 7) - 2.5);
    if (interval > 7) delta += 0.1 * (math.min(interval, 20) - 7);
    if (interval > 20) delta += 0.05 * (interval - 20);
    final lower = (interval - delta).round().clamp(1, config.maximumInterval);
    final upper = (interval + delta).round().clamp(1, config.maximumInterval);
    return (lower + f * (upper - lower + 1)).floor().clamp(lower, upper);
  }

  int _clampInterval(int v) => v.clamp(1, config.maximumInterval);

  // --- learn steps helpers (steps.rs) ---

  int _againDelay(List<double> steps) => (steps.first * 60 * 1000).round();

  int _hardDelay(List<double> steps, int remaining) {
    if (steps.length == 1)
      return (steps.first * 60 * 1000 * 1.5).round().clamp(0, 24 * 3600 * 1000);
    final idx = steps.length - remaining;
    if (idx == 0) {
      return ((steps[0] + steps[1]) / 2 * 60 * 1000).round();
    }
    return (steps[idx] * 60 * 1000).round();
  }

  int? _goodDelay(List<double> steps, int remaining) {
    final idx = steps.length - remaining;
    final next = idx + 1;
    if (next >= steps.length) return null;
    return (steps[next] * 60 * 1000).round();
  }

  // --- main API ---

  /// Preview intervals for the 4 buttons (due delta ms).
  Map<SrsRating, int> previewDueDelta(SrsCard card, int nowMs) {
    final states = _nextStates(card, nowMs);
    return {for (final e in states.entries) e.key: e.value.due - nowMs};
  }

  SrsCard answer(SrsCard card, SrsRating rating, int nowMs) {
    return _nextStates(card, nowMs)[rating]!.copyWith(lastRating: rating);
  }

  Map<SrsRating, SrsCard> _nextStates(SrsCard card, int nowMs) {
    switch (card.state) {
      case SrsCardState.newCard:
        return _newStates(card, nowMs);
      case SrsCardState.learning:
        return _learningStates(
          card,
          nowMs,
          config.learnSteps,
          isRelearn: false,
        );
      case SrsCardState.review:
        return _reviewStates(card, nowMs);
      case SrsCardState.relearning:
        return _relearningStates(card, nowMs);
    }
  }

  Map<SrsRating, SrsCard> _newStates(SrsCard card, int nowMs) {
    // New delegates to learning with remaining = len
    final learnCard = card.copyWith(
      state: SrsCardState.learning,
      remainingSteps: config.learnSteps.length,
      ease: config.initialEase,
    );
    return _learningStates(
      learnCard,
      nowMs,
      config.learnSteps,
      isRelearn: false,
      isNew: true,
    );
  }

  Map<SrsRating, SrsCard> _learningStates(
    SrsCard card,
    int nowMs,
    List<double> steps, {
    bool isRelearn = false,
    bool isNew = false,
  }) {
    final len = steps.length;
    final rem = card.remainingSteps.clamp(1, len);
    // Again
    final againDue = nowMs + _againDelay(steps);
    final again = card.copyWith(
      state: SrsCardState.learning,
      remainingSteps: len,
      due: againDue,
      reps: card.reps + 1,
    );
    // Hard
    final hardDue = nowMs + _hardDelay(steps, rem);
    final hard = card.copyWith(
      state: SrsCardState.learning,
      remainingSteps: rem,
      due: hardDue,
      reps: card.reps + 1,
    );
    // Good
    final goodDelay = _goodDelay(steps, rem);
    SrsCard good;
    if (goodDelay != null) {
      good = card.copyWith(
        state: SrsCardState.learning,
        remainingSteps: rem - 1,
        due: nowMs + goodDelay,
        reps: card.reps + 1,
      );
    } else {
      // graduate
      final interval = isRelearn ? card.interval : config.graduatingGood;
      final fuzzed = _withFuzz(interval);
      good = card.copyWith(
        state: SrsCardState.review,
        interval: fuzzed,
        due: nowMs + fuzzed * 24 * 3600 * 1000,
        remainingSteps: 0,
        ease: card.ease == 0 ? config.initialEase : card.ease,
        reps: card.reps + 1,
      );
    }
    // Easy — always graduates
    final easyInterval = _withFuzz(config.graduatingEasy);
    // ensure easy > good when good also graduates
    final easyIntervalClamped = good.state == SrsCardState.review
        ? math.max(easyInterval, good.interval + 1)
        : easyInterval;
    final easy = card.copyWith(
      state: SrsCardState.review,
      interval: easyIntervalClamped,
      due: nowMs + easyIntervalClamped * 24 * 3600 * 1000,
      remainingSteps: 0,
      ease: card.ease == 0 ? config.initialEase : card.ease,
      reps: card.reps + 1,
    );

    return {
      SrsRating.again: again,
      SrsRating.hard: hard,
      SrsRating.good: good,
      SrsRating.easy: easy,
    };
  }

  Map<SrsRating, SrsCard> _reviewStates(SrsCard card, int nowMs) {
    final scheduled = card.interval;
    final elapsedMs = nowMs - (card.due - scheduled * 24 * 3600 * 1000);
    // If due is in future (early review), elapsed < scheduled. Our due is ms, so compute elapsed days
    // For simplicity, compute elapsedDays from interval and now-due
    final elapsedDays = (elapsedMs / (24 * 3600 * 1000)).floor();
    final daysLate =
        (nowMs - card.due) ~/ (24 * 3600 * 1000); // negative if early
    final isEarly = daysLate < 0;

    // Failing — Again
    final againEase = math.max(card.ease + _againDelta, _minEase);
    final rawAgainInterval = (scheduled * config.lapseMultiplier).round();
    final againInterval = _clampInterval(
      _withFuzz(math.max(rawAgainInterval, config.minimumLapse)),
    );
    final againReview = card.copyWith(
      interval: againInterval,
      ease: againEase,
      lapses: card.lapses + 1,
      reps: card.reps + 1,
    );
    // If relearn steps exist, go to relearning else stay review
    SrsCard again;
    if (config.relearnSteps.isNotEmpty) {
      final delay = _againDelay(config.relearnSteps);
      again = againReview.copyWith(
        state: SrsCardState.relearning,
        remainingSteps: config.relearnSteps.length,
        due: nowMs + delay,
      );
    } else {
      again = againReview.copyWith(
        state: SrsCardState.review,
        due: nowMs + againInterval * 24 * 3600 * 1000,
      );
    }

    // Passing intervals
    int hardInterval, goodInterval, easyInterval;
    if (isEarly) {
      // early: review.rs 260-289 simplified
      final elapsed = elapsedDays.clamp(0, 100000);
      hardInterval = _clampInterval(
        _withFuzz(
          math.max(
            (elapsed * config.hardMultiplier).round(),
            (scheduled * config.hardMultiplier / 2).round(),
          ),
        ),
      );
      final goodBase = math.max((elapsed * card.ease).round(), scheduled);
      goodInterval = _clampInterval(_withFuzz(goodBase));
      final easyBase =
          (math.max((elapsed * card.ease).round(), scheduled) *
                  (config.easyMultiplier - (config.easyMultiplier - 1) / 2))
              .round();
      easyInterval = _clampInterval(_withFuzz(easyBase));
      // ensure monotonic
      if (hardInterval >= goodInterval) goodInterval = hardInterval + 1;
      if (goodInterval >= easyInterval) easyInterval = goodInterval + 1;
      hardInterval = hardInterval.clamp(1, config.maximumInterval);
      goodInterval = goodInterval.clamp(1, config.maximumInterval);
      easyInterval = easyInterval.clamp(1, config.maximumInterval);
    } else {
      // non-early
      hardInterval = _clampInterval(
        _withFuzz(
          ((scheduled * config.hardMultiplier * config.intervalMultiplier)
              .round()),
        ),
      );
      // min = scheduled+1 if hardMult>1
      if (config.hardMultiplier > 1 && hardInterval <= scheduled)
        hardInterval = scheduled + 1;
      final goodBase =
          ((scheduled + daysLate / 2) * card.ease * config.intervalMultiplier)
              .round();
      goodInterval = _clampInterval(_withFuzz(goodBase));
      if (goodInterval <= hardInterval) goodInterval = hardInterval + 1;
      if (goodInterval <= scheduled) goodInterval = scheduled + 1;
      final easyBase =
          ((scheduled + daysLate) *
                  card.ease *
                  config.easyMultiplier *
                  config.intervalMultiplier)
              .round();
      easyInterval = _clampInterval(_withFuzz(easyBase));
      if (easyInterval <= goodInterval) easyInterval = goodInterval + 1;
    }

    final hard = card.copyWith(
      state: SrsCardState.review,
      interval: hardInterval,
      due: nowMs + hardInterval * 24 * 3600 * 1000,
      ease: math.max(card.ease + _hardDelta, _minEase),
      reps: card.reps + 1,
    );
    final good = card.copyWith(
      state: SrsCardState.review,
      interval: goodInterval,
      due: nowMs + goodInterval * 24 * 3600 * 1000,
      ease: card.ease,
      reps: card.reps + 1,
    );
    final easy = card.copyWith(
      state: SrsCardState.review,
      interval: easyInterval,
      due: nowMs + easyInterval * 24 * 3600 * 1000,
      ease: card.ease + _easyDelta,
      reps: card.reps + 1,
    );

    return {
      SrsRating.again: again,
      SrsRating.hard: hard,
      SrsRating.good: good,
      SrsRating.easy: easy,
    };
  }

  Map<SrsRating, SrsCard> _relearningStates(SrsCard card, int nowMs) {
    final steps = config.relearnSteps;
    final rem = card.remainingSteps.clamp(1, steps.length);
    // Again — reset to first step
    final againDelay = _againDelay(steps);
    final again = card.copyWith(
      state: SrsCardState.relearning,
      remainingSteps: steps.length,
      due: nowMs + againDelay,
      reps: card.reps + 1,
    );
    // Hard — stay same step
    final hard = card.copyWith(
      state: SrsCardState.relearning,
      remainingSteps: rem,
      due: nowMs + _hardDelay(steps, rem),
      reps: card.reps + 1,
    );
    // Good — advance or graduate
    final goodDelay = _goodDelay(steps, rem);
    SrsCard good;
    if (goodDelay != null) {
      good = card.copyWith(
        state: SrsCardState.relearning,
        remainingSteps: rem - 1,
        due: nowMs + goodDelay,
        reps: card.reps + 1,
      );
    } else {
      // graduate: interval = previous review interval +1? Anki relearning easy graduates to interval+1
      // For good, graduate to same interval (review interval preserved) — here use card.interval
      final interval = card.interval > 0 ? card.interval : 1;
      good = card.copyWith(
        state: SrsCardState.review,
        interval: interval,
        due: nowMs + interval * 24 * 3600 * 1000,
        remainingSteps: 0,
        reps: card.reps + 1,
      );
    }
    // Easy — always graduates with +1
    final easyInterval = (card.interval > 0 ? card.interval + 1 : 1);
    final fuzzedEasy = _withFuzz(easyInterval);
    final easy = card.copyWith(
      state: SrsCardState.review,
      interval: fuzzedEasy,
      due: nowMs + fuzzedEasy * 24 * 3600 * 1000,
      remainingSteps: 0,
      reps: card.reps + 1,
    );
    return {
      SrsRating.again: again,
      SrsRating.hard: hard,
      SrsRating.good: good,
      SrsRating.easy: easy,
    };
  }
}
