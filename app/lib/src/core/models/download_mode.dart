import 'dart:io';

import 'package:path/path.dart' as p;

/// The one place that decides whether onboarding may trust files already on disk.
///
/// **This is a temporary developer switch, and reverting it is deleting this
/// file plus the two call sites named below.** It exists because the download path
/// has never actually executed: this machine has every model, so every download
/// was correctly skipped, and "correctly skipped" is indistinguishable from
/// "broken" until something forces the bytes to move.
///
/// Set `KOTOBA_FORCE_DOWNLOAD=1` in the environment to turn it on — no rebuild,
/// no code change, no commit. Unset it and the app is back to trusting what it
/// finds, which is the behaviour that ships.
///
/// Two call sites, both named here so they are easy to find:
///   * `ResourceItem.present`  — reports every file as absent
///   * `ModelDownloader.isVerified` — reports every file as needing fetching
///
/// **Both are required.** Forcing only the first is a trap: the manifest would
/// offer the download, and the downloader would then hash the existing file,
/// find it correct, and return without transferring anything. The bar would fill,
/// complete instantly, and prove nothing.
class DownloadMode {
  DownloadMode._();

  /// The env var that forces a re-download.
  static const String forceEnvVar = 'KOTOBA_FORCE_DOWNLOAD';

  /// The test seam.
  ///
  /// `Platform.environment` is an unmodifiable map on this SDK, so the switch
  /// cannot be flipped from a test the way the rest of the environment-driven
  /// code is. Rather than thread a parameter through every call site for one
  /// developer switch, the value is a static that defaults to the environment.
  /// Null means "ask the environment", which is what shipping always is.
  static bool? override;

  /// True when downloads must happen regardless of what is on disk.
  static bool get force =>
      override ??
      (Platform.environment[forceEnvVar] == '1' ||
          Platform.environment[forceEnvVar] == 'true');

  /// Create this file inside the app's data folder to force a re-download.
  ///
  /// The environment variable is the primary switch, but an env var only
  /// reaches the app if the app is started from a shell — the moment someone
  /// launches it from a desktop entry or a file manager, `KOTOBA_FORCE_DOWNLOAD=1
  /// ./kotoba` is silently ignored and the test appears to do nothing, which is
  /// the most confusing possible failure for a switch whose entire job is to
  /// make downloads happen.
  ///
  /// Reverting is `rm <data folder>/$markerName` — one file, no rebuild, and
  /// impossible to leave switched on by accident somewhere in a menu.
  static const String markerName = 'force-download';

  /// Whether [dataRoot] contains the marker file.
  static bool markedIn(String dataRoot) =>
      File(p.join(dataRoot, markerName)).existsSync();

  /// Adopt the marker file as the current mode.
  ///
  /// Called from `AppPaths.fromProvider` — the one place the data root is
  /// decided — so the path logic lives in exactly one component. Deliberately
  /// only ever *raises* the switch: it never clears [override], so a test that
  /// set it keeps it.
  static void adoptMarker(String dataRoot) {
    if (override == true) return;
    if (markedIn(dataRoot)) override = true;
  }

  /// What the switch is set to right now, for the log and the settings screen.
  static String describe() => force
      ? 'FORCED — every model will be re-downloaded ($forceEnvVar is set '
          'or a "$markerName" marker exists)'
      : 'normal — files already on disk are used as-is';
}