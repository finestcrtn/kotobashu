// The big progress bar, as a sequence rather than a snapshot.
//
// The bar reported 1–5% while every download was nearly finished. The cause was
// a numerator, not a denominator: `isPresent` is false for every completed
// family while a forced download is running (forcing makes `locate` return null
// on purpose), so the finished 5.23 GB chat model counted as **zero bytes** the
// moment it finished. The bar climbed to 94% with the chat model, then fell to
// ~2% when the 145 MB voice model started and reset the numerator.
//
// The property that matters is therefore "this must never go backwards", and
// that cannot be tested against live widget state — it has to be stepped
// through. Hence the extracted pure function.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/models/model_downloader.dart';
import 'package:kotoba/src/core/models/resource_manifest.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';
import 'package:kotoba/src/features/onboarding/onboarding_page.dart';

/// The real Gemma E4B (5.23 GB), the real voice total (145 MB) and the real
/// dictation total (191 MB). The bug only shows up with lopsided numbers: with
/// three equal files it is invisible.
const int _llm = 5234075552;
const int _tts = 145000000;
const int _stt = 191000000;
const int _total = _llm + _tts + _stt;

void main() {
  final items = [
    ResourceItem(
        id: 'llm', family: ModelFamily.llm, label: 'Chat model', why: '',
        artifacts: const [], bytes: _llm),
    ResourceItem(
        id: 'tts', family: ModelFamily.tts, label: 'Voice', why: '',
        artifacts: const [], bytes: _tts),
    ResourceItem(
        id: 'stt', family: ModelFamily.stt, label: 'Dictation', why: '',
        artifacts: const [], bytes: _stt),
  ];

  double? bar(Map<String, DownloadProgress> progress, Set<String> completed,
          {bool presentAnywhere = false}) =>
      OnboardingPage.aggregateProgress(
        items: items,
        progress: progress,
        completed: completed,
        // Nothing is on disk: this is a forced re-download, which is exactly
        // when the reported bug happened.
        isPresent: (_) => presentAnywhere,
      );

  test('the reported sequence never goes backwards', () {
    // 1. Chat model in flight, finished.
    final llmDone = bar({'llm': DownloadProgress(received: _llm, total: _llm)},
        {'llm'})!;
    expect(llmDone, closeTo(_llm / _total, 1e-9));
    expect(llmDone, greaterThan(0.9));

    // 2. Voice starts from zero. **This is the bug**: the numerator used to
    //    become just the voice model's bytes, dropping the bar to ~2%.
    final voiceStarts = bar({'tts': DownloadProgress(received: 0, total: _tts)},
        {'llm'})!;
    expect(voiceStarts, closeTo(llmDone, 1e-9),
        reason: 'a new file starting must not reset the finished ones to zero');

    // 3. Through the rest of the run, at every step.
    var previous = voiceStarts;
    for (final received in [0, _tts ~/ 2, _tts]) {
      final now = bar({'tts': DownloadProgress(received: received, total: _tts)},
          {'llm'})!;
      expect(now, greaterThanOrEqualTo(previous),
          reason: 'the bar fell while downloading voice');
      previous = now;
    }
    for (final received in [0, _stt ~/ 3, _stt]) {
      final now = bar({'stt': DownloadProgress(received: received, total: _stt)},
        {'llm', 'tts'})!;
      expect(now, greaterThanOrEqualTo(previous),
          reason: 'the bar fell while downloading dictation');
      previous = now;
    }
    expect(previous, closeTo(1.0, 1e-9), reason: 'and it must actually reach 1');
  });

  test('completed families count even when the filesystem says otherwise', () {
    // One physical state — chat model fetched, voice in flight, dictation
    // untouched — expressed two ways: forced (nothing looks present) and
    // ordinary (the chat model really is on disk). Both must agree.
    final running = {'tts': DownloadProgress(received: 500, total: _tts)};
    final forced = bar(running, {'llm'})!;
    final ordinary = OnboardingPage.aggregateProgress(
      items: items,
      progress: running,
      completed: {},
      isPresent: (i) => i.id == 'llm',
    )!;
    expect(forced, closeTo(ordinary, 1e-9),
        reason: 'a completed family must count identically either way');
  });

  test('no bar when nothing is running', () {
    // An idle screen must show no bar, not 0% and not a pointless 100%.
    expect(bar({}, {'llm', 'tts', 'stt'}), isNull);
    expect(bar({}, {}), isNull);
  });

  test('a family that failed is not counted as done', () {
    // STT failed, so retrying it must not read as 100%. This is the state the
    // user was in when they pressed Download a second time.
    final v = bar({'stt': DownloadProgress(received: 0, total: _stt)},
        {'llm', 'tts'})!;
    expect(v, closeTo((_llm + _tts) / _total, 1e-9));
    expect(v, lessThan(1.0),
        reason: 'a bar at 100% with a broken file behind it is a lie');
  });
}