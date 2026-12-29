import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';

class FfmpegResult {
  const FfmpegResult({
    required this.success,
    this.cancelled = false,
    this.errorMessage,
  });

  final bool success;
  final bool cancelled;
  final String? errorMessage;
}

/// On-device FFmpeg wrapper for merging streams, remuxing HLS `.m3u8`,
/// and extracting/converting audio to MP3 or M4A.
class FfmpegService {
  FfmpegService();

  /// Merges a video-only file and an audio-only file into the target container.
  Future<FfmpegResult> mergeVideoAndAudio({
    required String videoPath,
    required String audioPath,
    required String outputPath,
    required String container, // MP4 | MKV | WEBM
    Duration? expectedDuration,
    void Function(double progress)? onProgress,
    void Function(int sessionId)? onSessionStarted,
  }) async {
    final normalized = container.toUpperCase();
    final List<String> args;

    if (normalized == 'WEBM') {
      args = [
        '-y',
        '-i', videoPath,
        '-i', audioPath,
        '-c:v', 'copy',
        '-c:a', 'libopus',
        '-b:a', '160k',
        '-shortest',
        outputPath,
      ];
    } else if (normalized == 'MKV') {
      args = [
        '-y',
        '-i', videoPath,
        '-i', audioPath,
        '-c', 'copy',
        '-shortest',
        outputPath,
      ];
    } else {
      // MP4 default — faststream copy if compatible, fallback re-encode AAC audio
      args = [
        '-y',
        '-i', videoPath,
        '-i', audioPath,
        '-c:v', 'copy',
        '-c:a', 'aac',
        '-b:a', '192k',
        '-movflags', '+faststart',
        '-shortest',
        outputPath,
      ];
    }

    return _executeCommand(
      args: args,
      outputPath: outputPath,
      expectedDuration: expectedDuration,
      onProgress: onProgress,
      onSessionStarted: onSessionStarted,
    );
  }

  /// Converts an audio or video file to MP3, M4A, AAC, OGG, or WAV.
  Future<FfmpegResult> convertAudio({
    required String inputPath,
    required String outputPath,
    required String container, // MP3 | M4A | AAC | OGG | WAV
    int? targetBitrateKbps,
    Duration? expectedDuration,
    void Function(double progress)? onProgress,
    void Function(int sessionId)? onSessionStarted,
  }) async {
    final args = _buildAudioArgs(
      input: inputPath,
      outputPath: outputPath,
      container: container.toUpperCase(),
      targetBitrateKbps: targetBitrateKbps,
    );

    return _executeCommand(
      args: args,
      outputPath: outputPath,
      expectedDuration: expectedDuration,
      onProgress: onProgress,
      onSessionStarted: onSessionStarted,
    );
  }

  List<String> _buildAudioArgs({
    required String input,
    required String outputPath,
    required String container,
    int? targetBitrateKbps,
  }) {
    final bitrate = (targetBitrateKbps != null && targetBitrateKbps > 0)
        ? targetBitrateKbps
        : 192;

    switch (container) {
      case 'MP3':
        return [
          '-y',
          '-i', input,
          '-vn',
          '-c:a', 'libmp3lame',
          '-b:a', '${bitrate}k',
          outputPath,
        ];
      case 'AAC':
        return [
          '-y',
          '-i', input,
          '-vn',
          '-c:a', 'aac',
          '-b:a', '${bitrate}k',
          outputPath,
        ];
      case 'OGG':
        return [
          '-y',
          '-i', input,
          '-vn',
          '-c:a', 'libopus',
          '-b:a', '${bitrate}k',
          outputPath,
        ];
      case 'WAV':
        return [
          '-y',
          '-i', input,
          '-vn',
          '-c:a', 'pcm_s16le',
          outputPath,
        ];
      case 'M4A':
      default:
        return [
          '-y',
          '-i', input,
          '-vn',
          '-c:a', 'aac',
          '-b:a', '${bitrate}k',
          '-movflags', '+faststart',
          outputPath,
        ];
    }
  }

  /// Remuxes a single downloaded video into a different container (e.g. MP4 -> MKV/WEBM).
  Future<FfmpegResult> remuxVideo({
    required String inputPath,
    required String outputPath,
    required String container,
    Duration? expectedDuration,
    void Function(double progress)? onProgress,
    void Function(double progress, int? sizeBytes)? onMetrics,
    void Function(int sessionId)? onSessionStarted,
  }) async {
    final ext = container.toUpperCase();
    final args = ext == 'WEBM'
        ? [
            '-y',
            '-i', inputPath,
            '-c:v', 'libvpx-vp9',
            '-crf', '32',
            '-b:v', '0',
            '-c:a', 'libopus',
            outputPath,
          ]
        : [
            '-y',
            '-i', inputPath,
            '-c', 'copy',
            if (ext == 'MP4') ...['-movflags', '+faststart'],
            outputPath,
          ];

    return _executeCommand(
      args: args,
      outputPath: outputPath,
      expectedDuration: expectedDuration,
      onProgress: onProgress,
      onSessionStarted: onSessionStarted,
    );
  }

