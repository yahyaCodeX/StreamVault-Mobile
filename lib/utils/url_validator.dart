import '../models/quality_option.dart';

class UrlValidationResult {
  const UrlValidationResult({
    required this.isValid,
    this.error,
    this.uri,
    this.sourceType,
  });

  final bool isValid;
  final String? error;
  final Uri? uri;
  final MediaSourceType? sourceType;
}

/// Validates URLs and blocks unsafe schemes or private/loopback addresses.
class UrlValidator {
  UrlValidator._();

  static UrlValidationResult validate(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const UrlValidationResult(
        isValid: false,
        error: 'Please paste a public video or stream URL.',
      );
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      return const UrlValidationResult(
        isValid: false,
        error: 'Invalid URL format. Include https:// or http://',
      );
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      return UrlValidationResult(
        isValid: false,
        error: 'Unsupported URL scheme "$scheme". Only http and https are allowed.',
      );
    }

    final host = uri.host.toLowerCase();
    if (_isPrivateOrLoopbackHost(host)) {
      return const UrlValidationResult(
        isValid: false,
        error: 'Private, local, or loopback URLs are blocked for safety.',
      );
    }

    final source = detectSource(uri);
    return UrlValidationResult(
      isValid: true,
      uri: uri,
      sourceType: source,
    );
  }

  static MediaSourceType detectSource(Uri uri) {
    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();

    if (host == 'youtube.com' ||
        host.endsWith('.youtube.com') ||
        host == 'youtu.be' ||
        host == 'youtube-nocookie.com' ||
        host.endsWith('.youtube-nocookie.com')) {
      return MediaSourceType.youtube;
    }

    if (host == 'vimeo.com' ||
        host.endsWith('.vimeo.com') ||
        host == 'player.vimeo.com') {
      return MediaSourceType.vimeo;
    }

    if (_matchesAnyHost(host, _socialHosts)) {
      return MediaSourceType.social;
    }

    if (path.endsWith('.m3u8') || uri.toString().toLowerCase().contains('.m3u8?')) {
      return MediaSourceType.hls;
    }

    return MediaSourceType.direct;
  }

  static const List<String> _socialHosts = [
    'instagram.com',
    'instagr.am',
    'tiktok.com',
    'vm.tiktok.com',
    'vt.tiktok.com',
    'facebook.com',
    'fb.watch',
    'fb.com',
    'twitter.com',
    'x.com',
    'reddit.com',
    'v.redd.it',
    'pinterest.com',
    'pin.it',
    'soundcloud.com',
  ];

  static bool isYtDlpSupported(Uri uri) {
    final host = uri.host.toLowerCase();
    if (host == 'youtube.com' ||
        host.endsWith('.youtube.com') ||
        host == 'youtu.be' ||
        host == 'youtube-nocookie.com' ||
        host.endsWith('.youtube-nocookie.com')) {
      return true;
    }
    return _matchesAnyHost(host, _socialHosts);
  }

  static bool _matchesAnyHost(String host, List<String> domains) {
    for (final d in domains) {
      if (host == d || host.endsWith('.$d')) return true;
    }
    return false;
  }

  static bool isDirectMediaPath(Uri uri) {
    final path = uri.path.toLowerCase();
    return path.endsWith('.mp4') ||
        path.endsWith('.webm') ||
        path.endsWith('.mkv') ||
        path.endsWith('.mov') ||
        path.endsWith('.mp3') ||
        path.endsWith('.m4a') ||
        path.endsWith('.aac') ||
        path.endsWith('.ogg') ||
        path.endsWith('.wav');
  }

  static bool _isPrivateOrLoopbackHost(String host) {
    if (host == 'localhost' ||
        host == '::1' ||
        host == '[::1]' ||
        host.endsWith('.local') ||
        host.endsWith('.internal')) {
      return true;
    }

    final ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');
    final match = ipv4.firstMatch(host);
    if (match != null) {
      final a = int.tryParse(match.group(1)!) ?? -1;
      final b = int.tryParse(match.group(2)!) ?? -1;
      if (a == 127) return true; // Loopback
      if (a == 10) return true; // RFC1918
      if (a == 0) return true; // Unspecified
      if (a == 169 && b == 254) return true; // Link-local
      if (a == 172 && b >= 16 && b <= 31) return true; // RFC1918
      if (a == 192 && b == 168) return true; // RFC1918
    }

    return false;
  }
}
