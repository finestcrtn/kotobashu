// Test seam for the shared language detector.
//
// Production loads lid.176 from rootBundle at startup. Unit tests exercise the
// same gates, so they load the bundled file straight from disk into the same
// shared labeler. Without this, gates fall back to a script-only decision and
// cannot tell English from German.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/tts_language_labeler.dart';

bool _registered = false;

void ensureLanguageModelLoaded() {
  if (_registered) return;
  _registered = true;
  setUpAll(() async {
    await TtsLanguageLabeler.shared
        .load(File('assets/lid.176.ftz').readAsBytesSync());
  });
}
