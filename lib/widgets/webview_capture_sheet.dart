import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../services/webview_extractor_service.dart';
import '../theme/app_theme.dart';

/// Visible in-app WebView bottom sheet shown when headless extraction only
/// finds a small preview/trailer (< 15 MB). Auto-clicks Play and closes
/// automatically as soon as a `.m3u8` or >= 15 MB video stream is intercepted.
class WebViewCaptureSheet extends StatefulWidget {
  const WebViewCaptureSheet({
    super.key,
    required this.pageUrl,
    this.expectedPageDuration,
  });

  final String pageUrl;
  final Duration? expectedPageDuration;

  static Future<WebViewExtractionResult?> show(
    BuildContext context, {
    required String pageUrl,
    Duration? expectedPageDuration,
  }) {
    return showModalBottomSheet<WebViewExtractionResult>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => WebViewCaptureSheet(
        pageUrl: pageUrl,
        expectedPageDuration: expectedPageDuration,
      ),
    );
  }

  @override
  State<WebViewCaptureSheet> createState() => _WebViewCaptureSheetState();
}

class _WebViewCaptureSheetState extends State<WebViewCaptureSheet> {
  static const int _minFullVideoBytes = 15 * 1024 * 1024; // 15 MB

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
    })();
  ''';

  final Dio _probeDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 6),
      followRedirects: true,
      maxRedirects: 10,
    ),
  );

  final Set<String> _seenUrls = {};
  String? _pageTitle;
  String? _pageThumb;
  Duration? _pageDuration;
  String _statusText = 'Loading page… tap Play on the video if needed.';
  double _loadProgress = 0;
  bool _completed = false;
  InAppWebViewController? _controller;
  Timer? _fallbackFinishTimer;
  Timer? _maxWaitTimer;
  Timer? _autoPlayTimer;
  String? _bestFallbackM3u8;
  Map<String, String> _bestFallbackHeaders = {};
  double _bestFallbackDurSec = 0;

  @override
  void initState() {
    super.initState();
    _pageDuration = widget.expectedPageDuration;
    _maxWaitTimer = Timer(const Duration(seconds: 30), () {
      if (!_completed && mounted && _bestFallbackM3u8 != null) {
        unawaited(
          _finishWith(
            _bestFallbackM3u8!,
            _bestFallbackHeaders,
            duration: _pageDuration,
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    _fallbackFinishTimer?.cancel();
    _maxWaitTimer?.cancel();
    _autoPlayTimer?.cancel();
    _probeDio.close(force: true);
    super.dispose();
  }

  Future<Map<String, String>> _buildMergedHeaders(
    Map<String, String> captured,
  ) async {
    final origin = _originFromUrl(widget.pageUrl);
    final merged = <String, String>{
      'User-Agent': WebViewExtractorService.mobileChromeUserAgent,
      'Referer': widget.pageUrl,
      if (origin != null) 'Origin': origin,
      ...captured,
    };

    try {
      final cookies = await CookieManager.instance().getCookies(
        url: WebUri(widget.pageUrl),
      );
      if (cookies.isNotEmpty) {
        final cookieStr =
            cookies.map((c) => '${c.name}=${c.value}').join('; ');
        if (cookieStr.isNotEmpty) {
          merged['Cookie'] = cookieStr;
        }
      }
    } catch (_) {}

    return merged;
  }

  void _handleInterceptedUrl(String rawUrl, Map<String, String>? reqHeaders) {
    if (_completed || !mounted) return;
    final lower = rawUrl.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) return;
    if (_isIgnoredUrl(lower)) return;
    if (!_isMediaUrl(lower)) return;
    if (_seenUrls.contains(rawUrl)) return;
    _seenUrls.add(rawUrl);

    final headers = <String, String>{};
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
          headers[entry.key] = entry.value;
        }
      }
    }

    unawaited(_evaluateCandidate(rawUrl, headers));
  }

  Future<void> _evaluateCandidate(
    String url,
    Map<String, String> reqHeaders,
  ) async {
    if (_completed || !mounted) return;
    final isHls = url.toLowerCase().contains('.m3u8');

    if (isHls) {
      final merged = await _buildMergedHeaders(reqHeaders);
      final info = await _probeM3u8Info(url, merged);
      if (_completed || !mounted) return;

      final durSec = info.durationSec;
      final pageDurSec = _pageDuration?.inSeconds.toDouble();
      final isPreviewByDuration = durSec != null &&
          (durSec < 60 ||
              (pageDurSec != null &&
                  pageDurSec >= 90 &&
                  durSec < pageDurSec * 0.5));

      if (isPreviewByDuration) {
        // Ignore short preview/teaser playlists (< 60s or < 50% of page duration)
        // and keep the WebView open waiting for the full stream after Play.
        if (mounted) {
          setState(() {
            _statusText =
                'Preview (${durSec.round()}s) skipped — tap Play for full video.';
          });
        }
        return;
      }

      if (durSec != null && durSec >= 60) {
        if (_pageDuration == null || durSec > _pageDuration!.inSeconds) {
          _pageDuration = Duration(seconds: durSec.round());
        }
      }

      if (info.isMaster) {
        // Full-length master playlist (#EXT-X-STREAM-INF) found: finish immediately.
        await _finishWith(url, reqHeaders, duration: _pageDuration);
        return;
      }

      // Non-master full-length playlist (>= 60s): hold briefly in case a master
      // playlist fires right after, then finish.
      if ((durSec ?? 0) >= _bestFallbackDurSec) {
        _bestFallbackM3u8 = url;
        _bestFallbackHeaders = reqHeaders;
        _bestFallbackDurSec = durSec ?? 0;
      }
      _fallbackFinishTimer ??= Timer(const Duration(seconds: 6), () {
        if (!_completed && mounted && _bestFallbackM3u8 != null) {
          unawaited(
            _finishWith(
              _bestFallbackM3u8!,
              _bestFallbackHeaders,
              duration: _pageDuration,
            ),
          );
        }
      });
      return;
    }

    final merged = await _buildMergedHeaders(reqHeaders);
    final size = await _probeContentLength(url, merged);
    if (_completed || !mounted) return;

    if (size != null && size >= _minFullVideoBytes) {
      await _finishWith(url, reqHeaders, duration: _pageDuration);
    } else if (mounted) {
      setState(() {
        _statusText = 'Preview skipped — tap Play on the full video.';
      });
    }
  }

  Future<({bool isMaster, double? durationSec})> _probeM3u8Info(
    String url,
    Map<String, String> headers,
  ) async {
    try {
      final res = await _probeDio.get<String>(
        url,
        options: Options(headers: headers, responseType: ResponseType.plain),
      );
      final body = res.data ?? '';
      if (body.contains('#EXT-X-STREAM-INF')) {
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

  Future<void> _finishWith(
    String url,
    Map<String, String> reqHeaders, {
    Duration? duration,
  }) async {
    if (_completed || !mounted) return;
    _completed = true;
    _fallbackFinishTimer?.cancel();
    _maxWaitTimer?.cancel();
    final headers = await _buildMergedHeaders(reqHeaders);
    if (!mounted) return;
    Navigator.of(context).pop(
      WebViewExtractionResult(
        videoUrl: url,
        title: _pageTitle,
        thumbnailUrl: _pageThumb,
        duration: duration ?? _pageDuration,
        headers: headers,
      ),
    );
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

  Future<void> _injectAutoPlayAndExtractMeta(
    InAppWebViewController controller,
  ) async {
    if (_completed || !mounted) return;
    try {
      final raw = await controller.evaluateJavascript(
        source: '''
          (function() {
            var t = document.title || '';
            var og = document.querySelector('meta[property="og:image"]');
            var thumb = og ? og.getAttribute('content') : '';
            var btns = document.querySelectorAll(
              'button, a, [role="button"], .play-btn, .vjs-big-play-button, .mgp_playButton, .jw-icon-display, [class*="play"]'
            );
            for (var i = 0; i < Math.min(btns.length, 20); i++) {
              var el = btns[i];
              var lbl = ((el.innerText || '') + ' ' + (el.className || '') + ' ' + (el.getAttribute('aria-label') || '')).toLowerCase();
              if (lbl.indexOf('play') !== -1 ||
                  lbl.indexOf('enter') !== -1 ||
                  lbl.indexOf('18') !== -1 ||
                  lbl.indexOf('agree') !== -1 ||
                  lbl.indexOf('continue') !== -1 ||
                  lbl.indexOf('confirm') !== -1) {
                try { el.click(); } catch(e) {}
              }
            }
            var vids = document.querySelectorAll('video');
            var maxDur = 0;
            for (var j = 0; j < vids.length; j++) {
              if (vids[j].duration && isFinite(vids[j].duration) && vids[j].duration > maxDur) {
                maxDur = Math.round(vids[j].duration);
              }
              try { vids[j].muted = true; if (vids[j].play) vids[j].play(); } catch(e) {}
            }
            return JSON.stringify({ title: t, thumb: thumb, dur: maxDur });
          })();
        ''',
      );
      if (raw is String && raw.isNotEmpty) {
        final titleMatch =
            RegExp(r'"title"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(raw);
        final thumbMatch =
            RegExp(r'"thumb"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(raw);
        final durMatch = RegExp(r'"dur"\s*:\s*(\d+)').firstMatch(raw);
        if (durMatch != null) {
          final sec = int.tryParse(durMatch.group(1)!) ?? 0;
          if (sec > 0 &&
              (_pageDuration == null || sec > _pageDuration!.inSeconds)) {
            _pageDuration = Duration(seconds: sec);
          }
        }
        if (titleMatch != null && titleMatch.group(1)!.isNotEmpty) {
          _pageTitle ??= titleMatch.group(1);
        }
        if (thumbMatch != null && thumbMatch.group(1)!.startsWith('http')) {
          _pageThumb ??= thumbMatch.group(1);
        }
      }
    } catch (_) {}
  }

  static String? _originFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) return null;
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
  }

  static bool _isMediaUrl(String lower) {
    final pathOnly = lower.split('?').first;
    return pathOnly.endsWith('.m3u8') ||
        pathOnly.endsWith('.mp4') ||
        pathOnly.endsWith('.webm') ||
        lower.contains('.m3u8?') ||
        lower.contains('.mp4?') ||
        lower.contains('.webm?');
  }

  static bool _isIgnoredUrl(String lower) {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final sheetBg = isDark ? AppColors.darkSecondaryBg : AppColors.lightSurface;
    final borderColor = isDark ? AppColors.darkBorder : AppColors.lightBorder;

    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: borderColor)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 8),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
            child: Row(
              children: [
                Icon(
                  Icons.play_circle_outline_rounded,
                  color: isDark ? AppColors.lavender : AppColors.lightPrimary,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tap Play to capture full video',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        _statusText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Reload',
                  onPressed: () => _controller?.reload(),
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          if (_loadProgress > 0 && _loadProgress < 1)
            LinearProgressIndicator(value: _loadProgress, minHeight: 2),
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(
                url: WebUri(widget.pageUrl),
                headers: const {
                  'User-Agent': WebViewExtractorService.mobileChromeUserAgent,
                },
              ),
              initialUserScripts: UnmodifiableListView<UserScript>([
                UserScript(
                  source: _stealthJs,
                  injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                  forMainFrameOnly: false,
                ),
              ]),
              initialSettings: InAppWebViewSettings(
                userAgent: WebViewExtractorService.mobileChromeUserAgent,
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
              onWebViewCreated: (c) => _controller = c,
              onProgressChanged: (_, p) {
                if (mounted) setState(() => _loadProgress = p / 100.0);
              },
              shouldInterceptRequest: (_, request) async {
                _handleInterceptedUrl(
                  request.url.toString(),
                  request.headers,
                );
                return null;
              },
              onLoadResource: (_, resource) {
                if (resource.url != null) {
                  _handleInterceptedUrl(resource.url.toString(), null);
                }
              },
              onLoadStop: (controller, _) async {
                if (_completed || !mounted) return;
                await _injectAutoPlayAndExtractMeta(controller);
                _autoPlayTimer ??= Timer.periodic(
                  const Duration(milliseconds: 2500),
                  (timer) {
                    if (_completed || !mounted || timer.tick >= 6) {
                      timer.cancel();
                      return;
                    }
                    unawaited(_injectAutoPlayAndExtractMeta(controller));
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
