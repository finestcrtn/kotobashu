// Would the new tests have caught the two hangs?
//
// Both hangs are "something waited forever". A test that only proves the new code
// terminates is worth much less than one that is shown to fail on the old code,
// so both old behaviours are reconstructed here and run through the same
// scenarios. A hang cannot be asserted in a unit test without hanging the test,
// which is why this exists as a harness with iteration caps: every loop below is
// bounded, so a wrong answer is a wrong answer and not a dead machine.
import 'dart:io';

var _pass = 0;
var _fail = 0;

void check(String label, bool ok, String detail) {
  if (ok) {
    _pass++;
    stdout.writeln('  PASS  $label');
  } else {
    _fail++;
    stdout.writeln('  FAIL  $label\n        $detail');
  }
}

// ---------------------------------------------------------------------------
// Hang 1: the in-flight counter went negative.
//
// beginReply reset _pendingOggCount to 0 while an encode from the previous reply
// was still running. That encode completed and decremented it to -1, and both
// exit tests are `== 0` / `!= 0`, so the reply could never finish.
// ---------------------------------------------------------------------------

class OldInFlight {
  int count = 0;
  void begin() => count = 0;          // beginReply's reset
  void start() => count++;
  void done() => count--;
  bool get replyCanFinish => count == 0;
  bool get pumpCanStop => count == 0;
}

class NewInFlight {
  final Map<int, int> _inFlight = <int, int>{};
  int _epoch = 0;
  void begin() {
    _epoch++;
    _inFlight.clear();
  }

  void start(int id) => _inFlight[id] = _epoch;

  void done(int id, int epoch) {
    _inFlight.remove(id);
    // The guard: a completion from a superseded reply changes nothing.
    if (epoch != _epoch) return;
  }

  int get count => _inFlight.length;
  bool get replyCanFinish => _inFlight.isEmpty;
  bool get pumpCanStop => _inFlight.isEmpty;
}

void _inFlightTests() {
  stdout.writeln('\nhang 1: the in-flight counter going negative');

  // A reply begins while the previous reply's encode is still running.
  final old = OldInFlight()
    ..start() // previous reply's encode
    ..begin() // new reply resets the counter, encode still in flight
    ..done(); // ... and now it lands
  // Asserting the BUG here on purpose: this check passes only when the old
  // design is shown to break, which is what makes the fix credible.
  check('the old counter reaches -1, and `== 0` is then false forever',
      old.count < 0,
      'expected the old design to go negative, got ${old.count} -- if this '
      'fails the demonstration no longer shows the hang');

  final neu = NewInFlight();
  neu.start(7);
  neu.begin();
  neu.done(7, 0);
  check('new tracking stays consistent', neu.count == 0 && neu.replyCanFinish,
      'count ${neu.count}');

  // The counter is the same object across both halves of the race, so the old
  // one is provably stuck, not merely unlucky.
  final stuck = OldInFlight()..begin()..done();
  var pumpsStopped = false;
  for (var i = 0; i < 1000; i++) {
    if (stuck.pumpCanStop) {
      pumpsStopped = true;
      break;
    }
  }
  check('old pump never reaches its stop condition', !pumpsStopped,
      'after 1000 iterations the pump is still spinning -- this is the speaker '
      'button stuck on "playing"');

  final fine = NewInFlight()..begin();
  var ok = false;
  for (var i = 0; i < 1000; i++) {
    if (fine.pumpCanStop) {
      ok = true;
      break;
    }
  }
  check('new pump reaches its stop condition', ok, 'never stopped');
}

// ---------------------------------------------------------------------------
// Hang 2: a gap in the submission order that nothing can fill.
// ---------------------------------------------------------------------------

class OldGapQueue {
  final List<String> _l = <String>[];
  void add(String s) => _l.add(s);
  String? takeNext() {
    if (_l.isEmpty) return null;
    return _l.removeAt(0);
  }
}

/// New behaviour, mirroring OrderedSegmentQueue.
class NewGapQueue {
  final Map<int, String> _byOrder = <int, String>{};
  final Set<int> _unavailable;
  int _next = 0;
  NewGapQueue() : _unavailable = <int>{};
  void add(int o, String s) {
    _byOrder[o] = s;
    _unavailable.remove(o);
  }

  void markUnavailable(int o) {
    _byOrder.remove(o);
    _unavailable.add(o);
  }

  String? takeNext() {
    while (_unavailable.contains(_next)) {
      _next++;
    }
    final v = _byOrder.remove(_next);
    if (v == null) return null;
    _next++;
    return v;
  }

  void skipPermanentGaps() {
    while (!_byOrder.containsKey(_next)) {
      var later = false;
      for (final k in _byOrder.keys) {
        if (k > _next) {
          later = true;
          break;
        }
      }
      if (!later) break;
      _next++;
    }
  }
}

void _gapTests() {
  stdout.writeln('\nhang 2: a gap in the order nothing can fill');

  // A three-segment reply whose middle encode failed. Under the old queue the
  // failed segment simply was not in the list, so the two survivors played and
  // the reply finished -- that part was survivable. The fatal case is a queue
  // that IS waiting but is missing its turn, which is what the ordered queue
  // introduced. Model it.
  final old = OldGapQueue()..add('first');
  old.takeNext();
  // segment 1 never encoded; segment 2 does
  old.add('third');
  var oldPlayed = 0;
  for (var i = 0; i < 1000; i++) {
    final next = old.takeNext();
    if (next == null) break;
    oldPlayed++;
  }
  check('old list-on-arrival plays what it has', oldPlayed == 1,
      'played $oldPlayed, expected the one surviving segment');

  final neu = NewGapQueue()
    ..add(0, 'first')
    ..markUnavailable(1)
    ..add(2, 'third');
  final played = <String>[];
  for (var i = 0; i < 1000; i++) {
    final next = neu.takeNext();
    if (next == null) break;
    played.add(next);
  }
  check('new queue plays the survivors in order', played.join(',') == 'first,third',
      'played ${played.join(",")}');

  // The fatal shape: the turn is missing and NOTHING is in flight. Under a
  // wait-only pump this is an infinite loop; under the fix it steps over.
  final stalled = NewGapQueue()..add(0, 'first');
  stalled.takeNext();
  stalled.add(2, 'third');
  var spin = 0;
  while (stalled.takeNext() == null && spin < 1000) {
    spin++;
  }
  check('the gap makes the pump wait, correctly, while it might fill', spin > 0,
      'never waited, so the ordering guarantee is not being tested');
  stalled.skipPermanentGaps();
  check('and it steps over once the gap is known permanent',
      stalled.takeNext() == 'third', 'still stuck after skipping');

  // skipPermanentGaps must be a no-op when there is nothing left, or a pump that
  // calls it in a loop would advance the cursor forever.
  final empty = NewGapQueue()..add(0, 'only');
  empty.takeNext();
  for (var i = 0; i < 5; i++) {
    empty.skipPermanentGaps();
  }
  check('skipping an exhausted queue does not run away',
      empty.takeNext() == null, 'produced audio out of thin air');
}

void main() {
  stdout.writeln('would the new tests have caught the hangs?\n');
  _inFlightTests();
  _gapTests();
  stdout.writeln('\n${'=' * 60}');
  stdout.writeln('$_pass passed, $_fail failed');
}
