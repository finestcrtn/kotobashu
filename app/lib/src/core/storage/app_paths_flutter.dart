import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../debug/debug_log.dart';
import '../models/download_mode.dart';
import 'app_paths.dart';
import 'app_storage.dart';

/// The one place `path_provider` is called.
///
/// Split from [AppPaths] deliberately. `AppPaths` answers "where", which is pure
/// logic over a handful of platform rules and must stay testable without a
/// plugin. The moment it imported `path_provider`, it transitively pulled in
/// `dart:ui`, and **every `dart run tool/…` that touched it stopped working** —
/// including the checks that verify model pins, which is exactly the code that
/// most needs to run outside a test harness. That failure cost two round trips
/// to diagnose and would have recurred for anything else written against it.
/// The one support directory every subsystem must use (models, TTS, STT,
/// dictionary, SRS, references, voice previews). Keeps macOS data-root
/// migration in a single place.
Future<Directory> systemSupportDirectory() async =>
    Directory(await AppStorage.systemDefaultRoot());

/// The real layout, with every directory created.
Future<AppPaths> appPathsSystemDefault() async {
  final paths = AppPaths.fromProvider(
    adoptedDirs: adoptedModelDirsFromEnvironment(),
    supportDir: await AppStorage.systemDefaultRoot(),
    // `getApplicationCacheDirectory()` is FOLDERID_LocalAppData on Windows —
    // mislabelled by the plugin, but exactly the non-roaming directory models
    // belong in.
    localAppData: (await getApplicationCacheDirectory()).path,
    cacheDir: (await getTemporaryDirectory()).path,
  );
  await paths.ensureCreated();
  paths.registerModelLocations();
  // Logged on every launch, not only when onboarding is reached. A developer
  // switch that is invisible when it is on produces a very confusing test: the
  // app insists on re-downloading five gigabytes and there is no explanation
  // anywhere except the code.
  DebugLog.log('DOWNLOAD-MODE', DownloadMode.describe());
  return paths;
}
