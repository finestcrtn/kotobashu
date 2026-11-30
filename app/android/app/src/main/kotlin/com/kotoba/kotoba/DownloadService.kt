package com.kotoba.kotoba

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder
import android.os.PowerManager
import android.text.format.Formatter
import java.util.Locale

/**
 * Keeps a model download alive while the app is in the background or the
 * screen is locked, and mirrors its progress into a system notification.
 *
 * The download itself still happens in Dart: this service only holds the
 * process at foreground priority (plus a partial wake lock) so Android does
 * not freeze the network or reclaim the app mid-transfer. Progress arrives
 * from Dart through [update]; nothing here touches the file.
 */
class DownloadService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null
    private var title: String = DEFAULT_TITLE

    override fun onCreate() {
        super.onCreate()
        instance = this
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        title = intent?.getStringExtra(EXTRA_TITLE) ?: DEFAULT_TITLE
        val total = intent?.getLongExtra(EXTRA_TOTAL, 0L) ?: 0L
        startForeground(NOTIFICATION_ID, buildNotification(0L, total, indeterminate = true))
        acquireWakeLock()
        return START_NOT_STICKY
    }

    /** Called from Dart for each throttled progress sample. */
    fun update(received: Long, total: Long, newTitle: String?) {
        if (!newTitle.isNullOrEmpty()) title = newTitle
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.notify(
            NOTIFICATION_ID,
            buildNotification(received, total, indeterminate = total <= 0L),
        )
    }

    override fun onDestroy() {
        releaseWakeLock()
        if (instance === this) instance = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    // ---------------------------------------------------------------------
    // Notification
    // ---------------------------------------------------------------------

    private fun createChannel() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Downloads",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Model and voice downloads"
                setShowBadge(false)
                enableVibration(false)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(
        received: Long,
        total: Long,
        indeterminate: Boolean,
    ): Notification {
        val open = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pending = PendingIntent.getActivity(
            this,
            0,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(describe(received, total))
            .setContentIntent(pending)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)

        if (indeterminate) {
            builder.setProgress(0, 0, true)
        } else {
            val percent = ((received * 100) / total).toInt().coerceIn(0, 100)
            builder.setProgress(100, percent, false)
            builder.setSubText(String.format(Locale.US, "%d%%", percent))
        }
        return builder.build()
    }

    private fun describe(received: Long, total: Long): String {
        if (total <= 0L) return "Starting…"
        val done = Formatter.formatFileSize(this, received)
        val all = Formatter.formatFileSize(this, total)
        return "$done of $all"
    }

    // ---------------------------------------------------------------------
    // Wake lock: a foreground service alone does not stop the CPU from
    // suspending with the screen off, which is exactly when the user expects
    // the download to continue.
    // ---------------------------------------------------------------------

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val power = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
        wakeLock = power
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "kotoba:download")
            .apply {
                setReferenceCounted(false)
                acquire(WAKE_LOCK_TIMEOUT_MS)
            }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Throwable) {
            // Nothing useful to do; the OS reclaims it with the process.
        }
        wakeLock = null
    }

    companion object {
        private const val CHANNEL_ID = "kotoba_downloads"
        private const val NOTIFICATION_ID = 0x4B0B
        private const val ACTION_STOP = "com.kotoba.kotoba.action.DOWNLOAD_STOP"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_TOTAL = "total"
        private const val DEFAULT_TITLE = "Downloading"
        private const val WAKE_LOCK_TIMEOUT_MS = 6L * 60L * 60L * 1000L

        @Volatile
        private var instance: DownloadService? = null

        fun start(context: Context, title: String, total: Long) {
            val intent = Intent(context, DownloadService::class.java).apply {
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_TOTAL, total)
            }
            context.startForegroundService(intent)
        }

        fun update(received: Long, total: Long, title: String?) {
            instance?.update(received, total, title)
        }

        fun stop(context: Context) {
            instance?.stopSelf()
            instance = null
            context.getSystemService(NotificationManager::class.java)
                ?.cancel(NOTIFICATION_ID)
        }
    }
}
