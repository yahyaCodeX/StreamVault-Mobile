import 'package:flutter/foundation.dart';

import 'quality_option.dart';

@immutable
class MediaInfo {
  const MediaInfo({
    required this.url,
    required this.title,
    required this.author,
    required this.source,
    required this.extractorLabel,
    this.mediaId,
    this.thumbnailUrl,
    this.duration,
    this.isNonDrm = true,
    this.videoQualities = const [],
    this.audioQualities = const [],
    this.description,
  });

  final String url;
  final String title;
  final String author;
  final MediaSourceType source;
  final String extractorLabel;
  final String? mediaId;
  final String? thumbnailUrl;
  final Duration? duration;
  final bool isNonDrm;
  final List<QualityOption> videoQualities;
  final List<QualityOption> audioQualities;
  final String? description;

  /// Generates yt-dlp-style info text for quick copying.
  String toSummaryInfo() {
    final buffer = StringBuffer()
      ..writeln('[StreamVault] Extractor: $extractorLabel')
      ..writeln('Title: $title')
      ..writeln('Author: $author')
      ..writeln('Source: ${source.displayName}')
      ..writeln('URL: $url')
      ..writeln('DRM: ${isNonDrm ? "No (Public)" : "Unknown"}');
    if (duration != null) {
      final mins = duration!.inMinutes;
      final secs = (duration!.inSeconds % 60).toString().padLeft(2, '0');
      buffer.writeln('Duration: $mins:$secs');
    }
    if (videoQualities.isNotEmpty) {
      buffer.writeln('Video qualities:');
      for (final q in videoQualities) {
        buffer.writeln('  - ${q.label} (${q.resolution})');
      }
    }
    if (audioQualities.isNotEmpty) {
      buffer.writeln('Audio qualities:');
      for (final q in audioQualities) {
        buffer.writeln('  - ${q.label} (${q.resolution})');
      }
    }
    return buffer.toString().trim();
  }
}