  Future<void> cancelSession(int sessionId) async {
    await FFmpegKit.cancel(sessionId);
  }

  Future<FfmpegResult> _executeCommand({
    required List<String> args,
    required String outputPath,
    Duration? expectedDuration,
    void Function(double progress)? onProgress,
    void Function(double progress, int? sizeBytes)? onMetrics,
    void Function(int sessionId)? onSessionStarted,
  }) async {
    final completer = Completer<FfmpegResult>();
    final lastLogs = <String>[];
    var totalMs = expectedDuration?.inMilliseconds ?? 0;
    var lastReportMs = 0;
    final stopwatch = Stopwatch()..start();
    int? lastSizeBytes;
    var lastRatio = 0.0;

    void emitProgress(double ratio, int? sizeBytes, {bool force = false}) {
      final now = stopwatch.elapsedMilliseconds;
      if (!force && now - lastReportMs < 900) return;
      lastReportMs = now;
      lastRatio = ratio;
      if (sizeBytes != null) lastSizeBytes = sizeBytes;
      onProgress?.call(ratio);
      onMetrics?.call(ratio, lastSizeBytes);
    }

    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (completedSession) async {
        final returnCode = await completedSession.getReturnCode();
        if (ReturnCode.isCancel(returnCode)) {
          if (!completer.isCompleted) {
            completer.complete(
              const FfmpegResult(success: false, cancelled: true),
            );
          }
          return;
        }

        final outFile = File(outputPath);
        final outSize = await outFile.exists() ? await outFile.length() : 0;
        final isValidOutput = outSize > 10 * 1024;

        if (ReturnCode.isSuccess(returnCode) ||
            (isValidOutput && lastLogs.isEmpty)) {
          emitProgress(
            1.0,
            outSize > 0 ? outSize : lastSizeBytes,
            force: true,
          );
          if (!completer.isCompleted) {
            completer.complete(const FfmpegResult(success: true));
          }
        } else {
          final tail = lastLogs.isNotEmpty
              ? lastLogs.last.trim()
              : 'FFmpeg exited with code ${returnCode?.getValue()}.';
          if (!completer.isCompleted) {
            completer.complete(
              FfmpegResult(
                success: false,
                errorMessage: 'Media processing failed: $tail',
              ),
            );
          }
        }
      },
      (log) {
        final msg = log.getMessage().trim();
        if (msg.isEmpty) return;

        final lower = msg.toLowerCase();
        final isBenignHlsLog = lower.contains('end of file') ||
            lower.contains('io error') ||
            lower.contains('duplicated moov atom');
        if (!isBenignHlsLog) {
          lastLogs.add(msg);
          if (lastLogs.length > 8) lastLogs.removeAt(0);
        }

        if (totalMs <= 0) {
          final durMatch =
              RegExp(r'Duration:\s*(\d{2}):(\d{2}):(\d{2})\.(\d{2})')
                  .firstMatch(msg);
          if (durMatch != null) {
            final h = int.parse(durMatch.group(1)!);
            final m = int.parse(durMatch.group(2)!);
            final s = int.parse(durMatch.group(3)!);
            final cs = int.parse(durMatch.group(4)!);
            totalMs = ((h * 3600 + m * 60 + s) * 1000) + (cs * 10);
          }
        }

        final sizeMatch = RegExp(
          r'size=\s*(\d+)\s*(KiB|kB|MB|B)',
          caseSensitive: false,
        ).firstMatch(msg);
        int? parsedSize;
        if (sizeMatch != null) {
          final val = int.tryParse(sizeMatch.group(1)!) ?? 0;
          final unit = sizeMatch.group(2)!.toLowerCase();
          parsedSize = switch (unit) {
            'kib' || 'kb' => val * 1024,
            'mb' => val * 1024 * 1024,
            _ => val,
          };
        }

        final timeMatch = RegExp(r'time=(\d{2}):(\d{2}):(\d{2})\.(\d{2})')
            .firstMatch(msg);
        if (timeMatch != null && totalMs > 0) {
          final h = int.parse(timeMatch.group(1)!);
          final m = int.parse(timeMatch.group(2)!);
          final s = int.parse(timeMatch.group(3)!);
          final cs = int.parse(timeMatch.group(4)!);
          final currentMs = ((h * 3600 + m * 60 + s) * 1000) + (cs * 10);
          final ratio = (currentMs / totalMs).clamp(0.0, 0.99);
          emitProgress(ratio, parsedSize);
        } else if (parsedSize != null) {
          emitProgress(lastRatio, parsedSize);
        }
      },
      (stats) {
        final size = stats.getSize();
        final parsedSize = size > 0 ? size : null;
        if (totalMs > 0) {
          final timeMs = stats.getTime();
          if (timeMs > 0) {
            final ratio = (timeMs / totalMs).clamp(0.0, 0.99);
            emitProgress(ratio, parsedSize);
            return;
          }
        }
        if (parsedSize != null) {
          emitProgress(lastRatio, parsedSize);
        }
      },
    );

    final id = session.getSessionId();
    if (id != null) {
      onSessionStarted?.call(id);
    }

    return completer.future;
  }
}
