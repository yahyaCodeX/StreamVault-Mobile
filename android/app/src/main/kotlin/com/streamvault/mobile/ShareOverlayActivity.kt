package com.streamvault.mobile

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class ShareOverlayActivity : FlutterActivity() {
    companion object {
        private const val SHARE_CHANNEL = "com.streamvault.mobile/share"
    }

    private var shareChannel: MethodChannel? = null
    private var pendingSharedText: String? = null
    private lateinit var ytDlpBridge: YtDlpBridge

    override fun getInitialRoute(): String = "/share-overlay"

    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode {
        return FlutterActivityLaunchConfigs.BackgroundMode.transparent
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Capture the incoming SEND intent BEFORE super.onCreate() so
        // pendingSharedText is ready before Flutter boots ShareOverlayScreen.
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
                        result.success(pendingSharedText)
                    }
                    "closeOverlay" -> {
                        pendingSharedText = null
                        result.success(null)
                        finish()
                    }
                    "enqueueInMainApp" -> {
                        val launch = Intent(this@ShareOverlayActivity, MainActivity::class.java).apply {
                            action = MainActivity.ACTION_QUEUE_SYNC
                            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
                        }
                        startActivity(launch)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent, notifyFlutter = true)
    }

    override fun onDestroy() {
        pendingSharedText = null
        super.onDestroy()
    }

    private fun handleShareIntent(intent: Intent?, notifyFlutter: Boolean) {
        if (intent == null) return
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_VIEW) return

        val rawText = extractSharedText(intent)?.trim()
        if (rawText.isNullOrEmpty()) return

        pendingSharedText = rawText
        if (notifyFlutter && shareChannel != null) {
            shareChannel?.invokeMethod("onSharedText", rawText)
        }
    }

    private fun extractSharedText(intent: Intent): String? {
        val parts = mutableListOf<String>()

        intent.getStringExtra(Intent.EXTRA_TEXT)?.let {
            if (it.isNotBlank()) parts.add(it.trim())
        }
        intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.let {
            if (it.isNotBlank() && !parts.contains(it.trim())) parts.add(it.trim())
        }
        intent.getStringExtra(Intent.EXTRA_SUBJECT)?.let {
            if (it.isNotBlank() && !parts.contains(it.trim())) parts.add(it.trim())
        }
        val clip = intent.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) {
                val item = clip.getItemAt(i)
                val coerced = item.coerceToText(this)?.toString()?.trim()
                if (!coerced.isNullOrBlank() && !parts.contains(coerced)) {
                    parts.add(coerced)
                }
                item.uri?.toString()?.trim()?.let {
                    if (it.isNotBlank() && !parts.contains(it)) parts.add(it)
                }
            }
        }
        intent.dataString?.trim()?.let {
            if (it.isNotBlank() && !parts.contains(it)) parts.add(it)
        }

        return if (parts.isEmpty()) null else parts.joinToString(" ")
    }
}
