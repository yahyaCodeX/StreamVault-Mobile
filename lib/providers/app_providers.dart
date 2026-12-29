import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/download_service.dart';
import '../services/extractor_service.dart';
import '../services/ffmpeg_service.dart';
import '../services/prefs_service.dart';
import '../services/share_intent_service.dart';
import '../services/storage_service.dart';
import '../services/webview_extractor_service.dart';
import '../services/ytdlp_service.dart';

final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('sharedPreferencesProvider must be overridden'),
);

final prefsServiceProvider = Provider<PrefsService>(
  (ref) => PrefsService(ref.watch(sharedPreferencesProvider)),
);

final storageServiceProvider = Provider<StorageService>(
  (ref) => StorageService(),
);

final ffmpegServiceProvider = Provider<FfmpegService>(
  (ref) => FfmpegService(),
);

final webViewExtractorServiceProvider = Provider<WebViewExtractorService>(
  (ref) => WebViewExtractorService(),
);

final ytdlpServiceProvider = Provider<YtDlpService>(
  (ref) => YtDlpService(),
);

final extractorServiceProvider = Provider<ExtractorService>(
  (ref) => ExtractorService(
    webViewExtractor: ref.watch(webViewExtractorServiceProvider),
  ),
);

final downloadServiceProvider = Provider<DownloadService>(
  (ref) => DownloadService(
    extractorService: ref.watch(extractorServiceProvider),
    ffmpegService: ref.watch(ffmpegServiceProvider),
    storageService: ref.watch(storageServiceProvider),
    ytDlpService: ref.watch(ytdlpServiceProvider),
  ),
);

final shareIntentServiceProvider = Provider<ShareIntentService>((ref) {
  final service = ShareIntentService();
  ref.onDispose(service.dispose);
  return service;
});
