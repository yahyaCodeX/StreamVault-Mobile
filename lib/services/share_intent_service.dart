import 'dart:async';

import 'package:flutter/services.dart';

/// Bridges Android `Intent.ACTION_SEND` (`text/plain`) from `MainActivity` /
/// `ShareOverlayActivity` into Flutter for cold starts and warm (`onNewIntent`) shares.
class ShareIntentService {
  ShareIntentService();

  static const MethodChannel _channel = MethodChannel('com.streamvault.mobile/share');

  static final List<RegExp> _urlPatterns = [
    RegExp(r'https?://\S+', caseSensitive: false),
    RegExp(r'(?:www\.|m\.)?youtu\.be/[A-Za-z0-9_-]+(?:\?\S*)?', caseSensitive: false),
    RegExp(
      r'(?:www\.|m\.)?youtube\.com/(?:watch\?v=|shorts/|live/)[A-Za-z0-9_-]+(?:\S*)?',
      caseSensitive: false,
    ),
    RegExp(r'(?:www\.|vm\.|vt\.)?tiktok\.com/\S+', caseSensitive: false),
  ];

  final StreamController<String> _sharedUrlController =
      StreamController<String>.broadcast();
  final StreamController<void> _queueSyncController =
      StreamController<void>.broadcast();

  bool _initialized = false;

  /// Broadcast stream of extracted `http://` / `https://` URLs received while
  /// the app is already running (warm start).
  Stream<String> get onSharedUrl => _sharedUrlController.stream;

  /// Broadcast stream fired when `ShareOverlayActivity` persists a new job
  /// and asks `MainActivity` to pick up the queue.
  Stream<void> get onQueueSync => _queueSyncController.stream;

  /// Registers the MethodChannel handler for warm-start shares and returns
  /// the initial shared URL if the app was cold-launched via Android Share.
  Future<String?> initialize() async {
    final res = await initializeWithDebug();
    return res.url;
  }

  /// Same as [initialize], but also returns the raw shared text for diagnostics
  /// when no valid URL could be extracted.
  Future<({String? url, String? rawText})> initializeWithDebug() async {
    if (!_initialized) {
      _channel.setMethodCallHandler(_handleMethodCall);
      _initialized = true;
    }

    try {
      final raw = await _channel.invokeMethod<String>('getInitialSharedText');
      return (url: extractFirstUrl(raw), rawText: raw);
    } on PlatformException {
      return (url: null, rawText: null);
    } on MissingPluginException {
      return (url: null, rawText: null);
    }
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'onSharedText') {
      final raw = call.arguments as String?;
      final extracted = extractFirstUrl(raw);
      if (extracted != null) {
        _sharedUrlController.add(extracted);
      }
    } else if (call.method == 'onQueueSync') {
      _queueSyncController.add(null);
    }
    return null;
  }

  /// Extracts the first valid URL from mixed shared text/titles/Unicode/emoji,
  /// strips trailing punctuation, and prepends `https://` if missing.
  static String? extractFirstUrl(String? rawText) {
    if (rawText == null || rawText.trim().isEmpty) return null;

    for (final pattern in _urlPatterns) {
      final match = pattern.firstMatch(rawText);
      if (match == null) continue;

      var candidate = match.group(0)!.trim();
      candidate = candidate.replaceFirst(
        RegExp(r'''(?:[).,;!?"'>\]]|[^\x20-\x7E])+$'''),
        '',
      );

      if (!candidate.toLowerCase().startsWith('http://') &&
          !candidate.toLowerCase().startsWith('https://')) {
        candidate = 'https://$candidate';
      }

      final uri = Uri.tryParse(candidate);
      if (uri == null || !uri.hasScheme || !uri.hasAuthority) continue;
      final scheme = uri.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') continue;

      return candidate;
    }

    return null;
  }

  Future<void> enqueueInMainApp() async {
    try {
      await _channel.invokeMethod<bool>('enqueueInMainApp');
    } on PlatformException {
      // Ignore when not running inside ShareOverlayActivity.
    } on MissingPluginException {
      // Ignore on unsupported platforms.
    }
  }

  Future<void> closeOverlay() async {
    try {
      await _channel.invokeMethod<void>('closeOverlay');
    } on PlatformException {
      // Ignore when not running inside ShareOverlayActivity.
    } on MissingPluginException {
      // Ignore on unsupported platforms.
    }
  }

  void dispose() {
    _sharedUrlController.close();
    _queueSyncController.close();
  }
}
