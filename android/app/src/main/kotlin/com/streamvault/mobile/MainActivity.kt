package com.streamvault.mobile

import android.content.Intent
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val SHARE_CHANNEL = "com.streamvault.mobile/share"
        private const val FOREGROUND_CHANNEL = "com.streamvault.mobile/foreground_download"
        const val ACTION_QUEUE_SYNC = "com.streamvault.mobile.ACTION_QUEUE_SYNC"
    }

    private var shareChannel: MethodChannel? = null
    private var pendingSharedText: String? = null
    private lateinit var ytDlpBridge: YtDlpBridge

    override fun onCreate(savedInstanceState: Bundle?) {
        handleShareIntent(intent, notifyFlutter = false)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ytDlpBridge = YtDlpBridge(applicationContext)
        ytDlpBridge.register(flutterEngine)
        ytDlpBridge.prewarmAsync()
        shareChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SHARE_CHANNEL,
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialSharedText" -> {
                        val text = pendingSharedText
                        pendingSharedText = null
                        result.success(text)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FOREGROUND_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startForeground", "updateProgress" -> {
                    val intent = Intent(this, DownloadForegroundService::class.java).apply {
                        action = if (call.method == "startForeground") {
                            DownloadForegroundService.ACTION_START
                        } else {
                            DownloadForegroundService.ACTION_UPDATE
                        }
                        putExtra(DownloadForegroundService.EXTRA_TITLE, call.argument<String>("title") ?: "StreamVault")
                        putExtra(DownloadForegroundService.EXTRA_PROGRESS, call.argument<Int>("progress") ?: 0)
                        putExtra(DownloadForegroundService.EXTRA_SUBTEXT, call.argument<String>("subtext") ?: "")
                        putExtra(DownloadForegroundService.EXTRA_ACTIVE_COUNT, call.argument<Int>("activeCount") ?: 1)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(true)
                }
                "complete" -> {
                    val intent = Intent(this, DownloadForegroundService::class.java).apply {
                        action = DownloadForegroundService.ACTION_COMPLETE
                        putExtra(DownloadForegroundService.EXTRA_TITLE, call.argument<String>("title") ?: "StreamVault")
                        putExtra(DownloadForegroundService.EXTRA_SUCCESS, call.argument<Boolean>("success") ?: true)
                        putExtra(DownloadForegroundService.EXTRA_ACTIVE_COUNT, call.argument<Int>("activeCount") ?: 0)
                    }
                    startService(intent)
                    result.success(true)
                }
                "stop" -> {
                    val intent = Intent(this, DownloadForegroundService::class.java).apply {
                        action = DownloadForegroundService.ACTION_STOP
                    }
                    startService(intent)
                    result.success(true)
                }
                "scanFile" -> {
                    val path = call.argument<String>("path")
                    if (!path.isNullOrEmpty()) {
                        MediaScannerConnection.scanFile(
                            applicationContext,
                            arrayOf(path),
                            null,
                            null,
                        )
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == ACTION_QUEUE_SYNC) {
            shareChannel?.invokeMethod("onQueueSync", null)
            return
        }
        handleShareIntent(intent, notifyFlutter = true)
    }

    private fun handleShareIntent(intent: Intent?, notifyFlutter: Boolean) {
        if (intent == null) return
        if (intent.action != Intent.ACTION_SEND) return
        if (intent.type != "text/plain") return

        val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
            ?: intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            ?: return

        val trimmed = sharedText.trim()
        if (trimmed.isEmpty()) return

        if (notifyFlutter && shareChannel != null) {
            shareChannel?.invokeMethod("onSharedText", trimmed)
        } else {
            pendingSharedText = trimmed
        }
    }
}
