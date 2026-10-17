// Executes the download path for real, against Hugging Face, into a throwaway
// folder -- the three things that have never run on a machine where every model
// was already present, which is why "correctly skipped" was indistinguishable
// from "broken".
//
//   dart run tool/download_probe.dart
//
// It runs the *forced* path (`DownloadMode.override`, the same thing the
// `KOTOBA_FORCE_DOWNLOAD` env var and the `force-download` marker file do), so
// this is the switch's own test: if the switch stops forcing, this probe fails.
//
// Covers:
//   1. bytes really move and the progress callback is really called
//   2. the file lands at the exact pinned size, with no `.part` left behind
//   3. a finished download is trusted once the switch is off -- otherwise every
//      launch would re-fetch
//   4. resume: a killed download's `.part` is picked up with a Range request,
//      completed, and still byte-identical
//
// (4) is the one that matters most. A resumed file that quietly keeps its old
// first half is a plausible-looking model that is quietly wrong, and the only
// thing between that and the user is the SHA-256 check.
import 'dart:io';

import 'package:kotoba/src/core/models/download_mode.dart';
import 'package:kotoba/src/core/models/model_downloader.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';

/// The cheapest pinned artifact. The point is to exercise the machinery, and
/// gigabytes make iteration miserable.
ModelArtifact get _probe {
  final all = [...SttModelCatalog.all]
    ..sort((a, b) => a.sizeBytes.compareTo(b.sizeBytes));
  return all.first;
}

Future<void> main() async {
  final a = _probe;
  final dest = Directory.systemTemp.createTempSync('kotoba_dlprobe');
  var failures = 0;
  void check(String what, bool ok) {
    if (!ok) failures++;
    stdout.writeln('${ok ? "  ok  " : "  FAIL"}  $what');
  }

  try {
    stdout.writeln('artifact: ${a.repo}/${a.path}  ${a.sizeBytes} bytes');
    stdout.writeln('');

    // ---- 1 + 2: forced download actually transfers, and lands correctly ----
    DownloadMode.override = true;
    stdout.writeln(DownloadMode.describe());
    var ticks = 0;
    final sw = Stopwatch()..start();
    final path = await ModelDownloader(
      destinationDir: dest,
      onProgress: (_) => ticks++,
    ).download(a);
    sw.stop();

    check('the progress callback fired (a bar that never moves proves nothing)',
        ticks > 1);
    check('the file exists', File(path).existsSync());
    check('it is exactly the pinned size',
        File(path).lengthSync() == a.sizeBytes);
    check('no .part left behind',
        !File('$path.part').existsSync());

    // Still forced, so this MUST be false -- that is the switch working.
    check('isVerified refuses to trust anything while forced',
        !(await ModelDownloader(destinationDir: dest).isVerified(a)));
    stdout.writeln('');

    // ---- 3: the ordinary path trusts what was just fetched ----------------
    DownloadMode.override = false;
    final dl = ModelDownloader(destinationDir: dest);
    check('once un-forced, the downloaded file is trusted',
        await dl.isVerified(a));
    check('and the cheap size check agrees', dl.isPresentBySize(a));
    stdout.writeln('');

    // ---- 4: resume from a killed download ----------------------------------
    final real = File(path).readAsBytesSync();
    File(path).deleteSync();
    final cut = (real.length * 0.4).floor();
    File('$path.part').writeAsBytesSync(real.sublist(0, cut));
    stdout.writeln('resuming from a .part of $cut bytes...');

    final resumed = await ModelDownloader(destinationDir: dest).download(a);
    final got = File(resumed).readAsBytesSync();
    check('the resumed file has the full length', got.length == real.length);
    check('it is byte-identical to the single-shot download',
        _identical(got, real));
    check('and it verifies', await dl.isVerified(a));
    check('the .part was cleaned up', !File('$path.part').existsSync());
  } finally {
    try {
      dest.deleteSync(recursive: true);
    } catch (_) {
      // A leftover temp folder is not worth failing the probe over.
    }
  }

  stdout.writeln('');
  stdout.writeln(failures == 0
      ? 'download path is working.'
      : '$failures check(s) FAILED.');
  exit(failures == 0 ? 0 : 1);
}

bool _identical(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}