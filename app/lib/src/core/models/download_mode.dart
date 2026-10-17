import 'dart:io';

/// The one place that decides whether onboarding may trust files already on disk.
///
/// **The environment variable is the ONLY switch, and it is the only one for a
/// reason: it is how the developer says "this launch".** A marker file was
/// tried before, and it broke the rule that matters — *launched with the flag,
/// launched without the flag, and nothing in between*. A file on disk does not
/// know how the next launch happens, so a machine that was tested once forced a
/// re-download forever after, and the user had no way to tell. Environment
/// variables are per-process by definition, which is exactly the property that
/// was wanted.
///
/// **To force:** `KOTOBA_FORCE_DOWNLOAD=1 ./kotoba`
/// **To stop:** launch it any other way. There is nothing to undo and nothing
/// that survives a relaunch.
///
/// `override` is the test seam, kept because `Platform.environment` is an
/// unmodifiable map on this SDK.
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
  ///
  /// **Only ever the environment variable, or the test seam.** Nothing else,
  /// ever — see the class comment for why a marker file was removed.
  static bool get force =>
      override ??
      (Platform.environment[forceEnvVar] == '1' ||
          Platform.environment[forceEnvVar] == 'true');

  /// What the switch is set to right now, for the log and the settings screen.
  static String describe() => force
      ? 'FORCED — every model will be re-downloaded '
          '($forceEnvVar=1 is set in this process)'
      : 'normal — files already on disk are used as-is';
}