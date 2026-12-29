package com.streamvault.mobile

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class YtDlpBridge(private val context: Context) {
    companion object {
        private const val METHOD_CHANNEL = "com.streamvault.mobile/ytdlp"
        private const val EVENT_CHANNEL = "com.streamvault.mobile/ytdlp_events"

        @Volatile
        private var initialized = false
        private val prewarmed = AtomicBoolean(false)
        private val initLock = Any()
        private val executor = Executors.newCachedThreadPool()
        private val activeProcesses = ConcurrentHashMap<String, String>()
        private val cancelledJobs = ConcurrentHashMap.newKeySet<String>()
    }

    fun prewarmAsync() {
        if (initialized || !prewarmed.compareAndSet(false, true)) return
        executor.execute {
            try {
                ensureInitialized()
            } catch (_: Exception) {
                prewarmed.set(false)
            }
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                onMethodCall(call, result)
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
    }

    private fun ensureInitialized() {
        if (initialized) return
        synchronized(initLock) {
            if (!initialized) {
                val appContext = context.applicationContext
                YoutubeDL.getInstance().init(appContext)
                FFmpeg.getInstance().init(appContext)
                initialized = true
            }
        }
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> {
                executor.execute {
                    try {
                        ensureInitialized()
                        mainHandler.post { result.success(true) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("INIT_FAILED", e.message ?: "Failed to initialize yt-dlp", null)
                        }
                    }
                }
            }

            "getInfo" -> {
                val url = call.argument<String>("url")?.trim()
                if (url.isNullOrEmpty()) {
                    result.error("INVALID_ARGS", "URL is required", null)
                    return
                }
                executor.execute {
                    try {
                        ensureInitialized()
                        val request = YoutubeDLRequest(url).apply {
                            addOption("--dump-single-json")
                            addOption("--no-playlist")
                            addOption("--no-warnings")
                            addOption("--no-check-certificates")
                            addOption("--socket-timeout", "15")
                            addOption("--concurrent-fragments", "4")
                            if (isYouTubeUrl(url)) {
                                addOption(
                                    "--extractor-args",
                                    "youtube:player_client=android_vr,android,ios,web",
                                )
                            }
                        }
                        val response = YoutubeDL.getInstance().execute(request, null, null)
                        val jsonOut = response.out?.trim() ?: ""
                        if (jsonOut.isEmpty()) {
                            mainHandler.post {
                                result.error("EMPTY_INFO", "yt-dlp returned empty metadata", null)
                            }
                        } else {
                            mainHandler.post { result.success(jsonOut) }
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("INFO_FAILED", cleanError(e), null)
                        }
                    }
                }
            }

            "startDownload" -> {
                val jobId = call.argument<String>("jobId")
                val url = call.argument<String>("url")?.trim()
                val tempDir = call.argument<String>("tempDir")?.trim()
                val mode = call.argument<String>("mode") ?: "video"
                val format = (call.argument<String>("format") ?: "mp4").lowercase()
                val targetHeight = call.argument<Int>("targetHeight")
                val targetBitrateKbps = call.argument<Int>("targetBitrateKbps")

                if (jobId.isNullOrEmpty() || url.isNullOrEmpty() || tempDir.isNullOrEmpty()) {
                    result.error("INVALID_ARGS", "jobId, url, and tempDir are required", null)
                    return
                }

                executor.execute {
                    cancelledJobs.remove(jobId)
                    var currentProcessId = "${jobId}_${System.nanoTime()}"
                    activeProcesses.remove(jobId)?.let { oldPid ->
                        try {
                            YoutubeDL.getInstance().destroyProcessById(oldPid)
                        } catch (_: Exception) {}
                    }
                    activeProcesses[jobId] = currentProcessId
                    try {
                        ensureInitialized()
                        val outDir = File(tempDir)
                        if (!outDir.exists()) outDir.mkdirs()

                        val isYouTube = isYouTubeUrl(url)
                        val progressCallback: (Float, Long, String) -> Unit =
                            { progress, etaInSeconds, line ->
                                sendEvent(
                                    mapOf(
                                        "jobId" to jobId,
                                        "status" to "progress",
                                        "progress" to progress.toDouble(),
                                        "eta" to etaInSeconds,
                                        "line" to line,
                                    ),
                                )
                            }

                        try {
                            val request = buildDownloadRequest(
                                url = url,
                                outDir = outDir,
                                mode = mode,
                                format = format,
                                targetHeight = targetHeight,
                                targetBitrateKbps = targetBitrateKbps,
                                useYouTubeFastClient = isYouTube,
                            )
                            YoutubeDL.getInstance().execute(request, currentProcessId, progressCallback)
                        } catch (firstErr: Exception) {
                            val rawErr = "${firstErr.message ?: ""} $firstErr"
                            val is403 = rawErr.contains("403") ||
                                rawErr.contains("Forbidden", ignoreCase = true)
                            if (isYouTube && is403 && !cancelledJobs.contains(jobId)) {
                                Log.w("YtDlpBridge", "YouTube fast client returned 403; retrying with default client.")
                                currentProcessId = "${jobId}_${System.nanoTime()}"
                                activeProcesses[jobId] = currentProcessId
                                val fallbackRequest = buildDownloadRequest(
                                    url = url,
                                    outDir = outDir,
                                    mode = mode,
                                    format = format,
                                    targetHeight = targetHeight,
                                    targetBitrateKbps = targetBitrateKbps,
                                    useYouTubeFastClient = false,
                                )
                                YoutubeDL.getInstance().execute(
                                    fallbackRequest,
                                    currentProcessId,
                                    progressCallback,
                                )
                            } else {
                                throw firstErr
                            }
                        }

                        var outputFile = findOutputFile(outDir)
                        if (outputFile == null || !outputFile.exists()) {
                            val msg = "Download finished but output file was not found."
                            sendEvent(
                                mapOf(
                                    "jobId" to jobId,
                                    "status" to "error",
                                    "error" to msg,
                                ),
                            )
                            mainHandler.post { result.error("NO_OUTPUT", msg, null) }
                        } else {
                            if (mode == "audio" && format != "wav") {
                                outputFile = tryEmbedCoverArt(
                                    sourceUrl = url,
                                    audioFile = outputFile,
                                    format = format,
                                    workDir = outDir,
                                )
                            }
                            sendEvent(
                                mapOf(
                                    "jobId" to jobId,
                                    "status" to "completed",
                                    "progress" to 100.0,
                                    "outputPath" to outputFile.absolutePath,
                                ),
                            )
                            mainHandler.post { result.success(outputFile.absolutePath) }
                        }
                    } catch (e: Exception) {
                        val msg = cleanError(e)
                        sendEvent(
                            mapOf(
                                "jobId" to jobId,
                                "status" to "error",
                                "error" to msg,
                            ),
                        )
                        mainHandler.post { result.error("DOWNLOAD_FAILED", msg, null) }
                    } finally {
                        activeProcesses.remove(jobId, currentProcessId)
                        cancelledJobs.remove(jobId)
                    }
                }
            }

            "cancel" -> {
                val jobId = call.argument<String>("jobId")
                if (jobId.isNullOrEmpty()) {
                    result.success(false)
                    return
                }
                cancelledJobs.add(jobId)
                executor.execute {
                    try {
                        val targetPid = activeProcesses.remove(jobId) ?: jobId
                        val killed = YoutubeDL.getInstance().destroyProcessById(targetPid)
                        mainHandler.post { result.success(killed) }
                    } catch (_: Exception) {
                        mainHandler.post { result.success(false) }
                    }
                }
            }

            "updateEngine" -> {
                executor.execute {
                    try {
                        ensureInitialized()
                        val status = YoutubeDL.getInstance().updateYoutubeDL(
                            context.applicationContext,
                            YoutubeDL.UpdateChannel.STABLE,
                        )
                        mainHandler.post { result.success(status?.name ?: "DONE") }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("UPDATE_FAILED", cleanError(e), null)
                        }
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun tryEmbedCoverArt(
        sourceUrl: String,
        audioFile: File,
        format: String,
        workDir: File,
    ): File {
        val videoId = extractYouTubeId(sourceUrl) ?: return audioFile
        val coverFile = File(workDir, "cover_${System.nanoTime()}.jpg")
        val tempOut = File(workDir, "tagged_${audioFile.name}")
        try {
            val thumbUrl = "https://i.ytimg.com/vi/$videoId/hqdefault.jpg"
            val conn = (URL(thumbUrl).openConnection() as HttpURLConnection).apply {
                connectTimeout = 5000
                readTimeout = 5000
                instanceFollowRedirects = true
            }
            val code = conn.responseCode
            if (code != HttpURLConnection.HTTP_OK) {
                Log.e("StreamVaultCover", "Thumbnail HTTP $code for $thumbUrl")
                conn.disconnect()
                return audioFile
            }
            conn.inputStream.use { input ->
                coverFile.outputStream().use { out -> input.copyTo(out) }
            }
            conn.disconnect()
            if (!coverFile.exists() || coverFile.length() <= 2000) {
                Log.e("StreamVaultCover", "Downloaded cover too small (${coverFile.length()} bytes)")
                return audioFile
            }

            val ffmpegBin = findFfmpegBinary()
            if (ffmpegBin == null) {
                Log.e("StreamVaultCover", "Bundled ffmpeg binary not found; skipping cover art.")
                return audioFile
            }

            val inputLength = audioFile.length()
            val inPath = audioFile.absolutePath
            val covPath = coverFile.absolutePath
            val outPath = tempOut.absolutePath
            val fmtLower = format.lowercase()

            val args = when (fmtLower) {
                "mp3" -> listOf(
                    ffmpegBin.absolutePath,
                    "-y",
                    "-i", inPath,
                    "-i", covPath,
                    "-map", "0:a",
                    "-map", "1:0",
                    "-c:a", "copy",
                    "-c:v", "mjpeg",
                    "-q:v", "2",
                    "-id3v2_version", "3",
                    "-metadata:s:v", "title=Album cover",
                    "-metadata:s:v", "comment=Cover (front)",
                    outPath,
                )
                "m4a", "aac" -> listOf(
                    ffmpegBin.absolutePath,
                    "-y",
                    "-i", inPath,
                    "-i", covPath,
                    "-map", "0:a",
                    "-map", "1:0",
                    "-c:a", "copy",
                    "-c:v", "mjpeg",
                    "-disposition:v:0", "attached_pic",
                    outPath,
                )
                else -> return audioFile
            }

            val pb = ProcessBuilder(args).redirectErrorStream(true)
            val appCtx = context.applicationContext
            val libDir = File(appCtx.noBackupFilesDir, "youtubedl-android/packages/ffmpeg/usr/lib")
            val nativeDir = appCtx.applicationInfo.nativeLibraryDir
            pb.environment()["LD_LIBRARY_PATH"] = "${libDir.absolutePath}:$nativeDir"

            val process = pb.start()
            val ffmpegLog = process.inputStream.bufferedReader().readText()
            val exitCode = process.waitFor()
            if (exitCode == 0 && tempOut.exists() && tempOut.length() > inputLength) {
                if (audioFile.delete() && tempOut.renameTo(audioFile)) {
                    return audioFile
                }
                return tempOut
            } else {
                Log.e(
                    "StreamVaultCover",
                    "Cover art ffmpeg failed (exit=$exitCode, outLen=${tempOut.length()}, inLen=$inputLength): ${ffmpegLog.takeLast(300)}",
                )
                if (tempOut.exists()) tempOut.delete()
            }
        } catch (e: Exception) {
            Log.e("StreamVaultCover", "Cover art embedding error: ${e.message}", e)
            if (tempOut.exists()) tempOut.delete()
        } finally {
            if (coverFile.exists()) coverFile.delete()
        }
        return audioFile
    }

    private fun findFfmpegBinary(): File? {
        val appCtx = context.applicationContext
        val candidates = listOf(
            File(appCtx.noBackupFilesDir, "youtubedl-android/packages/ffmpeg/usr/bin/ffmpeg"),
            File(appCtx.applicationInfo.nativeLibraryDir, "libffmpeg.so"),
        )
        return candidates.firstOrNull { it.exists() && it.canExecute() }
            ?: candidates.firstOrNull { it.exists() }
    }

    private fun buildDownloadRequest(
        url: String,
        outDir: File,
        mode: String,
        format: String,
        targetHeight: Int?,
        targetBitrateKbps: Int?,
        useYouTubeFastClient: Boolean,
    ): YoutubeDLRequest {
        return YoutubeDLRequest(url).apply {
            addOption("-o", "${outDir.absolutePath}/%(title).80s.%(ext)s")
            addOption("--no-mtime")
            addOption("--no-playlist")
            addOption("--no-warnings")
            addOption("--no-check-certificates")
            addOption("--socket-timeout", "15")
            addOption("--newline")
            addOption("--concurrent-fragments", "4")
            addOption("--retries", "3")
            if (useYouTubeFastClient) {
                addOption(
                    "--extractor-args",
                    "youtube:player_client=android_vr,android,ios,web",
                )
            }

            if (mode == "audio") {
                val audioFmt = when (format) {
                    "ogg" -> "vorbis"
                    "mp3", "m4a", "aac", "opus", "wav" -> format
                    else -> "m4a"
                }
                addOption("-f", "bestaudio/best")
                addOption("-x")
                addOption("--audio-format", audioFmt)
                if (targetBitrateKbps != null && targetBitrateKbps > 0 && audioFmt != "wav") {
                    addOption("--audio-quality", "${targetBitrateKbps}K")
                }
                addOption("--embed-metadata")
                addOption("--parse-metadata", "%(track,title)s:%(meta_title)s")
                addOption("--parse-metadata", "%(artist,uploader)s:%(meta_artist)s")
                addOption("--parse-metadata", "%(album,artist,uploader)s:%(meta_album)s")
                addOption("--postprocessor-args", "ffmpeg:-id3v2_version 3")
            } else {
                val h = targetHeight ?: 1080
                addOption(
                    "-f",
                    "bestvideo[height<=$h]+bestaudio/best[height<=$h]/best",
                )
                val mergeFmt = when (format) {
                    "mkv", "webm", "mp4" -> format
                    else -> "mp4"
                }
                addOption("--merge-output-format", mergeFmt)
            }
        }
    }

    private fun isYouTubeUrl(rawUrl: String): Boolean {
        val lower = rawUrl.lowercase()
        return lower.contains("youtube.com/") ||
            lower.contains("youtu.be/") ||
            lower.contains("youtube-nocookie.com/")
    }

    private fun extractYouTubeId(rawUrl: String): String? {
        val regex = Regex("""(?:v=|youtu\.be/|youtube\.com/shorts/|youtube\.com/live/)([A-Za-z0-9_-]{6,})""")
        return regex.find(rawUrl)?.groupValues?.getOrNull(1)
    }

    private fun sendEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    private fun findOutputFile(dir: File): File? {
        val files = dir.listFiles()?.filter { f ->
            f.isFile &&
                !f.name.endsWith(".part", ignoreCase = true) &&
                !f.name.endsWith(".ytdl", ignoreCase = true) &&
                !f.name.endsWith(".tmp", ignoreCase = true)
        } ?: return null

        return files.maxByOrNull { it.length() }
    }

    private fun cleanError(e: Exception): String {
        val raw = (e.message ?: e.toString()).trim()
        val lines = raw.lines()
            .map { it.trim() }
            .filter { it.isNotEmpty() && !it.startsWith("WARNING:") }
        val errLine = lines.lastOrNull { it.startsWith("ERROR:") } ?: lines.lastOrNull()
        return (errLine ?: "Download engine error.")
            .removePrefix("ERROR:")
            .trim()
    }
}
