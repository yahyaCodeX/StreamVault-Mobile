import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'quality_option.dart';

enum DownloadStatus {
  queued,
  downloading,
  processing,
  completed,
  failed,
  cancelled;

  bool get isActive =>
      this == DownloadStatus.queued ||
      this == DownloadStatus.downloading ||
      this == DownloadStatus.processing;

  bool get isDone => this == DownloadStatus.completed;

  String get label => switch (this) {
        DownloadStatus.queued => 'Queued',
        DownloadStatus.downloading => 'Downloading',
        DownloadStatus.processing => 'Processing',
        DownloadStatus.completed => 'Completed',
        DownloadStatus.failed => 'Failed',
        DownloadStatus.cancelled => 'Cancelled',
      };
}

@immutable
class DownloadJob {
  const DownloadJob({
    required this.id,
    required this.url,
    required this.title,
    required this.source,
    required this.format,
    required this.qualityLabel,
    required this.mode,
    required this.status,
    required this.createdAt,
    this.progress = 0.0,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.speedBytesPerSec = 0,
    this.etaSeconds,
    this.savedPath,
    this.error,
    this.thumbnailUrl,
    this.streamUrl,
    this.audioStreamUrl,
    this.httpHeaders,
    this.targetHeight,
    this.targetBitrateKbps,
    this.durationSeconds,
    this.statusNote,
    this.hlsDebugLog,
  });

  final String id;
  final String url;
  final String title;
  final MediaSourceType source;
  final String format; // e.g., MP4, MKV, WEBM, MP3, M4A
  final String qualityLabel; // e.g., 1080p, 720p, Best Audio
  final MediaMode mode;
  final DownloadStatus status;
  final DateTime createdAt;

  /// Normalized progress between 0.0 and 1.0.
  final double progress;
  final int downloadedBytes;
  final int totalBytes;
  final double speedBytesPerSec;
  final int? etaSeconds;

  final String? savedPath;
  final String? error;
  final String? thumbnailUrl;
  final String? streamUrl;
  final String? audioStreamUrl;
  final Map<String, String>? httpHeaders;
  final int? targetHeight;
  final int? targetBitrateKbps;
  final int? durationSeconds;
  final String? statusNote;
  final String? hlsDebugLog;

  DownloadJob copyWith({
    String? id,
    String? url,
    String? title,
    MediaSourceType? source,
    String? format,
    String? qualityLabel,
    MediaMode? mode,
    DownloadStatus? status,
    DateTime? createdAt,
    double? progress,
    int? downloadedBytes,
    int? totalBytes,
    double? speedBytesPerSec,
    int? etaSeconds,
    bool clearEta = false,
    String? savedPath,
    String? error,
    bool clearError = false,
    String? thumbnailUrl,
    String? streamUrl,
    String? audioStreamUrl,
    Map<String, String>? httpHeaders,
    int? targetHeight,
    int? targetBitrateKbps,
    int? durationSeconds,
    String? statusNote,
    bool clearStatusNote = false,
    String? hlsDebugLog,
  }) {
    return DownloadJob(
      id: id ?? this.id,
      url: url ?? this.url,
      title: title ?? this.title,
      source: source ?? this.source,
      format: format ?? this.format,
      qualityLabel: qualityLabel ?? this.qualityLabel,
      mode: mode ?? this.mode,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      progress: progress ?? this.progress,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
      etaSeconds: clearEta ? null : (etaSeconds ?? this.etaSeconds),
      savedPath: savedPath ?? this.savedPath,
      error: clearError ? null : (error ?? this.error),
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      streamUrl: streamUrl ?? this.streamUrl,
      audioStreamUrl: audioStreamUrl ?? this.audioStreamUrl,
      httpHeaders: httpHeaders ?? this.httpHeaders,
      targetHeight: targetHeight ?? this.targetHeight,
      targetBitrateKbps: targetBitrateKbps ?? this.targetBitrateKbps,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      statusNote: clearStatusNote ? null : (statusNote ?? this.statusNote),
      hlsDebugLog: hlsDebugLog ?? this.hlsDebugLog,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'url': url,
        'title': title,
        'source': source.name,
        'format': format,
        'qualityLabel': qualityLabel,
        'mode': mode.name,
        'status': status.name,
        'createdAt': createdAt.toIso8601String(),
        'progress': progress,
        'downloadedBytes': downloadedBytes,
        'totalBytes': totalBytes,
        'speedBytesPerSec': speedBytesPerSec,
        'etaSeconds': etaSeconds,
        'savedPath': savedPath,
        'error': error,
        'thumbnailUrl': thumbnailUrl,
        'streamUrl': streamUrl,
        'audioStreamUrl': audioStreamUrl,
        if (httpHeaders != null) 'httpHeaders': httpHeaders,
        'targetHeight': targetHeight,
        'targetBitrateKbps': targetBitrateKbps,
        'durationSeconds': durationSeconds,
        if (hlsDebugLog != null) 'hlsDebugLog': hlsDebugLog,
      };

  factory DownloadJob.fromMap(Map<String, dynamic> map) {
    final rawStatus = DownloadStatus.values.firstWhere(
      (s) => s.name == map['status'],
      orElse: () => DownloadStatus.failed,
    );
    // In-flight downloading/processing jobs restored after an app kill become
    // cancelled so the user can retry cleanly, while queued jobs stay queued.
    final restoredStatus = (rawStatus == DownloadStatus.downloading ||
            rawStatus == DownloadStatus.processing)
        ? DownloadStatus.cancelled
        : rawStatus;

    return DownloadJob(
      id: map['id'] as String,
      url: map['url'] as String,
      title: map['title'] as String,
      source: MediaSourceType.values.firstWhere(
        (s) => s.name == map['source'],
        orElse: () => MediaSourceType.direct,
      ),
      format: (map['format'] as String?) ?? 'MP4',
      qualityLabel: (map['qualityLabel'] as String?) ?? 'Best',
      mode: MediaMode.values.firstWhere(
        (m) => m.name == map['mode'],
        orElse: () => MediaMode.video,
      ),
      status: restoredStatus,
      createdAt: DateTime.tryParse(map['createdAt'] as String? ?? '') ?? DateTime.now(),
      progress: ((map['progress'] as num?) ?? 0).toDouble().clamp(0.0, 1.0),
      downloadedBytes: (map['downloadedBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (map['totalBytes'] as num?)?.toInt() ?? 0,
      speedBytesPerSec: 0,
      savedPath: map['savedPath'] as String?,
      error: restoredStatus == DownloadStatus.cancelled &&
              (rawStatus == DownloadStatus.downloading ||
                  rawStatus == DownloadStatus.processing)
          ? 'Interrupted when app closed — tap Retry.'
          : map['error'] as String?,
      thumbnailUrl: map['thumbnailUrl'] as String?,
      streamUrl: map['streamUrl'] as String?,
      audioStreamUrl: map['audioStreamUrl'] as String?,
      httpHeaders: (map['httpHeaders'] as Map?)?.map(
        (k, v) => MapEntry(k.toString(), v.toString()),
      ),
      targetHeight: (map['targetHeight'] as num?)?.toInt(),
      targetBitrateKbps: (map['targetBitrateKbps'] as num?)?.toInt(),
      durationSeconds: (map['durationSeconds'] as num?)?.toInt(),
      hlsDebugLog: map['hlsDebugLog'] as String?,
    );
  }

  String toJson() => jsonEncode(toMap());

  factory DownloadJob.fromJson(String source) =>
      DownloadJob.fromMap(jsonDecode(source) as Map<String, dynamic>);
}
