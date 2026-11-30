package com.kotoba.kotoba

import android.util.Log
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    init {
        // whisper_cpp_flutter_plus loads its native library with
        // DynamicLibrary.open('libwhisper_flutter.so') from Dart. Android's
        // dlopen does not search the app's native-lib dir by bare name; loading
        // it here first registers it under that name so the plugin's lookup
        // succeeds. It is harmless on ABIs the plugin does not ship.
        try {
            System.loadLibrary("whisper_flutter")
        } catch (e: Throwable) {
            Log.w("KotobaSTT", "whisper_flutter native library unavailable: $e")
        }
    }
}
