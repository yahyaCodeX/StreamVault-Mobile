import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../main.dart';
import '../models/quality_option.dart';
import '../widgets/webview_capture_sheet.dart';
import 'extractor_service.dart';

class WebViewExtractionResult {
  const WebViewExtractionResult({
    required this.videoUrl,
    this.audioUrl,
    this.title,
    this.thumbnailUrl,
    this.duration,
    this.headers = const {},
  });

  final String videoUrl;
  final String? audioUrl;
  final String? title;
  final String? thumbnailUrl;
  final Duration? duration;
  final Map<String, String> headers;
}

class _CapturedMediaCandidate {
  _CapturedMediaCandidate({
    required this.url,
    required this.headers,
    this.isAudio = false,
  });

  final String url;
  final Map<String, String> headers;
  final bool isAudio;
  int? contentLength;
  bool isMasterPlaylist = false;
  double? playlistDurationSec;

  bool get isM3u8 => url.toLowerCase().contains('.m3u8');
  bool get isMasterM3u8 =>
      isMasterPlaylist || (isM3u8 && url.toLowerCase().contains('master'));
  bool get isMp4 => url.toLowerCase().contains('.mp4');
  bool get isWebm => url.toLowerCase().contains('.webm');

  int get resolutionScore {
    final lower = url.toLowerCase();
    if (lower.contains('2160') || lower.contains('4k')) return 2160;
    if (lower.contains('1440')) return 1440;
    if (lower.contains('1080')) return 1080;
    if (lower.contains('720')) return 720;
    if (lower.contains('480')) return 480;
    if (lower.contains('360')) return 360;
    return 0;
  }
}

