import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/download_job.dart';
import '../models/quality_option.dart';
import '../utils/formatters.dart';
import 'extractor_service.dart';
import 'ffmpeg_service.dart';
import 'foreground_notification_service.dart';
import 'storage_service.dart';
import 'ytdlp_service.dart';

typedef JobUpdateCallback = void Function(DownloadJob job);

class _ActiveHandle {
  CancelToken? cancelToken;
  int? ffmpegSessionId;
  bool cancelled = false;
  bool useYtDlp = false;
}

/// Manages concurrent downloads (up to 2 workers), `youtubedl-android` (`yt-dlp`
/// + FFmpeg) execution, direct Dio streaming, HLS remuxing, strict file
/// validation, and temp cleanup.
class DownloadService {
  DownloadService({
    required this.extractorService,
    required this.ffmpegService,
    required this.storageService,
    YtDlpService? ytDlpService,
    ForegroundNotificationService? foregroundService,
    Dio? dio,
  })  : _ytDlpService = ytDlpService ?? YtDlpService(),
        _foregroundService =
            foregroundService ?? ForegroundNotificationService(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 60),
                receiveTimeout: const Duration(seconds: 120),
                sendTimeout: const Duration(seconds: 60),
                followRedirects: true,
                maxRedirects: 10,
                headers: const {
                  'User-Agent': ExtractorService.defaultMobileUserAgent,
                },
              ),
            );

  final ExtractorService extractorService;
  final FfmpegService ffmpegService;
  final StorageService storageService;
  final YtDlpService _ytDlpService;
  final ForegroundNotificationService _foregroundService;
  final Dio _dio;

  final Map<String, _ActiveHandle> _handles = {};
  final Set<String> _activeJobIds = {};

  static const int _minValidBytes = 10 * 1024; // 10 KB

  Future<void> runJob({
    required DownloadJob job,
    required JobUpdateCallback onUpdate,
  }) async {
    final handle = _ActiveHandle()..cancelToken = CancelToken();
    _handles[job.id] = handle;
    _activeJobIds.add(job.id);

    var lastNotifMs = 0;
    var finalSuccess = false;
    var wasCancelled = false;

    void emitUpdate(DownloadJob updated) {
      onUpdate(updated);
      if (updated.status == DownloadStatus.downloading ||
          updated.status == DownloadStatus.processing) {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastNotifMs >= 500) {
          lastNotifMs = nowMs;
          final pct = (updated.progress * 100).round().clamp(0, 100);
          final subtext = updated.downloadedBytes > 0
              ? Formatters.bytes(updated.downloadedBytes)
              : (updated.statusNote ?? '');
          unawaited(
            _foregroundService.updateProgress(
              title: updated.title,
              progress: pct,
              subtext: subtext,
              activeCount: _activeJobIds.length,
            ),
          );
        }
      }
    }

    unawaited(
      _foregroundService.startForeground(
        title: job.title,
        progress: 0,
        subtext: 'Starting...',
        activeCount: _activeJobIds.length,
      ),
    );

    var current = job.copyWith(
      status: DownloadStatus.downloading,
      progress: 0.0,
      downloadedBytes: 0,
      speedBytesPerSec: 0,
      clearEta: true,
      clearError: true,
      statusNote: 'Starting...',
    );
    emitUpdate(current);

    final tempDir = await storageService.createJobTempDir(job.id);

    try {
      final safeTitle = Formatters.sanitizeFileName(job.title);
      final ext = job.format.toLowerCase();
      var finalFileName = '$safeTitle.$ext';
      final outputPath = p.join(tempDir.path, finalFileName);
      final expectedDuration = job.durationSeconds != null
          ? Duration(seconds: job.durationSeconds!)
          : null;

      String actualOutputPath = outputPath;

      final isHls = job.source == MediaSourceType.hls ||
          (job.streamUrl?.toLowerCase().contains('.m3u8') ?? false);
      final isDirectStream = job.streamUrl != null &&
          job.streamUrl!.isNotEmpty &&
          !isHls;

      if (job.source == MediaSourceType.youtube) {
        handle.useYtDlp = true;
        final result = await _runYtDlpJob(
          job: current,
          tempDir: tempDir,
          handle: handle,
          onUpdate: (updated) {
            current = updated;
            emitUpdate(current);
          },
        );
        actualOutputPath = result;
        final actualExt =
            p.extension(actualOutputPath).replaceFirst('.', '').toLowerCase();
        if (actualExt.isNotEmpty) {
          finalFileName = '$safeTitle.$actualExt';
        }
      } else if (isHls) {
        final hlsUrl = job.streamUrl ?? job.url;
        current = await _handleHlsDownload(
          hlsUrl: hlsUrl,
          tempDir: tempDir,
          outputPath: outputPath,
          job: current,
          expectedDuration: expectedDuration,
          handle: handle,
          onUpdate: (updated) {
            current = updated;
            emitUpdate(current);
          },
        );
      } else if (isDirectStream) {
        final directUrl = job.streamUrl!;
        final sourceExt = _guessExt(directUrl, fallback: 'mp4');
        final rawPath = p.join(tempDir.path, 'source.$sourceExt');
        final directHeaders = job.httpHeaders ??
            <String, String>{
              'User-Agent': ExtractorService.defaultMobileUserAgent,
              'Referer': job.url,
            };

        await _preflightCheck(
          directUrl,
          headers: directHeaders,
          minBytes: _minValidBytes,
        );

        final responseContentType = await _downloadFileWithProgress(
          url: directUrl,
          savePath: rawPath,
          headers: directHeaders,
          handle: handle,
          progressStart: 0.0,
          progressWeight: job.mode == MediaMode.audio ||
                  sourceExt.toUpperCase() != job.format.toUpperCase()
              ? 0.78
              : 0.96,
          job: current,
          onUpdate: (updated) {
            current = updated;
            onUpdate(current);
          },
        );

        if (handle.cancelled) throw _CancelledException();
        await _validateDownloadedMediaFile(
          rawPath,
          contentType: responseContentType,
          minBytes: _minValidBytes,
        );

        if (job.mode == MediaMode.audio) {
          current = current.copyWith(
            status: DownloadStatus.processing,
            statusNote: 'Converting to ${job.format}...',
            speedBytesPerSec: 0,
            clearEta: true,
          );
          onUpdate(current);

          final res = await ffmpegService.convertAudio(
            inputPath: rawPath,
            outputPath: outputPath,
            container: job.format,
            targetBitrateKbps: job.targetBitrateKbps,
            expectedDuration: expectedDuration,
            onSessionStarted: (id) => handle.ffmpegSessionId = id,
            onProgress: (ratio) {
              current = current.copyWith(progress: 0.78 + ratio * 0.20);
              onUpdate(current);
            },
          );
          if (res.cancelled || handle.cancelled) throw _CancelledException();
          if (!res.success) {
            throw Exception(res.errorMessage ?? 'Audio conversion failed.');
          }
        } else if (sourceExt.toUpperCase() != job.format.toUpperCase()) {
          current = current.copyWith(
            status: DownloadStatus.processing,
            statusNote: 'Finishing ${job.format}...',
            speedBytesPerSec: 0,
            clearEta: true,
          );
          onUpdate(current);

          final res = await ffmpegService.remuxVideo(
            inputPath: rawPath,
            outputPath: outputPath,
            container: job.format,
            expectedDuration: expectedDuration,
            onSessionStarted: (id) => handle.ffmpegSessionId = id,
            onProgress: (ratio) {
              current = current.copyWith(progress: 0.78 + ratio * 0.20);
              onUpdate(current);
            },
          );
          if (res.cancelled || handle.cancelled) throw _CancelledException();
          if (!res.success) {
            throw Exception(res.errorMessage ?? 'Container remux failed.');
          }
        } else {
          await File(rawPath).copy(outputPath);
        }
      } else {
        // yt-dlp on-device engine (YouTube, TikTok, Instagram, Facebook, Vimeo, X, etc.)
        handle.useYtDlp = true;
        final result = await _runYtDlpJob(
          job: current,
          tempDir: tempDir,
          handle: handle,
          onUpdate: (updated) {
            current = updated;
            emitUpdate(current);
          },
        );
        actualOutputPath = result;
        final actualExt =
            p.extension(actualOutputPath).replaceFirst('.', '').toLowerCase();
        if (actualExt.isNotEmpty) {
          finalFileName = '$safeTitle.$actualExt';
        }
      }

      if (handle.cancelled) throw _CancelledException();

      await _validateDownloadedMediaFile(
        actualOutputPath,
        minBytes: _minValidBytes,
      );

      // Measure size BEFORE saving — media_store_plus deletes the temp file
      // on Android once copied into MediaStore.
      final finalSize = await File(actualOutputPath).length();

      current = current.copyWith(
        status: DownloadStatus.processing,
        statusNote: 'Saving to Downloads/StreamVault...',
        progress: 0.98,
        speedBytesPerSec: 0,
        clearEta: true,
      );
      emitUpdate(current);

      final savedPath = await storageService.saveToPublicDownloads(
        tempFilePath: actualOutputPath,
        desiredFileName: finalFileName,
      );

      finalSuccess = true;
      current = current.copyWith(
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: finalSize,
        totalBytes: current.totalBytes > 0 ? current.totalBytes : finalSize,
        speedBytesPerSec: 0,
        clearEta: true,
        clearError: true,
        clearStatusNote: true,
        savedPath: savedPath,
      );
      onUpdate(current);
    } on _CancelledException {
      wasCancelled = true;
      onUpdate(
        current.copyWith(
          status: DownloadStatus.cancelled,
          speedBytesPerSec: 0,
          clearEta: true,
          statusNote: 'Cancelled',
        ),
      );
    } on ExtractorException catch (e) {
      onUpdate(
        current.copyWith(
          status: DownloadStatus.failed,
          speedBytesPerSec: 0,
          clearEta: true,
          error: e.message,
          hlsDebugLog: e.debugLog ?? current.hlsDebugLog,
          clearStatusNote: true,
        ),
      );
    } on PlatformException catch (e) {
      if (handle.cancelled) {
        wasCancelled = true;
        onUpdate(
          current.copyWith(
            status: DownloadStatus.cancelled,
            speedBytesPerSec: 0,
            clearEta: true,
            statusNote: 'Cancelled',
          ),
        );
      } else {
        onUpdate(
          current.copyWith(
            status: DownloadStatus.failed,
            speedBytesPerSec: 0,
            clearEta: true,
            error: e.message ?? 'Download engine failed.',
            clearStatusNote: true,
          ),
        );
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || handle.cancelled) {
        wasCancelled = true;
        onUpdate(
          current.copyWith(
            status: DownloadStatus.cancelled,
            speedBytesPerSec: 0,
            clearEta: true,
            statusNote: 'Cancelled',
          ),
        );
      } else {
        onUpdate(
          current.copyWith(
            status: DownloadStatus.failed,
            speedBytesPerSec: 0,
            clearEta: true,
            error: _friendlyDioMessage(e),
            clearStatusNote: true,
          ),
        );
      }
    } catch (e) {
      onUpdate(
        current.copyWith(
          status: DownloadStatus.failed,
          speedBytesPerSec: 0,
          clearEta: true,
          error: e.toString().replaceFirst('Exception: ', ''),
          clearStatusNote: true,
        ),
      );
    } finally {
      _handles.remove(job.id);
      _activeJobIds.remove(job.id);
      if (wasCancelled) {
        if (_activeJobIds.isEmpty) {
          await _foregroundService.stop();
        }
      } else {
        await _foregroundService.complete(
          title: job.title,
          success: finalSuccess,
          activeCount: _activeJobIds.length,
        );
      }
      await storageService.cleanupJobTemp(job.id);
    }
  }

  Future<String> _runYtDlpJob({
    required DownloadJob job,
    required Directory tempDir,
    required _ActiveHandle handle,
    required JobUpdateCallback onUpdate,
  }) async {
    var current = job.copyWith(statusNote: 'Preparing download...');
    onUpdate(current);

    var pass = 1;
    var lastRawPct = 0.0;
    var maxOverall = 0.0;
    var lastUiUpdateMs = 0;

    final sub = _ytDlpService.events
        .where((e) => e.jobId == job.id)
        .listen((event) {
      if (handle.cancelled) return;
      if (event.status == 'progress') {
        final rawPct = event.progress.clamp(0.0, 100.0);
        final line = event.line ?? '';
        final parsed = _parseYtDlpLine(line);
        final isPostProcessing = line.contains('[Merger]') ||
            line.contains('[ExtractAudio]') ||
            line.contains('[Metadata]') ||
            line.contains('[EmbedThumbnail]');

        if (pass == 1 &&
            !isPostProcessing &&
            ((lastRawPct >= 75.0 && rawPct <= 25.0) ||
                (lastRawPct >= 50.0 &&
                    line.contains('[download] Destination:')))) {
          pass = 2;
        }
        if (rawPct > 0) {
          lastRawPct = rawPct;
        }

        double overall;
        if (isPostProcessing) {
          overall = maxOverall < 0.96 ? 0.96 : maxOverall;
        } else if (pass == 1) {
          overall = (rawPct / 100.0) * 0.78;
        } else {
          overall = 0.78 + (rawPct / 100.0) * 0.17;
        }

        if (overall < maxOverall) {
          overall = maxOverall;
        } else {
          maxOverall = overall.clamp(0.0, 0.99);
        }

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final statusChanged = isPostProcessing &&
            current.status != DownloadStatus.processing;
        if (!statusChanged && nowMs - lastUiUpdateMs < 150 && rawPct < 99.0) {
          return;
        }
        lastUiUpdateMs = nowMs;

        final displayPct = (maxOverall * 100).round().clamp(0, 99);
        current = current.copyWith(
          status: isPostProcessing
              ? DownloadStatus.processing
              : DownloadStatus.downloading,
          progress: maxOverall,
          etaSeconds: isPostProcessing ? null : event.etaSeconds,
          clearEta: isPostProcessing,
          speedBytesPerSec: isPostProcessing
              ? 0
              : (parsed.speedBytesPerSec ?? current.speedBytesPerSec),
          totalBytes: parsed.totalBytes ?? current.totalBytes,
          downloadedBytes: parsed.totalBytes != null
              ? (parsed.totalBytes! * (rawPct / 100.0)).round()
              : current.downloadedBytes,
          statusNote: isPostProcessing
              ? 'Finishing & saving...'
              : (displayPct < 1
                  ? 'Preparing download...'
                  : 'Downloading ($displayPct%)...'),
        );
        onUpdate(current);
      }
    });

    try {
      final outPath = await _ytDlpService.startDownload(
        jobId: job.id,
        url: job.url,
        tempDir: tempDir.path,
        mode: job.mode == MediaMode.audio ? 'audio' : 'video',
        format: job.format,
        targetHeight: job.targetHeight,
        targetBitrateKbps: job.targetBitrateKbps,
      );
      if (handle.cancelled) throw _CancelledException();
      return outPath;
    } finally {
      await sub.cancel();
    }
  }

  ({int? totalBytes, double? speedBytesPerSec}) _parseYtDlpLine(String line) {
    int? totalBytes;
    double? speedBps;

    final sizeMatch = RegExp(
      r'of\s+~?([\d.]+)\s*(KiB|MiB|GiB|KB|MB|GB)',
      caseSensitive: false,
    ).firstMatch(line);
    if (sizeMatch != null) {
      totalBytes = _toBytes(
        double.tryParse(sizeMatch.group(1)!) ?? 0,
        sizeMatch.group(2)!,
      );
    }

    final speedMatch = RegExp(
      r'at\s+([\d.]+)\s*(KiB|MiB|GiB|KB|MB|GB)/s',
      caseSensitive: false,
    ).firstMatch(line);
    if (speedMatch != null) {
      speedBps = _toBytes(
        double.tryParse(speedMatch.group(1)!) ?? 0,
        speedMatch.group(2)!,
      ).toDouble();
    }

    return (totalBytes: totalBytes, speedBytesPerSec: speedBps);
  }

  Future<DownloadJob> _handleHlsDownload({
    required String hlsUrl,
    required Directory tempDir,
    required String outputPath,
    required DownloadJob job,
    required Duration? expectedDuration,
    required _ActiveHandle handle,
    required JobUpdateCallback onUpdate,
  }) async {
    var current = job.copyWith(
      status: DownloadStatus.downloading,
      statusNote: 'Resolving HLS playlist...',
    );
    onUpdate(current);

    final headers = job.httpHeaders ??
        const <String, String>{
          'User-Agent': ExtractorService.defaultMobileUserAgent,
        };

    var playlistUri = Uri.parse(hlsUrl);
    final masterUrl = hlsUrl;
    String? variantUrl;
    var playlistText = '';

    var resolvedDuration = expectedDuration;
    try {
      playlistText = await _fetchText(playlistUri.toString(), headers);
      // If master playlist, pick the highest-resolution / highest-bandwidth variant.
      if (playlistText.contains('#EXT-X-STREAM-INF')) {
        final lines = const LineSplitter().convert(playlistText);
        String? bestVariant;
        var bestScore = -1;
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i].trim();
          if (line.startsWith('#EXT-X-STREAM-INF')) {
            final resMatch = RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(line);
            final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
            final height = int.tryParse(resMatch?.group(1) ?? '') ?? 0;
            final bw = int.tryParse(bwMatch?.group(1) ?? '') ?? 0;
            final score = height > 0 ? height * 1000000 + bw : bw;
            final nextLine = i + 1 < lines.length ? lines[i + 1].trim() : '';
            if (nextLine.isNotEmpty &&
                !nextLine.startsWith('#') &&
                score >= bestScore) {
              bestScore = score;
              bestVariant = playlistUri.resolve(nextLine).toString();
            }
          }
        }
        if (bestVariant != null) {
          variantUrl = bestVariant;
          playlistUri = Uri.parse(bestVariant);
          playlistText = await _fetchText(playlistUri.toString(), headers);
        }
      }
      if (resolvedDuration == null && playlistText.contains('#EXTINF:')) {
        var totalSec = 0.0;
        for (final m in RegExp(r'#EXTINF:([\d.]+)').allMatches(playlistText)) {
          totalSec += double.tryParse(m.group(1)!) ?? 0.0;
        }
        if (totalSec > 0) {
          resolvedDuration = Duration(seconds: totalSec.round());
        }
      }
    } catch (_) {
      // Proceed with original hlsUrl if master fetch fails.
    }

    final hasExtXKey = playlistText.contains('#EXT-X-KEY:') &&
        !playlistText.contains('#EXT-X-KEY:METHOD=NONE');
    final mapMatch =
        RegExp(r'#EXT-X-MAP:[^\r\n]*URI="([^"]+)"').firstMatch(playlistText);
    final initMapUrl = mapMatch != null
        ? playlistUri.resolve(mapMatch.group(1)!).toString()
        : null;
    final hasExtXMap = initMapUrl != null;

    final buf = StringBuffer()..writeln('Master/Input: $masterUrl');
    if (variantUrl != null && variantUrl != masterUrl) {
      buf.writeln('Variant: $variantUrl');
    }
    buf.writeln('Flags: #EXT-X-KEY=$hasExtXKey, #EXT-X-MAP=$hasExtXMap');
    var hlsDebug = buf.toString().trim();
    debugPrint('[StreamVault HLS]\n$hlsDebug');

    current = current.copyWith(
      hlsDebugLog: hlsDebug,
      statusNote: 'Parsing HLS segments...',
    );
    onUpdate(current);

    if (hasExtXKey) {
      throw ExtractorException(
        'Encrypted HLS (#EXT-X-KEY) is not supported without a key server.',
        debugLog: hlsDebug,
      );
    }

    final segmentUrls = <String>[
      if (initMapUrl != null) initMapUrl,
    ];
    for (final rawLine in const LineSplitter().convert(playlistText)) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      segmentUrls.add(playlistUri.resolve(line).toString());
    }

    if (segmentUrls.isEmpty) {
      throw ExtractorException(
        'HLS playlist contained no media segments.',
        debugLog: hlsDebug,
      );
    }

    final localCombinedName =
        hasExtXMap ? 'hls_combined.mp4' : 'hls_combined.ts';
    final localCombinedPath = p.join(tempDir.path, localCombinedName);
    final combinedSink = File(localCombinedPath).openWrite();
    final stopwatch = Stopwatch()..start();
    var totalDownloaded = 0;

    try {
      for (var i = 0; i < segmentUrls.length; i++) {
        if (handle.cancelled) throw _CancelledException();

        Response<List<int>>? segRes;
        Object? lastErr;
        for (var attempt = 0; attempt < 2; attempt++) {
          try {
            segRes = await _dio.get<List<int>>(
              segmentUrls[i],
              cancelToken: handle.cancelToken,
              options: Options(
                headers: headers,
                responseType: ResponseType.bytes,
                validateStatus: (code) => code != null && code < 500,
              ),
            );
            break;
          } on DioException catch (e) {
            if (CancelToken.isCancel(e) || handle.cancelled) rethrow;
            lastErr = e;
          }
        }
        if (segRes == null) {
          throw ExtractorException(
            'HLS segment ${i + 1} download failed: $lastErr',
            debugLog: hlsDebug,
          );
        }

        final statusCode = segRes.statusCode ?? 0;
        final ct = (segRes.headers.value('content-type') ?? '')
            .split(';')
            .first
            .trim()
            .toLowerCase();
        final bytes = segRes.data;

        if (i == 0) {
          final hex16 = (bytes != null && bytes.isNotEmpty)
              ? bytes
                  .take(16)
                  .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
                  .join(' ')
              : 'empty';
          hlsDebug = '$hlsDebug\nSeg1: HTTP $statusCode'
              '${ct.isNotEmpty ? ' ($ct)' : ''} | hex[0..15]: $hex16';
          debugPrint('[StreamVault HLS]\n$hlsDebug');
          current = current.copyWith(hlsDebugLog: hlsDebug);
          onUpdate(current);
        }

        if (statusCode >= 400) {
          throw ExtractorException(
            'HLS segment ${i + 1} failed with HTTP $statusCode.',
            debugLog: hlsDebug,
          );
        }

        if (ct.contains('text/html') ||
            ct.contains('application/json') ||
            ct.contains('text/plain')) {
          throw ExtractorException(
            'HLS segment ${i + 1} returned "$ct" instead of media data.',
            debugLog: hlsDebug,
          );
        }

        if (bytes == null || bytes.isEmpty) {
          throw ExtractorException(
            'HLS segment ${i + 1} returned 0 bytes.',
            debugLog: hlsDebug,
          );
        }

        combinedSink.add(bytes);
        totalDownloaded += bytes.length;

        final elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
        final speed = elapsedSec > 0.2 ? totalDownloaded / elapsedSec : 0.0;
        final ratio = ((i + 1) / segmentUrls.length) * 0.85;
        current = current.copyWith(
          progress: ratio.clamp(0.0, 0.85),
          downloadedBytes: totalDownloaded,
          speedBytesPerSec: speed,
          statusNote: 'Segment ${i + 1}/${segmentUrls.length}...',
        );
        onUpdate(current);
      }
      await combinedSink.flush();
    } finally {
      await combinedSink.close();
    }

    if (handle.cancelled) throw _CancelledException();

    if (totalDownloaded < _minValidBytes) {
      throw ExtractorException(
        'Combined HLS file is too small ($totalDownloaded bytes).',
        debugLog: hlsDebug,
      );
    }

    current = current.copyWith(
      status: DownloadStatus.processing,
      statusNote: 'Remuxing local stream into ${current.format}...',
      progress: 0.87,
      speedBytesPerSec: 0,
      clearEta: true,
    );
    onUpdate(current);

    // Run FFmpeg strictly on the local temp file (no remote HTTPS URLs).
    final res = current.mode == MediaMode.audio
        ? await ffmpegService.convertAudio(
            inputPath: localCombinedPath,
            outputPath: outputPath,
            container: current.format,
            targetBitrateKbps: current.targetBitrateKbps,
            expectedDuration: resolvedDuration,
            onSessionStarted: (id) => handle.ffmpegSessionId = id,
            onProgress: (ratio) {
              current = current.copyWith(progress: 0.87 + ratio * 0.11);
              onUpdate(current);
            },
          )
        : await ffmpegService.remuxVideo(
            inputPath: localCombinedPath,
            outputPath: outputPath,
            container: current.format,
            expectedDuration: resolvedDuration,
            onSessionStarted: (id) => handle.ffmpegSessionId = id,
            onProgress: (ratio) {
              current = current.copyWith(progress: 0.87 + ratio * 0.11);
              onUpdate(current);
            },
          );

    if (res.cancelled || handle.cancelled) throw _CancelledException();
    if (!res.success) {
      throw ExtractorException(
        res.errorMessage ?? 'FFmpeg local remux failed.',
        debugLog: hlsDebug,
      );
    }

    return current;
  }

  Future<String> _fetchText(String url, Map<String, String> headers) async {
    final res = await _dio.get<String>(
      url,
      options: Options(
        headers: headers,
        responseType: ResponseType.plain,
      ),
    );
    return res.data ?? '';
  }

  int _toBytes(double value, String unit) {
    final u = unit.toLowerCase();
    if (u == 'kib' || u == 'kb') return (value * 1024).round();
    if (u == 'mib' || u == 'mb') return (value * 1024 * 1024).round();
    if (u == 'gib' || u == 'gb') return (value * 1024 * 1024 * 1024).round();
    return value.round();
  }

  Future<void> _preflightCheck(
    String url, {
    Map<String, String>? headers,
    int minBytes = _minValidBytes,
  }) async {
    if (url.toLowerCase().startsWith('blob:')) {
      throw const ExtractorException(
        'Captured a browser blob: URL that cannot be downloaded directly.',
      );
    }

    try {
      final res = await _dio.get<List<int>>(
        url,
        options: Options(
          headers: {
            ...?headers,
            'Range': 'bytes=0-1023',
          },
          responseType: ResponseType.bytes,
          validateStatus: (code) => code != null && code < 500,
        ),
      );

      final code = res.statusCode ?? 500;
      if (code == 403 || code == 401) {
        throw ExtractorException('Server rejected stream (HTTP $code).');
      }
      if (code >= 400 && code != 416) {
        throw ExtractorException('Stream returned HTTP $code.');
      }

      final ct = (res.headers.value('content-type') ?? '')
          .split(';')
          .first
          .trim()
          .toLowerCase();
      if (ct.contains('text/html') ||
          ct.contains('application/json') ||
          ct.contains('text/plain') ||
          ct.contains('xml')) {
        throw ExtractorException(
          'Pre-flight check rejected "$ct" response (not a valid media stream).',
        );
      }

      int? totalLen;
      final cr = res.headers.value('content-range');
      if (cr != null) {
        final m = RegExp(r'/(\d+)$').firstMatch(cr);
        if (m != null) totalLen = int.tryParse(m.group(1)!);
      }
      totalLen ??= int.tryParse(res.headers.value('content-length') ?? '');
      if (totalLen != null && totalLen < minBytes) {
        throw ExtractorException(
          'Stream is too small ($totalLen bytes) to be valid media.',
        );
      }

      final bytes = res.data;
      if (bytes != null && bytes.isNotEmpty) {
        final sample =
            utf8.decode(bytes.take(64).toList(), allowMalformed: true).trimLeft();
        final lower = sample.toLowerCase();
        if (lower.startsWith('<!doctype') ||
            lower.startsWith('<html') ||
            lower.startsWith('<?xml') ||
            sample.startsWith('{') ||
            sample.startsWith('[')) {
          throw const ExtractorException(
            'Pre-flight check detected HTML/XML/JSON instead of media bytes.',
          );
        }
      }
    } on ExtractorException {
      rethrow;
    } on DioException {
      // Let actual download attempt handle transient network errors or retries.
    }
  }

  Future<void> _validateDownloadedMediaFile(
    String filePath, {
    String? contentType,
    int minBytes = _minValidBytes,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw const ExtractorException('Downloaded file is missing.');
    }

    final mime = (contentType ?? '').split(';').first.trim().toLowerCase();
    if (mime.contains('text/html') ||
        mime.contains('application/json') ||
        mime.contains('text/plain')) {
      await file.delete();
      throw ExtractorException(
        'The server returned "$mime" instead of a media file. '
        'Download aborted to prevent a corrupted file.',
      );
    }

    final size = await file.length();
    if (size < minBytes) {
      await file.delete();
      throw ExtractorException(
        size == 0
            ? 'Downloaded file is empty (0 bytes).'
            : 'Downloaded file is too small ($size bytes) to be valid media.',
      );
    }

    final raf = await file.open();
    List<int> headerBytes;
    try {
      headerBytes = await raf.read(64);
    } finally {
      await raf.close();
    }

    final sample =
        utf8.decode(headerBytes, allowMalformed: true).trimLeft();
    final lower = sample.toLowerCase();
    final isHtmlOrJson = lower.startsWith('<!doctype') ||
        lower.startsWith('<html') ||
        lower.startsWith('<?xml') ||
        sample.startsWith('{') ||
        sample.startsWith('[');

    if (isHtmlOrJson) {
      await file.delete();
      throw const ExtractorException(
        'Downloaded data is an HTML/XML/JSON page rather than valid media. '
        'Download aborted.',
      );
    }
  }

  Future<String?> _downloadFileWithProgress({
    required String url,
    required String savePath,
    required _ActiveHandle handle,
    required double progressStart,
    required double progressWeight,
    required DownloadJob job,
    required JobUpdateCallback onUpdate,
    Map<String, String>? headers,
    int knownTotal = 0,
    int downloadedOffset = 0,
    int? displayTotalOverride,
  }) async {
    final stopwatch = Stopwatch()..start();
    var lastReportMs = 0;
    var lastBytes = 0;
    var smoothedSpeed = 0.0;

    final response = await _dio.download(
      url,
      savePath,
      options: headers != null ? Options(headers: headers) : null,
      cancelToken: handle.cancelToken,
      deleteOnError: true,
      onReceiveProgress: (received, total) {
        final effectiveTotal = total > 0 ? total : knownTotal;
        final elapsedMs = stopwatch.elapsedMilliseconds;
        if (elapsedMs - lastReportMs < 200 && received != effectiveTotal) {
          return;
        }

        final deltaMs = elapsedMs - lastReportMs;
        if (deltaMs > 0) {
          final instantSpeed = ((received - lastBytes) * 1000.0) / deltaMs;
          smoothedSpeed = smoothedSpeed == 0
              ? instantSpeed
              : (smoothedSpeed * 0.65) + (instantSpeed * 0.35);
        }
        lastReportMs = elapsedMs;
        lastBytes = received;

        final phaseRatio = effectiveTotal > 0
            ? (received / effectiveTotal).clamp(0.0, 1.0)
            : 0.0;
        final overallProgress =
            (progressStart + phaseRatio * progressWeight).clamp(0.0, 0.98);

        final displayTotal = displayTotalOverride ?? effectiveTotal;
        final displayDownloaded = downloadedOffset + received;
        final remainingBytes =
            displayTotal > displayDownloaded ? displayTotal - displayDownloaded : 0;
        final etaSec = smoothedSpeed > 1024
            ? (remainingBytes / smoothedSpeed).round()
            : null;

        onUpdate(
          job.copyWith(
            progress: overallProgress,
            downloadedBytes: displayDownloaded,
            totalBytes: displayTotal,
            speedBytesPerSec: smoothedSpeed,
            etaSeconds: etaSec,
          ),
        );
      },
    );

    return response.headers.value('content-type');
  }

  Future<void> cancelJob(String jobId) async {
    final handle = _handles[jobId];
    if (handle != null) {
      handle.cancelled = true;
      handle.cancelToken?.cancel('Cancelled by user');
      if (handle.useYtDlp) {
        await _ytDlpService.cancel(jobId);
      }
      if (handle.ffmpegSessionId != null) {
        await ffmpegService.cancelSession(handle.ffmpegSessionId!);
      }
    }
    await storageService.cleanupJobTemp(jobId);
  }

  String _guessExt(String url, {required String fallback}) {
    final uri = Uri.tryParse(url);
    final ext = uri != null ? p.extension(uri.path).replaceFirst('.', '') : '';
    if (ext.isNotEmpty && ext.length <= 5) return ext.toLowerCase();
    return fallback;
  }

  String _friendlyDioMessage(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'Network timeout during download. Tap Retry to resume.';
      case DioExceptionType.badCertificate:
        return 'SSL certificate verification failed.';
      case DioExceptionType.connectionError:
        return 'Connection lost during download. Check your network.';
      case DioExceptionType.badResponse:
        final code = e.response?.statusCode;
        if (code == 403) {
          return 'Download blocked by server (HTTP 403).';
        }
        return 'Server error (HTTP $code).';
      default:
        return e.message ?? 'Download failed due to a network error.';
    }
  }
}

class _CancelledException implements Exception {}
