import 'package:flutter/foundation.dart';

enum MediaSourceType {
  youtube,
  tiktok,
  social,
  direct,
  hls,
  vimeo;

  String get displayName => switch (this) {
        MediaSourceType.youtube => 'YouTube',
        MediaSourceType.tiktok => 'TikTok',
        MediaSourceType.social => 'Social',
        MediaSourceType.direct => 'Direct',
        MediaSourceType.hls => 'HLS',
        MediaSourceType.vimeo => 'Vimeo',
      };
}

enum MediaMode {
  video,
  audio;

  String get displayName => switch (this) {
        MediaMode.video => 'Video',
        MediaMode.audio => 'Audio Only',
      };
}

@immutable
class QualityOption {
  const QualityOption({
    required this.id,
    required this.label,
    required this.resolution,
    this.height,
    this.estimatedBytes,
    this.bitrateKbps,
    this.targetBitrateKbps,
    this.containerHint,
    this.isBest = false,
    this.isAudioOnly = false,
    this.streamUrl,
    this.audioStreamUrl,
    this.httpHeaders,
    this.isMuxed = false,
  });

  final String id;
  final String label; // e.g., "4K", "1080p", "720p", "480p", "320 kbps"
  final String resolution; // e.g., "1920×1080" or "Audio"
  final int? height;
  final int? estimatedBytes;
  final int? bitrateKbps;
  final int? targetBitrateKbps;
  final String? containerHint;
  final bool isBest;
  final bool isAudioOnly;

  /// Optional resolved stream URL (used for direct / HLS / Vimeo).
  final String? streamUrl;

  /// Optional paired audio stream URL (e.g., adaptive streams).
  final String? audioStreamUrl;

  /// Optional HTTP headers (User-Agent, Referer, Cookie) captured by WebView.
  final Map<String, String>? httpHeaders;

  /// True when video + audio are already muxed in one stream.
  final bool isMuxed;

  QualityOption copyWith({
    bool? isBest,
    int? targetBitrateKbps,
    int? estimatedBytes,
    String? containerHint,
  }) {
    return QualityOption(
      id: id,
      label: label,
      resolution: resolution,
      height: height,
      estimatedBytes: estimatedBytes ?? this.estimatedBytes,
      bitrateKbps: bitrateKbps,
      targetBitrateKbps: targetBitrateKbps ?? this.targetBitrateKbps,
      containerHint: containerHint ?? this.containerHint,
      isBest: isBest ?? this.isBest,
      isAudioOnly: isAudioOnly,
      streamUrl: streamUrl,
      audioStreamUrl: audioStreamUrl,
      httpHeaders: httpHeaders,
      isMuxed: isMuxed,
    );
  }
}