/// Loads target webpages in a headless InAppWebView, intercepts all network
/// requests, filters out < 15 MB preview/trailer MP4s, prioritizes `.m3u8`
/// master/variant playlists, and returns the best stream + exact headers.
class WebViewExtractorService {
  WebViewExtractorService({Dio? dio})
      : _probeDio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 6),
                receiveTimeout: const Duration(seconds: 6),
                followRedirects: true,
                maxRedirects: 10,
              ),
            );

  final Dio _probeDio;

  static const String mobileChromeUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  static const int _minFullMp4Bytes = 15 * 1024 * 1024; // 15 MB

  static const String _stealthJs = '''
    (function() {
      try {
        Object.defineProperty(navigator, 'webdriver', {
          get: function() { return undefined; },
          configurable: true
        });
      } catch (e) {}
      try {
        if (!window.chrome) {
          window.chrome = { runtime: {}, app: {} };
        }
      } catch (e) {}
      try {
        if (!navigator.userAgentData) {
          Object.defineProperty(navigator, 'userAgentData', {
            get: function() {
              return {
                brands: [
                  { brand: 'Chromium', version: '126' },
                  { brand: 'Google Chrome', version: '126' },
                  { brand: 'Not/A)Brand', version: '24' }
                ],
                mobile: true,
                platform: 'Android'
              };
            },
            configurable: true
          });
        }
      } catch (e) {}
    })();
  ''';

  Future<WebViewExtractionResult> extractMediaUrl(
    String pageUrl, {
    required MediaSourceType source,
    Duration timeout = const Duration(seconds: 20),
    void Function(String message)? onStatus,
  }) async {
    WebViewExtractionResult? firstPass;
    try {
      firstPass = await _runPass(
        pageUrl,
        source: source,
        timeout: timeout,
        aggressivePlay: false,
      );
    } catch (_) {
      firstPass = null;
    }

    if (firstPass != null) {
      final isHls = firstPass.videoUrl.toLowerCase().contains('.m3u8');
      if (source == MediaSourceType.youtube) {
        return firstPass;
      }
      if (isHls) {
        final info = await _probeM3u8Info(firstPass.videoUrl, firstPass.headers);
        final dur = info.durationSec;
        final pageDurSec = firstPass.duration?.inSeconds.toDouble();
        final isShortPreview = dur != null &&
            (dur < 60 || (pageDurSec != null && pageDurSec >= 90 && dur < pageDurSec * 0.5));
        if (!isShortPreview) {
          return firstPass;
        }
      } else {
        final size = await _probeContentLength(
          firstPass.videoUrl,
          firstPass.headers,
        );
        if (size == null || size >= _minFullMp4Bytes) {
          return firstPass;
        }
      }
    }

    // Headless pass found only a small (< 15 MB) / short (< 60s) preview or no stream:
    // open visible in-app WebView sheet so the player can trigger/user can tap Play.
    final navContext = appNavigatorKey.currentContext;
    if (navContext != null && navContext.mounted) {
      onStatus?.call('Preview only — opening in-app player for full video...');
      final visibleResult = await WebViewCaptureSheet.show(
        navContext,
        pageUrl: pageUrl,
        expectedPageDuration: firstPass?.duration,
      );
      if (visibleResult != null) {
        return visibleResult;
      }
      throw const ExtractorException('Stream capture cancelled.');
    }

    if (firstPass != null) return firstPass;
    throw const ExtractorException('Could not capture media stream. Try again.');
  }

  Future<WebViewExtractionResult> _runPass(
    String pageUrl, {
    required MediaSourceType source,
    required Duration timeout,
    required bool aggressivePlay,
  }) async {
    final completer = Completer<WebViewExtractionResult>();
    HeadlessInAppWebView? headless;
    Timer? windowTimer;
    Timer? playPollTimer;
    var disposed = false;

    final candidates = <String, _CapturedMediaCandidate>{};
    String? capturedTitle;
    String? capturedThumb;
    Duration? capturedDuration;
    final baseHeaders = <String, String>{
      'User-Agent': mobileChromeUserAgent,
      'Referer': pageUrl,
    };
    final pageOrigin = _originFromUrl(pageUrl);
    if (pageOrigin != null) {
      baseHeaders['Origin'] = pageOrigin;
    }

    Future<void> attachCookies() async {
      try {
        final cookies = await CookieManager.instance().getCookies(
          url: WebUri(pageUrl),
        );
        if (cookies.isNotEmpty) {
          final cookieStr =
              cookies.map((c) => '${c.name}=${c.value}').join('; ');
          if (cookieStr.isNotEmpty) {
            baseHeaders['Cookie'] = cookieStr;
          }
        }
      } catch (_) {}
    }

    late Future<void> Function() selectBestAndFinish;

    void recordCandidate(String rawUrl, {Map<String, String>? reqHeaders}) {
      if (disposed || completer.isCompleted) return;
      final lower = rawUrl.toLowerCase();
      if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
        return;
      }
      if (_isIgnoredPreviewOrAsset(lower)) return;
      if (!_matchesMediaPattern(lower)) return;

      final uri = Uri.tryParse(rawUrl);
      if (uri == null) return;

      var normalizedUrl = rawUrl;
      var isAudio = false;

      if (lower.contains('googlevideo.com/videoplayback')) {
        if (!uri.queryParameters.containsKey('itag') &&
            !uri.queryParameters.containsKey('mime')) {
          return;
        }
        normalizedUrl = _stripRangeParams(uri);
        final mime = (uri.queryParameters['mime'] ?? '').toLowerCase();
        isAudio = mime.startsWith('audio/');
      }

      final candHeaders = <String, String>{
        'User-Agent': mobileChromeUserAgent,
        'Referer': pageUrl,
        if (pageOrigin != null) 'Origin': pageOrigin,
      };
      if (lower.contains('googlevideo.com')) {
        candHeaders['Referer'] = 'https://www.youtube.com/';
        candHeaders['Origin'] = 'https://www.youtube.com';
      }
      if (reqHeaders != null) {
        for (final entry in reqHeaders.entries) {
          final k = entry.key.toLowerCase();
          if (k == 'host' ||
              k == 'content-length' ||
              k == 'accept-encoding' ||
              k.startsWith(':')) {
            continue;
          }
          if (entry.value.isNotEmpty) {
            candHeaders[entry.key] = entry.value;
          }
        }
      }

      final isNew = !candidates.containsKey(normalizedUrl);
      candidates.putIfAbsent(
        normalizedUrl,
        () => _CapturedMediaCandidate(
          url: normalizedUrl,
          headers: candHeaders,
          isAudio: isAudio,
        ),
      );

      // Early-exit as soon as a full-length master .m3u8 is captured instead
      // of waiting out the entire timeout window.
      if (isNew &&
          source != MediaSourceType.youtube &&
          normalizedUrl.toLowerCase().contains('.m3u8') &&
          normalizedUrl.toLowerCase().contains('master')) {
        unawaited(() async {
          await attachCookies();
          final merged = {...baseHeaders, ...candHeaders};
          final info = await _probeM3u8Info(normalizedUrl, merged);
          if (disposed || completer.isCompleted) return;
          final dur = info.durationSec;
          final pageDurSec = capturedDuration?.inSeconds.toDouble();
          final isShortPreview = dur != null &&
              (dur < 60 ||
                  (pageDurSec != null &&
                      pageDurSec >= 90 &&
                      dur < pageDurSec * 0.5));
          if (info.isMaster && !isShortPreview) {
            await selectBestAndFinish();
          }
        }());
      }
    }

    selectBestAndFinish = () async {
      if (disposed || completer.isCompleted) return;
      windowTimer?.cancel();
      playPollTimer?.cancel();

      if (candidates.isEmpty) {
        completer.completeError(
          const ExtractorException('Could not capture media stream. Try again.'),
        );
        return;
      }

      await attachCookies();

      final allList = candidates.values.toList();
      await Future.wait(
        allList.map((c) async {
          final merged = {...baseHeaders, ...c.headers};
          if (c.isM3u8) {
            final info = await _probeM3u8Info(c.url, merged);
            c.isMasterPlaylist = info.isMaster;
            c.playlistDurationSec = info.durationSec;
          } else {
            c.contentLength = await _probeContentLength(c.url, merged);
          }
        }),
      );

      if (disposed || completer.isCompleted) return;

      // Filter out < 15 MB MP4s and < 60s preview/teaser playlists
      // whenever a longer stream (>= 60s) or >= 15 MB MP4 is present.
      final pageDurSec = capturedDuration?.inSeconds.toDouble();
      bool isFullLengthM3u8(_CapturedMediaCandidate c) {
        if (!c.isM3u8) return false;
        final dur = c.playlistDurationSec;
        if (dur == null) return c.isMasterPlaylist;
        if (dur < 60) return false;
        if (pageDurSec != null && pageDurSec >= 90 && dur < pageDurSec * 0.5) {
          return false;
        }
        return true;
      }

      final hasStrongStream = allList.any(
        (c) =>
            isFullLengthM3u8(c) ||
            (c.contentLength != null && c.contentLength! >= _minFullMp4Bytes),
      );

      final valid = hasStrongStream
          ? allList.where((c) {
              if (c.isM3u8) return isFullLengthM3u8(c);
              if (c.contentLength != null &&
                  c.contentLength! < _minFullMp4Bytes) {
                return false;
              }
              return true;
            }).toList()
          : allList;

      if (valid.isEmpty) {
        completer.completeError(
          const ExtractorException('Could not capture media stream. Try again.'),
        );
        return;
      }

      final videoCandidates = valid.where((c) => !c.isAudio).toList();
      final audioCandidates = valid.where((c) => c.isAudio).toList();

      int compareCandidates(_CapturedMediaCandidate a, _CapturedMediaCandidate b) {
        // 1. Prioritize master .m3u8 (#EXT-X-STREAM-INF) first
        if (a.isMasterM3u8 != b.isMasterM3u8) return a.isMasterM3u8 ? -1 : 1;
        // 2. Prioritize .m3u8 over .mp4/.webm
        if (a.isM3u8 != b.isM3u8) return a.isM3u8 ? -1 : 1;
        // 3. Among .m3u8, prefer longer duration then higher resolution hint
        if (a.isM3u8 && b.isM3u8) {
          final durCmp = (b.playlistDurationSec ?? 0)
              .compareTo(a.playlistDurationSec ?? 0);
          if (durCmp != 0) return durCmp;
          if (a.resolutionScore != b.resolutionScore) {
            return b.resolutionScore.compareTo(a.resolutionScore);
          }
        }
        // 4. Among MP4/WebM, prefer largest Content-Length, then resolution
        final lenCmp = (b.contentLength ?? 0).compareTo(a.contentLength ?? 0);
        if (lenCmp != 0) return lenCmp;
        return b.resolutionScore.compareTo(a.resolutionScore);
      }

      videoCandidates.sort(compareCandidates);
      audioCandidates.sort(compareCandidates);

      final bestVideo = videoCandidates.isNotEmpty
          ? videoCandidates.first
          : audioCandidates.first;
      final bestAudio =
          audioCandidates.isNotEmpty && videoCandidates.isNotEmpty
              ? audioCandidates.first
              : null;

      final dur = capturedDuration ??
          (bestVideo.playlistDurationSec != null &&
                  bestVideo.playlistDurationSec! >= 60
              ? Duration(seconds: bestVideo.playlistDurationSec!.round())
              : null);

      completer.complete(
        WebViewExtractionResult(
          videoUrl: bestVideo.url,
          audioUrl: bestAudio?.url,
          title: capturedTitle,
          thumbnailUrl: capturedThumb,
          duration: dur,
          headers: {...baseHeaders, ...bestVideo.headers},
        ),
      );
    };

    // Wait the full timeout window and collect ALL candidates before selecting.
    windowTimer = Timer(timeout, () => unawaited(selectBestAndFinish()));

    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(
        url: WebUri(pageUrl),
        headers: const {'User-Agent': mobileChromeUserAgent},
      ),
      initialUserScripts: UnmodifiableListView<UserScript>([
        UserScript(
          source: _stealthJs,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: false,
        ),
      ]),
      initialSettings: InAppWebViewSettings(
        userAgent: mobileChromeUserAgent,
        javaScriptEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        useShouldInterceptRequest: true,
        useOnLoadResource: true,
        allowUniversalAccessFromFileURLs: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        thirdPartyCookiesEnabled: true,
        allowsInlineMediaPlayback: true,
      ),
      shouldInterceptRequest: (controller, request) async {
        if (!disposed && !completer.isCompleted) {
          recordCandidate(
            request.url.toString(),
            reqHeaders: request.headers,
          );
        }
        return null;
      },
      onLoadResource: (controller, resource) {
        if (!disposed && !completer.isCompleted && resource.url != null) {
          recordCandidate(resource.url.toString());
        }
      },
      onLoadStop: (controller, url) async {
        if (disposed || completer.isCompleted) return;

        Future<void> triggerPlaybackAndMeta() async {
          if (disposed || completer.isCompleted) return;
          try {
            final raw = await controller.evaluateJavascript(
              source: '''
                (function() {
                  var t = document.title || '';
                  var og = document.querySelector('meta[property="og:image"]');
                  var thumb = og ? og.getAttribute('content') : '';
                  if (${aggressivePlay ? 'true' : 'false'}) {
                    try { window.scrollBy(0, 260); } catch(e) {}
                    var btns = document.querySelectorAll('button, [role="button"], .play-btn, .vjs-big-play-button, .mgp_playButton');
                    for (var k = 0; k < Math.min(btns.length, 8); k++) {
                      var lbl = ((btns[k].innerText || '') + ' ' + (btns[k].className || '') + ' ' + (btns[k].getAttribute('aria-label') || '')).toLowerCase();
                      if (lbl.indexOf('play') !== -1 || lbl.indexOf('enter') !== -1 || lbl.indexOf('18') !== -1 || lbl.indexOf('agree') !== -1) {
                        try { btns[k].click(); } catch(e) {}
                      }
                    }
                  }
                  var vids = document.querySelectorAll('video');
                  var srcs = [];
                  for (var i = 0; i < vids.length; i++) {
                    var v = vids[i];
                    var s = v.currentSrc || v.src || '';
                    if (!s) {
                      var el = v.querySelector('source');
                      if (el) s = el.src || '';
                    }
                    if (s && s.indexOf('http') === 0) srcs.push(s);
                    try { v.muted = true; if (v.play) v.play(); } catch(e) {}
                  }
                  var metaDur = document.querySelector('meta[property="video:duration"], meta[property="og:video:duration"]');
                  var maxDur = metaDur ? (parseInt(metaDur.getAttribute('content') || '0', 10) || 0) : 0;
                  for (var d = 0; d < vids.length; d++) {
                    if (vids[d].duration && isFinite(vids[d].duration) && vids[d].duration > maxDur) {
                      maxDur = Math.round(vids[d].duration);
                    }
                  }
                  return JSON.stringify({ title: t, thumb: thumb, dur: maxDur, srcs: srcs });
                })();
              ''',
            );
            if (disposed || completer.isCompleted) return;
            if (raw is String && raw.isNotEmpty) {
              final titleMatch =
                  RegExp(r'"title"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(raw);
              final thumbMatch =
                  RegExp(r'"thumb"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(raw);
              final durMatch = RegExp(r'"dur"\s*:\s*(\d+)').firstMatch(raw);
              if (durMatch != null) {
                final sec = int.tryParse(durMatch.group(1)!) ?? 0;
                if (sec > 0 &&
                    (capturedDuration == null ||
                        sec > capturedDuration!.inSeconds)) {
                  capturedDuration = Duration(seconds: sec);
                }
              }
              if (titleMatch != null && titleMatch.group(1)!.isNotEmpty) {
                capturedTitle ??=
                    titleMatch.group(1)!.replaceAll(' - YouTube', '').trim();
              }
              if (thumbMatch != null &&
                  thumbMatch.group(1)!.startsWith('http')) {
                capturedThumb ??= thumbMatch.group(1);
              }
              final matches = RegExp(
                r'https?://[^\s"\\]+\.(?:m3u8|mp4|webm)(?:\?[^\s"\\]*)?',
                caseSensitive: false,
              ).allMatches(raw);
              for (final m in matches) {
                recordCandidate(m.group(0)!);
              }
            }
          } catch (_) {}
        }

        await triggerPlaybackAndMeta();
        playPollTimer ??= Timer.periodic(
          const Duration(seconds: 3),
          (_) => unawaited(triggerPlaybackAndMeta()),
        );
      },
    );

    try {
      await headless.run();
      return await completer.future;
    } finally {
      disposed = true;
      windowTimer.cancel();
      playPollTimer?.cancel();
      try {
        await headless.dispose();
      } catch (_) {}
    }
  }

  Future<({bool isMaster, double? durationSec})> _probeM3u8Info(
    String url,
    Map<String, String> headers,
  ) async {
    try {
      final res = await _probeDio.get<String>(
        url,
        options: Options(
          headers: headers,
          responseType: ResponseType.plain,
        ),
      );
      final body = res.data ?? '';
      if (body.contains('#EXT-X-STREAM-INF')) {
        // Resolve the highest-bandwidth variant so we also know the real
        // duration of this master playlist (rejecting 30s preview masters!).
        final masterUri = Uri.parse(url);
        final lines = body.split(RegExp(r'\r?\n'));
        String? bestVariant;
        var bestBw = -1;
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i].trim();
          if (line.startsWith('#EXT-X-STREAM-INF')) {
            final bw = int.tryParse(
                  RegExp(r'BANDWIDTH=(\d+)').firstMatch(line)?.group(1) ?? '',
                ) ??
                0;
            final next = i + 1 < lines.length ? lines[i + 1].trim() : '';
            if (next.isNotEmpty && !next.startsWith('#') && bw >= bestBw) {
              bestBw = bw;
              bestVariant = masterUri.resolve(next).toString();
            }
          }
        }
        double? variantDur;
        if (bestVariant != null) {
          final vInfo = await _probeM3u8Info(bestVariant, headers);
          variantDur = vInfo.durationSec;
        }
        return (isMaster: true, durationSec: variantDur);
      }
      var totalSec = 0.0;
      for (final m in RegExp(r'#EXTINF:([\d.]+)').allMatches(body)) {
        totalSec += double.tryParse(m.group(1)!) ?? 0.0;
      }
      return (isMaster: false, durationSec: totalSec > 0 ? totalSec : null);
    } catch (_) {
      return (isMaster: false, durationSec: null);
    }
  }

  Future<int?> _probeContentLength(
    String url,
    Map<String, String> headers,
  ) async {
    try {
      final head = await _probeDio.head<dynamic>(
        url,
        options: Options(headers: headers),
      );
      final len = int.tryParse(head.headers.value('content-length') ?? '');
      if (len != null && len > 0) return len;
    } catch (_) {}

    try {
      final range = await _probeDio.get<List<int>>(
        url,
        options: Options(
          headers: {...headers, 'Range': 'bytes=0-0'},
          responseType: ResponseType.bytes,
        ),
      );
      final cr = range.headers.value('content-range');
      if (cr != null) {
        final m = RegExp(r'/(\d+)$').firstMatch(cr);
        if (m != null) return int.tryParse(m.group(1)!);
      }
    } catch (_) {}

    return null;
  }

  static String? _originFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) return null;
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
  }

  static bool _matchesMediaPattern(String lower) {
    final pathOnly = lower.split('?').first;
    return pathOnly.endsWith('.mp4') ||
        pathOnly.endsWith('.m3u8') ||
        pathOnly.endsWith('.webm') ||
        lower.contains('.mp4?') ||
        lower.contains('.m3u8?') ||
        lower.contains('.webm?') ||
        lower.contains('googlevideo.com/videoplayback');
  }

  static bool _isIgnoredPreviewOrAsset(String lower) {
    if (lower.contains('preview') ||
        lower.contains('trailer') ||
        lower.contains('teaser') ||
        lower.contains('sample') ||
        lower.contains('thumb') ||
        lower.contains('poster') ||
        lower.contains('sprite') ||
        lower.contains('/promo/') ||
        lower.contains('_promo')) {
      return true;
    }
    final pathOnly = lower.split('?').first;
    return pathOnly.endsWith('.vtt') ||
        pathOnly.endsWith('.js') ||
        pathOnly.endsWith('.css') ||
        pathOnly.endsWith('.png') ||
        pathOnly.endsWith('.jpg') ||
        pathOnly.endsWith('.jpeg') ||
        pathOnly.endsWith('.webp') ||
        pathOnly.endsWith('.gif') ||
        pathOnly.endsWith('.svg') ||
        pathOnly.endsWith('.woff') ||
        pathOnly.endsWith('.woff2') ||
        pathOnly.endsWith('.ico');
  }

  static String _stripRangeParams(Uri uri) {
    final params = Map<String, String>.from(uri.queryParameters);
    params.remove('range');
    params.remove('rn');
    params.remove('rbuf');
    return uri.replace(queryParameters: params).toString();
  }
}
