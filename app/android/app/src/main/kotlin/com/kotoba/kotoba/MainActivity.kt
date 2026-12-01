package com.kotoba.kotoba

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Dart asks for this only while a download is running, so the app can
        // keep working with the screen off and show progress in the shade.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "kotoba/download_service",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    requestNotificationPermission()
                    try {
                        DownloadService.start(
                            this,
                            call.argument<String>("title") ?: "Downloading",
                            (call.argument<Number>("total") ?: 0).toLong(),
                        )
                        result.success(null)
                    } catch (e: Throwable) {
                        Log.w("KotobaDownload", "foreground service start failed: $e")
                        result.error("start_failed", e.message, null)
                    }
                }

                "progress" -> {
                    DownloadService.update(
                        (call.argument<Number>("received") ?: 0).toLong(),
                        (call.argument<Number>("total") ?: 0).toLong(),
                        call.argument<String>("title"),
                    )
                    result.success(null)
                }

                "stop" -> {
                    DownloadService.stop(this)
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        // Release Dart stdout is not reliably available through logcat.
        // Surface only model/runtime diagnostics here; the Dart side never
        // forwards prompts, replies, or user content.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "kotoba/llm_diagnostics",
        ).setMethodCallHandler { call, result ->
            if (call.method != "event") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val message = call.argument<String>("message")
            if (message.isNullOrBlank()) {
                result.error("invalid_event", "Missing diagnostic message", null)
            } else {
                Log.i("KotobaLLM", message.take(512))
                result.success(null)
            }
        }
    }

    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        // The download must not depend on the answer: without the permission
        // Android hides the notification, but the foreground service (and the
        // transfer) still run.
        runCatching {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0x4B0B)
        }
    }
}
