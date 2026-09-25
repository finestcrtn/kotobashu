import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/play_gap.dart';

void main() {
  group('PlayGapMonitor', () {
    test('no previous segment → first gap is 0', () {
      final mon = PlayGapMonitor(() => 1000);
      expect(mon.segmentStarted(), 0);
      expect(mon.gaps, isEmpty);
    });

    test('records the pause between consecutive segments', () {
      var now = 1000;
      final mon = PlayGapMonitor(() => now);

      mon.segmentStarted(); // seg1 starts (gap 0)
      now = 1600; // seg1 ends
      mon.segmentEnded();
      now = 1635; // seg2 starts — gapless, only 35ms later
      expect(mon.segmentStarted(), 35);
      now = 2600;
      mon.segmentEnded();
      now = 3000; // seg3 starts after a 400ms wait — an audible pause
      expect(mon.segmentStarted(), 400);

      expect(mon.gaps, [35, 400]);
      expect(mon.maxGapMs, 400);
    });

    test('negative gaps (crossfade overlap start) do not inflate the max', () {
      var now = 1000;
      final mon = PlayGapMonitor(() => now);
      mon.segmentStarted();
      now = 1500;
      mon.segmentEnded();
      now = 1460; // next started 40ms BEFORE the previous ended
      expect(mon.segmentStarted(), -40);
      expect(mon.maxGapMs, 0);
    });

    test('reset clears state', () {
      var now = 0;
      final mon = PlayGapMonitor(() => now);
      mon.segmentStarted();
      now = 100;
      mon.segmentEnded();
      now = 200;
      mon.segmentStarted();
      expect(mon.gaps, hasLength(1));
      mon.reset();
      expect(mon.gaps, isEmpty);
      expect(mon.maxGapMs, 0);
    });
  });
}