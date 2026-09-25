import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/srs/srs_card.dart';
import 'package:kotoba/src/features/srs/srs_scheduler.dart';

SrsCard newCard({int now = 1000000}) => SrsCard(
      id: 1,
      expression: '古い',
      reading: 'ふるい',
      glossesJson: 'old',
      contextSentence: '机は古い。',
      createdAt: now,
      due: now,
      state: SrsCardState.newCard,
      interval: 0,
      ease: 2.5,
      reps: 0,
      lapses: 0,
      remainingSteps: 2,
    );

void main() {
  group('SrsScheduler SM-2', () {
    const sched = SrsScheduler(fuzzFactor: null);

    test('new card Again stays learning 1m, Hard avg, Good advances, Easy graduates 4d', () {
      final now = 1000000;
      final card = newCard(now: now);
      final again = sched.answer(card, SrsRating.again, now);
      expect(again.state, SrsCardState.learning);
      expect(again.due - now, 60 * 1000);
      expect(again.remainingSteps, 2);

      final hard = sched.answer(card, SrsRating.hard, now);
      expect(hard.state, SrsCardState.learning);
      expect(hard.due - now, ((1 + 10) / 2 * 60 * 1000).round());

      final good = sched.answer(card, SrsRating.good, now);
      expect(good.state, SrsCardState.learning);
      expect(good.remainingSteps, 1);
      expect(good.due - now, 10 * 60 * 1000);

      final easy = sched.answer(card, SrsRating.easy, now);
      expect(easy.state, SrsCardState.review);
      expect(easy.interval, 4);
    });

    test('learning Good graduates to review 1d', () {
      final now = 1000000;
      var card = newCard(now: now);
      card = sched.answer(card, SrsRating.good, now); // remaining 1
      expect(card.state, SrsCardState.learning);
      expect(card.remainingSteps, 1);
      final good2 = sched.answer(card, SrsRating.good, now + 10 * 60 * 1000);
      expect(good2.state, SrsCardState.review);
      expect(good2.interval, 1);
    });

    test('review Good/Hard/Easy intervals monotonic', () {
      final now = 10 * 24 * 3600 * 1000;
      final card = SrsCard(
        id: 1,
        expression: '猫',
        reading: 'ねこ',
        glossesJson: 'cat',
        contextSentence: '猫がいる。',
        createdAt: 0,
        due: now,
        state: SrsCardState.review,
        interval: 10,
        ease: 2.5,
        reps: 5,
        lapses: 0,
        remainingSteps: 0,
      );
      final hard = sched.answer(card, SrsRating.hard, now);
      final good = sched.answer(card, SrsRating.good, now);
      final easy = sched.answer(card, SrsRating.easy, now);
      expect(hard.interval, greaterThan(10));
      expect(good.interval, greaterThan(hard.interval));
      expect(easy.interval, greaterThan(good.interval));
    });

    test('review Again lapses and goes to relearning', () {
      final now = 10 * 24 * 3600 * 1000;
      final card = SrsCard(
        id: 1,
        expression: '猫',
        reading: 'ねこ',
        glossesJson: 'cat',
        contextSentence: '猫がいる。',
        createdAt: 0,
        due: now,
        state: SrsCardState.review,
        interval: 10,
        ease: 2.5,
        reps: 5,
        lapses: 0,
        remainingSteps: 0,
      );
      final again = sched.answer(card, SrsRating.again, now);
      expect(again.lapses, 1);
      expect(again.ease, 2.3);
      expect(again.state, SrsCardState.relearning);
    });

    test('relearning Easy graduates', () {
      final now = 1000000;
      final card = SrsCard(
        id: 1,
        expression: '猫',
        reading: 'ねこ',
        glossesJson: 'cat',
        contextSentence: '猫がいる。',
        createdAt: 0,
        due: now,
        state: SrsCardState.relearning,
        interval: 10,
        ease: 2.5,
        reps: 5,
        lapses: 1,
        remainingSteps: 1,
      );
      final easy = sched.answer(card, SrsRating.easy, now);
      expect(easy.state, SrsCardState.review);
    });
  });
}
