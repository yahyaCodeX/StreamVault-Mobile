import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

class YtDlpProgressEvent {
  const YtDlpProgressEvent({
    required this.jobId,
    required this.status,
    this.progress = 0.0,
    this.etaSeconds,
    this.line,
    this.outputPath,
    this.error,
  });

  final String jobId;
  final String status; // progress | completed | error
  final double progress; // 0.0 .. 100.0
  final int? etaSeconds;
  final String? line;
  final String? outputPath;
  final String? error;

  factory YtDlpProgressEvent.fromMap(Map<dynamic, dynamic> map) {
    final rawEta = (map['eta'] as num?)?.toInt();
    return YtDlpProgressEvent(
      jobId: map['jobId']?.toString() ?? '',
      status: map['status']?.toString() ?? 'progress',
      progress: ((map['progress'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 100.0),
      etaSeconds: (rawEta != null && rawEta >= 0) ? rawEta : null,
      line: map['line']?.toString(),
      outputPath: map['outputPath']?.toString(),
      error: map['error']?.toString(),
    );
  }
}

/// Flutter wrapper around `YtDlpBridge.kt` (`youtubedl-android:0.18.1`).
class YtDlpService {
  YtDlpService();

  static const MethodChannel _channel = MethodChannel('com.streamvault.mobile/ytdlp');
  static const EventChannel _eventChannel =
      EventChannel('com.streamvault.mobile/ytdlp_events');

  Stream<YtDlpProgressEvent>? _eventStream;

  Stream<YtDlpProgressEvent> get events {
    _eventStream ??= _eventChannel
        .receiveBroadcastStream()
        .where((e) => e is Map)
        .map((e) => YtDlpProgressEvent.fromMap(e as Map<dynamic, dynamic>));
    return _eventStream!;
  }

  Future<void> init() async {
    await _channel.invokeMethod<bool>('init');
  }

  static const Duration _infoCacheTtl = Duration(minutes: 5);
  final Map<String, ({Map<String, dynamic> data, DateTime cachedAt})>
      _infoCache = {};

  Future<Map<String, dynamic>> getInfo(String url) async {
    final cacheKey = url.trim();
    final cached = _infoCache[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.cachedAt) <= _infoCacheTtl) {
      return cached.data;
    }

    final rawJson = await _channel.invokeMethod<String>('getInfo', {'url': url});
    if (rawJson == null || rawJson.trim().isEmpty) {
      throw PlatformException(
        code: 'EMPTY_INFO',
        message: 'yt-dlp returned empty metadata.',
      );
    }
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw PlatformException(
        code: 'INVALID_JSON',
        message: 'yt-dlp returned unexpected metadata format.',
      );
    }
    if (_infoCache.length >= 20) {
      _infoCache.remove(_infoCache.keys.first);
    }
    _infoCache[cacheKey] = (data: decoded, cachedAt: DateTime.now());
    return decoded;
  }

  Future<String> startDownload({
    required String jobId,
    required String url,
    required String tempDir,
    required String mode, // video | audio
    required String format,
    int? targetHeight,
    int? targetBitrateKbps,
  }) async {
    final outputPath = await _channel.invokeMethod<String>('startDownload', {
      'jobId': jobId,
      'url': url,
      'tempDir': tempDir,
      'mode': mode,
      'format': format,
      if (targetHeight != null) 'targetHeight': targetHeight,
      if (targetBitrateKbps != null) 'targetBitrateKbps': targetBitrateKbps,
    });
    if (outputPath == null || outputPath.isEmpty) {
      throw PlatformException(
        code: 'NO_OUTPUT',
        message: 'yt-dlp finished without an output file path.',
      );
    }
    return outputPath;
  }

  Future<bool> cancel(String jobId) async {
    final result = await _channel.invokeMethod<bool>('cancel', {'jobId': jobId});
    return result ?? false;
  }

  Future<String> updateEngine() async {
    final status = await _channel.invokeMethod<String>('updateEngine');
    return status ?? 'DONE';
  }
}
