// Single place for the mobile-platform decision.
//
// Every Android-only behaviour in the app goes through this flag so desktop
// builds keep exactly their existing code paths. Tests can override it to
// exercise the Android gates without an emulator.
library;

import 'dart:io';

class AppPlatform {
  AppPlatform._();

  static bool? _androidOverride;

  static bool get isAndroid => _androidOverride ?? Platform.isAndroid;

  /// Test seam. Pass null to restore the real platform value.
  static void setAndroidForTests(bool? value) => _androidOverride = value;
}
