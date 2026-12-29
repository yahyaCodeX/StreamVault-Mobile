import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/media_info.dart';
import '../models/quality_option.dart';
import '../utils/formatters.dart';
import '../utils/url_validator.dart';
import 'webview_extractor_service.dart';
import 'ytdlp_service.dart';

class ExtractorException implements Exception {
  const ExtractorException(this.message, {this.debugLog});
  final String message;
  final String? debugLog;

  @override
  String toString() => message;
}

/// On-device media extractor using `InAppWebView` network interception for
/// webpages (YouTube, social, video portals) and direct `Dio` streaming for
/// raw `.mp4`/`.m3u8` URLs.
class ExtractorService {
  ExtractorService({
    Dio? dio,
    WebViewExtractorService? webViewExtractor,
    YtDlpService? ytDlpService,
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 20),
                receiveTimeout: const Duration(seconds: 25),
                followRedirects: true,
                maxRedirects: 10,
                headers: const {
                  'User-Agent': defaultMobileUserAgent,
                },
              ),
            ),
        _webViewExtractor = webViewExtractor ?? WebViewExtractorService(),
        _ytDlpService = ytDlpService ?? YtDlpService();

  static const String defaultMobileUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  final Dio _dio;
  final WebViewExtractorService _webViewExtractor;
  final YtDlpService _ytDlpService;

  static const Duration _cacheTtl = Duration(minutes: 5);
  final Map<String, ({MediaInfo info, DateTime cachedAt})> _mediaCache = {};

  Future<({String title, String author, String? thumbnailUrl})?>
      fetchYouTubeQuickPreview(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        UrlValidator.detectSource(uri) != MediaSourceType.youtube) {
      return null;
    }
    final normalized = _normalizeYouTubeUrl(uri);
    final oembedUrl =
        'https://www.youtube.com/oembed?url=${Uri.encodeComponent(normalized)}&format=json';
    try {
      final res = await _dio
          .get<dynamic>(
            oembedUrl,
            options: Options(
              sendTimeout: const Duration(seconds: 3),
              receiveTimeout: const Duration(seconds: 3),
              responseType: ResponseType.json,
            ),
          )
          .timeout(const Duration(seconds: 3));
      final data = res.data;
      if (data is Map) {
        final title = data['title']?.toString().trim() ?? '';
        final author = data['author_name']?.toString().trim() ?? 'YouTube';
        final thumb = data['thumbnail_url']?.toString().trim();
        if (title.isNotEmpty) {
          return (
            title: title,
            author: author,
            thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
          );
        }
      }
    } catch (_) {
      // Best-effort instant preview; ignore failures.
    }
    return null;
  }

  MediaInfo? _getCached(String cacheKey) {
    final entry = _mediaCache[cacheKey];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.cachedAt) > _cacheTtl) {
      _mediaCache.remove(cacheKey);
      return null;
    }
    return entry.info;
  }

  void _putCache(String cacheKey, MediaInfo info) {
    if (_mediaCache.length >= 20) {
      _mediaCache.remove(_mediaCache.keys.first);
    }
    _mediaCache[cacheKey] = (info: info, cachedAt: DateTime.now());
  }

  Future<MediaInfo> extract(
    String rawUrl, {
    void Function(String message)? onStatus,
  }) async {
    final validation = UrlValidator.validate(rawUrl);
    if (!validation.isValid || validation.uri == null) {
      throw ExtractorException(validation.error ?? 'Invalid URL.');
    }

    final uri = validation.uri!;
    final source = validation.sourceType!;
    final cacheKey = source == MediaSourceType.youtube
        ? _normalizeYouTubeUrl(uri)
        : uri.toString();

    final cached = _getCached(cacheKey);
    if (cached != null) {
      return cached;
    }

    try {
      MediaInfo result;
      if (source == MediaSourceType.hls) {
        result = await _extractHls(uri);
      } else if (source == MediaSourceType.direct &&
          UrlValidator.isDirectMediaPath(uri)) {
        result = await _extractDirectMediaUrl(uri);
      } else if (source == MediaSourceType.youtube) {
        onStatus?.call('Fetching YouTube metadata...');
        result = await _extractYouTubeViaYtDlp(uri);
      } else if (source == MediaSourceType.social ||
          UrlValidator.isYtDlpSupported(uri)) {
        onStatus?.call('Fetching media metadata...');
        try {
          result = await _extractViaYtDlp(
            uri,
            source: source,
            timeout: const Duration(seconds: 35),
          );
        } catch (_) {
          // Only fall back to WebView if yt-dlp fails on a non-YouTube social URL.
          onStatus?.call('Trying in-app WebView extractor...');
          result = await _extractViaWebView(
            uri,
            source: source,
            onStatus: onStatus,
          );
        }
      } else {
        // For other webpages (Vimeo, TikTok, etc.), load via WebView
        // without sending an initial Dio GET/HEAD to the webpage.
        onStatus?.call('Loading page in secure WebView...');
        result = await _extractViaWebView(uri, source: source, onStatus: onStatus);
      }

      _putCache(cacheKey, result);
      return result;
    } on ExtractorException {
      rethrow;
    } on PlatformException catch (e) {
      throw ExtractorException(_friendlyEngineError(e.message ?? e.code));
    } on DioException catch (e) {
      throw ExtractorException(_friendlyDioError(e));
    } catch (e) {
      throw ExtractorException(_friendlyEngineError(e.toString()));
    }
  }

  static String _normalizeYouTubeUrl(Uri uri) {
    final host = uri.host.toLowerCase();
    String? videoId;

    if (host == 'youtu.be' && uri.pathSegments.isNotEmpty) {
      videoId = uri.pathSegments.first;
    } else if (uri.pathSegments.isNotEmpty) {
      final first = uri.pathSegments.first.toLowerCase();
      if ((first == 'shorts' || first == 'live' || first == 'embed') &&
          uri.pathSegments.length >= 2) {
        videoId = uri.pathSegments[1];
      }
    }
    videoId ??= uri.queryParameters['v'];

    if (videoId != null && videoId.isNotEmpty) {
      final cleanId = videoId.split('?').first.split('&').first;
      return 'https://www.youtube.com/watch?v=$cleanId';
    }
    return uri.toString();
  }

  Future<MediaInfo> _extractYouTubeViaYtDlp(Uri uri) {
    return _extractViaYtDlp(
      uri,
      source: MediaSourceType.youtube,
      timeout: const Duration(seconds: 60),
    );
  }

  Future<MediaInfo> _extractViaYtDlp(
    Uri uri, {
    required MediaSourceType source,
    required Duration timeout,
  }) async {
    final isYouTube = source == MediaSourceType.youtube;
    final targetUrl = isYouTube ? _normalizeYouTubeUrl(uri) : uri.toString();
    final Map<String, dynamic> info;
    try {
      info = await _ytDlpService.getInfo(targetUrl).timeout(timeout);
    } catch (e) {
      final raw = e.toString().replaceAll('\n', ' ').trim();
      debugPrint('[StreamVault Extractor] $raw');
      if (raw.contains('TimeoutException')) {
        throw const ExtractorException(
          'Connection timed out while checking this link. Please try again.',
        );
      }
      throw const ExtractorException(
        'Could not fetch this video. Check the link or try again.',
      );
    }

    final title = (info['title']?.toString().trim().isNotEmpty ?? false)
        ? info['title'].toString().trim()
        : (isYouTube ? 'YouTube Video' : uri.host);
    final author = (info['uploader']?.toString().trim().isNotEmpty ?? false)
        ? info['uploader'].toString().trim()
        : (info['channel']?.toString().trim().isNotEmpty ?? false)
            ? info['channel'].toString().trim()
            : source.displayName;
    final thumb = info['thumbnail']?.toString().trim();
    final durationSec = (info['duration'] as num?)?.round();
    final duration =
        (durationSec != null && durationSec > 0) ? Duration(seconds: durationSec) : null;

    final rawFormats = info['formats'];
    final byHeight = <int, QualityOption>{};
    int? bestAudioKbps;
    int? bestAudioBytes;

    if (rawFormats is List) {
      for (final item in rawFormats) {
        if (item is! Map) continue;
        final vcodec = item['vcodec']?.toString() ?? 'none';
        final acodec = item['acodec']?.toString() ?? 'none';
        final height = (item['height'] as num?)?.toInt() ?? 0;
        final width = (item['width'] as num?)?.toInt() ?? 0;
        final tbr = (item['tbr'] as num?)?.round();
        final abr = (item['abr'] as num?)?.round();
        final filesize = (item['filesize'] as num?)?.toInt() ??
            (item['filesize_approx'] as num?)?.toInt();

        if (vcodec != 'none' && height > 0) {
          final isVideoOnly = acodec == 'none';
          final existing = byHeight[height];
          final existingIsVideoOnly = existing != null && !existing.isMuxed;
          final existingBytes = existing?.estimatedBytes ?? 0;
          final shouldReplace = existing == null ||
              (isVideoOnly && !existingIsVideoOnly) ||
              (isVideoOnly == existingIsVideoOnly &&
                  (filesize ?? 0) > existingBytes);
          if (shouldReplace) {
            byHeight[height] = QualityOption(
              id: 'yt_v_$height',
              label: Formatters.heightToLabel(height),
              resolution: width > 0 ? '$width×$height' : '${height}p',
              height: height,
              estimatedBytes: filesize,
              bitrateKbps: tbr,
              containerHint: 'MP4',
              isMuxed: !isVideoOnly,
            );
          }
        } else if (vcodec == 'none' && acodec != 'none') {
          final kbps = abr ?? tbr ?? 128;
          if (bestAudioKbps == null || kbps > bestAudioKbps) {
            bestAudioKbps = kbps;
            bestAudioBytes = filesize;
          }
        }
      }
    }

    final sortedHeights = byHeight.keys.toList()..sort((a, b) => b.compareTo(a));
    final videoQualities = <QualityOption>[];
    int? minHigherBytes;
    for (var i = 0; i < sortedHeights.length; i++) {
      var opt = byHeight[sortedHeights[i]]!.copyWith(isBest: i == 0);
      final est = opt.estimatedBytes;
      if (est != null && est > 0) {
        if (minHigherBytes != null && est > minHigherBytes) {
          opt = opt.copyWith(estimatedBytes: 0);
        } else {
          minHigherBytes = est;
        }
      }
      videoQualities.add(opt);
    }

    if (videoQualities.isEmpty) {
      videoQualities.add(
        const QualityOption(
          id: 'yt_v_1080',
          label: '1080p',
          resolution: 'Best Available',
          height: 1080,
          containerHint: 'MP4',
          isBest: true,
        ),
      );
    }

    final audioQualities = <QualityOption>[
      QualityOption(
        id: 'yt_audio_best',
        label: 'Best Audio',
        resolution:
            bestAudioKbps != null ? '$bestAudioKbps kbps' : 'Extracted Audio',
        estimatedBytes: bestAudioBytes,
        bitrateKbps: bestAudioKbps ?? 128,
        isBest: true,
        isAudioOnly: true,
      ),
    ];

    final parsedVidId =
        isYouTube ? Uri.tryParse(targetUrl)?.queryParameters['v'] : null;
    final fallbackThumb = (parsedVidId != null && parsedVidId.isNotEmpty)
        ? 'https://i.ytimg.com/vi/$parsedVidId/hqdefault.jpg'
        : null;

    return MediaInfo(
      url: targetUrl,
      title: title,
      author: author,
      source: source,
      extractorLabel: 'Ready',
      thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : fallbackThumb,
      duration: duration,
      isNonDrm: true,
      videoQualities: videoQualities,
      audioQualities: audioQualities,
    );
  }

  Future<MediaInfo> _extractViaWebView(
    Uri uri, {
    required MediaSourceType source,
    void Function(String message)? onStatus,
  }) async {
    final webResult = await _webViewExtractor.extractMediaUrl(
      uri.toString(),
      source: source,
      onStatus: onStatus,
    );

    final isHls = webResult.videoUrl.toLowerCase().contains('.m3u8');
    final isMuxed = webResult.audioUrl == null && !isHls;
    final headers = webResult.headers.isNotEmpty ? webResult.headers : null;
    final title = (webResult.title != null && webResult.title!.isNotEmpty)
        ? webResult.title!
        : uri.host;

    List<QualityOption> videoQualities = [];
    if (isHls) {
      videoQualities = await _parseMasterHlsQualities(
        Uri.parse(webResult.videoUrl),
        headers: headers,
      );
    }

    if (videoQualities.isEmpty) {
      videoQualities = [
        QualityOption(
          id: 'wv_best',
          label: isHls ? 'Adaptive HLS' : 'Best Quality',
          resolution: isHls ? 'Auto Quality' : 'Captured Stream',
          containerHint: 'MP4',
          isBest: true,
          isMuxed: isMuxed,
          streamUrl: webResult.videoUrl,
          audioStreamUrl: webResult.audioUrl,
          httpHeaders: headers,
        ),
      ];
    }

    return MediaInfo(
      url: uri.toString(),
      title: title,
      author: uri.host,
      source: isHls ? MediaSourceType.hls : source,
      extractorLabel: 'On-Device WebView Capture',
      thumbnailUrl: webResult.thumbnailUrl,
      duration: webResult.duration,
      isNonDrm: true,
      videoQualities: videoQualities,
      audioQualities: [
        QualityOption(
          id: 'wv_audio',
          label: 'Best Audio',
          resolution: 'Extracted Audio',
          isBest: true,
          isAudioOnly: true,
          streamUrl: webResult.audioUrl ?? webResult.videoUrl,
          httpHeaders: headers,
        ),
      ],
    );
  }

  Future<List<QualityOption>> _parseMasterHlsQualities(
    Uri masterUri, {
    Map<String, String>? headers,
  }) async {
    try {
      final response = await _dio.get<String>(
        masterUri.toString(),
        options: Options(
          headers: headers,
          responseType: ResponseType.plain,
        ),
      );
      final body = response.data ?? '';
      if (!body.contains('#EXT-X-STREAM-INF')) return const [];

      final lines = const LineSplitter().convert(body);
      final parsed = <int, QualityOption>{};

      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (!line.startsWith('#EXT-X-STREAM-INF')) continue;

        final resMatch = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
        final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
        final nameMatch = RegExp(r'NAME="([^"]+)"').firstMatch(line);
        final nextUrlLine = i + 1 < lines.length ? lines[i + 1].trim() : '';
        if (nextUrlLine.isEmpty || nextUrlLine.startsWith('#')) continue;

        final resolved = masterUri.resolve(nextUrlLine).toString();
        final width = int.tryParse(resMatch?.group(1) ?? '') ?? 0;
        final height = int.tryParse(resMatch?.group(2) ?? '') ?? 0;
        final bwBps = int.tryParse(bwMatch?.group(1) ?? '') ?? 0;
        final rawName = nameMatch?.group(1)?.trim();

        final label = (rawName != null && rawName.isNotEmpty)
            ? rawName
            : (height > 0 ? Formatters.heightToLabel(height) : 'Stream');
        final key = height > 0 ? height : bwBps;

        final existing = parsed[key];
        if (existing == null ||
            (bwBps > 0 && (bwBps / 1000).round() > (existing.bitrateKbps ?? 0))) {
          parsed[key] = QualityOption(
            id: 'hls_$key',
            label: label,
            resolution: height > 0 ? '$width×$height' : 'Adaptive HLS',
            height: height > 0 ? height : null,
            bitrateKbps: bwBps > 0 ? (bwBps / 1000).round() : null,
            containerHint: 'MP4',
            streamUrl: resolved,
            httpHeaders: headers,
          );
        }
      }

      final sortedScores = parsed.keys.toList()..sort((a, b) => b.compareTo(a));
      return [
        for (var i = 0; i < sortedScores.length; i++)
          parsed[sortedScores[i]]!.copyWith(isBest: i == 0),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<MediaInfo> _extractDirectMediaUrl(Uri uri) async {
    final fileName = p.basenameWithoutExtension(uri.path);
    final ext = p.extension(uri.path).replaceFirst('.', '').toUpperCase();
    final container = ext.isNotEmpty ? ext : 'MP4';

    return MediaInfo(
      url: uri.toString(),
      title: fileName.isEmpty ? 'Direct Media' : Uri.decodeComponent(fileName),
      author: uri.host,
      source: MediaSourceType.direct,
      extractorLabel: 'Direct Media Stream ($container)',
      isNonDrm: true,
      videoQualities: [
        QualityOption(
          id: 'direct_source',
          label: 'Original',
          resolution: 'Source ($container)',
          containerHint: container,
          isBest: true,
          isMuxed: true,
          streamUrl: uri.toString(),
        ),
      ],
      audioQualities: [
        QualityOption(
          id: 'direct_audio',
          label: 'Extracted',
          resolution: 'Audio from Source',
          isBest: true,
          isAudioOnly: true,
          streamUrl: uri.toString(),
        ),
      ],
    );
  }

  Future<MediaInfo> _extractHls(Uri uri) async {
    final fileName = p.basenameWithoutExtension(uri.path);
    final displayTitle = fileName.isEmpty ? 'HLS Stream' : fileName;
    final qualities = <QualityOption>[];

    try {
      final response = await _dio.get<String>(
        uri.toString(),
        options: Options(responseType: ResponseType.plain),
      );
      final body = response.data ?? '';
      if (body.contains('#EXT-X-STREAM-INF')) {
        final lines = const LineSplitter().convert(body);
        final parsed = <int, QualityOption>{};

        for (var i = 0; i < lines.length; i++) {
          final line = lines[i].trim();
          if (line.startsWith('#EXT-X-STREAM-INF')) {
            final resMatch = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
            final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
            final nextUrlLine =
                i + 1 < lines.length ? lines[i + 1].trim() : '';
            if (nextUrlLine.isEmpty || nextUrlLine.startsWith('#')) continue;

            final resolved = uri.resolve(nextUrlLine).toString();
            final width = int.tryParse(resMatch?.group(1) ?? '') ?? 0;
            final height = int.tryParse(resMatch?.group(2) ?? '') ?? 0;
            final bwBps = int.tryParse(bwMatch?.group(1) ?? '') ?? 0;
            final key = height > 0 ? height : bwBps;

            if (!parsed.containsKey(key)) {
              parsed[key] = QualityOption(
                id: 'hls_$key',
                label: height > 0 ? Formatters.heightToLabel(height) : 'Stream',
                resolution: height > 0 ? '$width×$height' : 'Adaptive HLS',
                height: height > 0 ? height : null,
                bitrateKbps: bwBps > 0 ? (bwBps / 1000).round() : null,
                containerHint: 'MP4',
                streamUrl: resolved,
              );
            }
          }
        }

        final sortedKeys = parsed.keys.toList()..sort((a, b) => b.compareTo(a));
        for (var i = 0; i < sortedKeys.length; i++) {
          qualities.add(parsed[sortedKeys[i]]!.copyWith(isBest: i == 0));
        }
      }
    } catch (_) {}

    if (qualities.isEmpty) {
      qualities.add(
        QualityOption(
          id: 'hls_source',
          label: 'Source',
          resolution: 'Adaptive HLS (.m3u8)',
          containerHint: 'MP4',
          isBest: true,
          streamUrl: uri.toString(),
        ),
      );
    }

    return MediaInfo(
      url: uri.toString(),
      title: displayTitle,
      author: uri.host,
      source: MediaSourceType.hls,
      extractorLabel: 'HLS Manifest + FFmpeg',
      isNonDrm: true,
      videoQualities: qualities,
      audioQualities: [
        QualityOption(
          id: 'hls_audio',
          label: 'Best Audio',
          resolution: 'Remuxed / Transcoded',
          isBest: true,
          isAudioOnly: true,
          streamUrl: uri.toString(),
        ),
      ],
    );
  }

  String _friendlyDioError(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'Network timeout. Check your connection and try again.';
      case DioExceptionType.badCertificate:
        return 'SSL certificate error while connecting to the host.';
      case DioExceptionType.connectionError:
        return 'Connection failed. Check internet access or URL availability.';
      case DioExceptionType.badResponse:
        final code = e.response?.statusCode;
        if (code == 403) {
          return 'Access denied (HTTP 403). The media may be restricted.';
        }
        return 'Server returned HTTP $code. The media may be unavailable.';
      default:
        return e.message ?? 'Unexpected network error.';
    }
  }

  String _friendlyEngineError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('unsupported url')) {
      return 'This link does not appear to contain a supported public video.';
    }
    if (lower.contains('private') || lower.contains('unavailable')) {
      return 'This video is unavailable, private, or region-restricted.';
    }
    if (lower.contains('http error 403') || lower.contains('403')) {
      return 'Access denied (HTTP 403). Try again.';
    }
    return raw.replaceFirst('Exception: ', '').trim();
  }
}
