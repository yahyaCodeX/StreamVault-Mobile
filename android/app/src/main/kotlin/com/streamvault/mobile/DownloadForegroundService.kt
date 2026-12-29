package com.streamvault.mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

class DownloadForegroundService : Service() {
    companion object {
        const val ACTION_START = "com.streamvault.mobile.fg.START"
        const val ACTION_UPDATE = "com.streamvault.mobile.fg.UPDATE"
        const val ACTION_COMPLETE = "com.streamvault.mobile.fg.COMPLETE"
        const val ACTION_STOP = "com.streamvault.mobile.fg.STOP"

        const val EXTRA_TITLE = "title"
        const val EXTRA_PROGRESS = "progress"
        const val EXTRA_SUBTEXT = "subtext"
        const val EXTRA_SUCCESS = "success"
        const val EXTRA_ACTIVE_COUNT = "activeCount"

        private const val CHANNEL_PROGRESS = "streamvault_downloads_progress"
        private const val CHANNEL_COMPLETE = "streamvault_downloads_complete"
        private const val PROGRESS_NOTIF_ID = 4101
        private var completeNotifCounter = 4200
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannels()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: return START_NOT_STICKY
        val title = intent.getStringExtra(EXTRA_TITLE) ?: "StreamVault Download"
        val progress = intent.getIntExtra(EXTRA_PROGRESS, 0).coerceIn(0, 100)
        val subtext = intent.getStringExtra(EXTRA_SUBTEXT) ?: ""
        val activeCount = intent.getIntExtra(EXTRA_ACTIVE_COUNT, 0)

        when (action) {
            ACTION_START, ACTION_UPDATE -> {
                val notification = buildProgressNotification(title, progress, subtext)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        PROGRESS_NOTIF_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                    )
                } else {
                    startForeground(PROGRESS_NOTIF_ID, notification)
                }
            }

            ACTION_COMPLETE -> {
                val success = intent.getBooleanExtra(EXTRA_SUCCESS, true)
                postCompletionNotification(title, success)
                if (activeCount <= 0) {
                    stopForegroundCompat()
                    stopSelf()
                }
            }

            ACTION_STOP -> {
                stopForegroundCompat()
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    private fun buildProgressNotification(
        title: String,
        progress: Int,
        subtext: String,
    ): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val contentText = when {
            subtext.isNotEmpty() && progress > 0 -> "$progress% · $subtext"
            progress > 0 -> "$progress% downloaded"
            subtext.isNotEmpty() -> subtext
            else -> "Downloading..."
        }

        return NotificationCompat.Builder(this, CHANNEL_PROGRESS)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(contentText)
            .setProgress(100, progress, progress <= 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(pendingIntent)
            .build()
    }

    private fun postCompletionNotification(title: String, success: Boolean) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            1,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(this, CHANNEL_COMPLETE)
            .setSmallIcon(
                if (success) android.R.drawable.stat_sys_download_done
                else android.R.drawable.stat_notify_error,
            )
            .setContentTitle(title)
            .setContentText(
                if (success) "Saved to Downloads/StreamVault"
                else "Download failed — tap to retry",
            )
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setContentIntent(pendingIntent)
            .build()

        completeNotifCounter += 1
        manager.notify(completeNotifCounter, notification)
    }

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (manager.getNotificationChannel(CHANNEL_PROGRESS) == null) {
            val progressChannel = NotificationChannel(
                CHANNEL_PROGRESS,
                "Active Downloads",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Shows live download progress in the background."
                setShowBadge(false)
            }
            manager.createNotificationChannel(progressChannel)
        }

        if (manager.getNotificationChannel(CHANNEL_COMPLETE) == null) {
            val completeChannel = NotificationChannel(
                CHANNEL_COMPLETE,
                "Completed Downloads",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Notifies when a download finishes saving."
            }
            manager.createNotificationChannel(completeChannel)
        }
    }
}
