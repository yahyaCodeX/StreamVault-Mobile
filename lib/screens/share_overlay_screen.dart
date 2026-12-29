import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/media_info.dart';
import '../models/quality_option.dart';
import '../providers/app_providers.dart';
import '../providers/downloads_provider.dart';
import '../providers/settings_provider.dart';
import '../services/extractor_service.dart';
import '../theme/app_theme.dart';
import '../utils/url_validator.dart';
import '../widgets/format_picker_sheet.dart';
import '../widgets/glass_card.dart';
import '../widgets/media_thumbnail.dart';
import '../widgets/shimmer_box.dart';

/// Transparent floating overlay launched by `ShareOverlayActivity` when the user
/// shares a link to StreamVault Mobile from YouTube, Chrome, Vimeo, etc.
class ShareOverlayScreen extends ConsumerStatefulWidget {
  const ShareOverlayScreen({super.key});

  @override
  ConsumerState<ShareOverlayScreen> createState() => _ShareOverlayScreenState();
}

class _ShareOverlayScreenState extends ConsumerState<ShareOverlayScreen> {
  StreamSubscription<String>? _shareSub;
  String? _currentUrl;
  String? _lastFetchedUrl;
  bool _hasHandledInitialShare = false;
  bool _isSubmitting = false;
  bool _isLoading = true;
  String? _error;
  MediaInfo? _mediaInfo;
  ({String title, String author, String? thumbnailUrl})? _quickPreview;
  String? _confirmationBanner;

  @override
  void initState() {
    super.initState();
    _initShare();
  }

  Future<void> _initShare() async {
    final shareService = ref.read(shareIntentServiceProvider);
    _shareSub = shareService.onSharedUrl.listen((url) {
      _hasHandledInitialShare = true;
      unawaited(_fetchSharedUrl(url));
    });

    var res = await shareService.initializeWithDebug();
    if (!_hasHandledInitialShare &&
        res.url == null &&
        (res.rawText == null || res.rawText!.trim().isEmpty)) {
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (!mounted || _hasHandledInitialShare) return;
      res = await shareService.initializeWithDebug();
    }
    if (!mounted || _hasHandledInitialShare) return;
    if (res.url != null) {
      _hasHandledInitialShare = true;
      await _fetchSharedUrl(res.url!);
    } else {
      final raw = res.rawText?.trim() ?? '';
      final debugDetail = raw.isEmpty
          ? 'Received empty share intent.'
          : 'No valid link found in shared text: '
              '"${raw.length > 90 ? '${raw.substring(0, 90)}...' : raw}"';
      setState(() {
        _isLoading = false;
        _error = debugDetail;
      });
    }
  }

  Future<void> _fetchSharedUrl(String url) async {
    if (!mounted) return;
    if (_lastFetchedUrl == url) return;
    _lastFetchedUrl = url;
    final validation = UrlValidator.validate(url);
    if (!validation.isValid) {
      setState(() {
        _currentUrl = url;
        _isLoading = false;
        _mediaInfo = null;
        _error = validation.error ?? 'Unsupported or invalid URL.';
      });
      return;
    }

    final isYouTube = validation.sourceType == MediaSourceType.youtube;
    setState(() {
      _currentUrl = url;
      _isLoading = true;
      _error = null;
      _mediaInfo = null;
      _quickPreview = null;
      _confirmationBanner = null;
    });

    final extractor = ref.read(extractorServiceProvider);
    if (isYouTube) {
      final preview = await extractor.fetchYouTubeQuickPreview(url);
      if (!mounted || _currentUrl != url) return;
      if (preview != null) {
        setState(() {
          _isLoading = false;
          _quickPreview = preview;
        });
        return;
      }
    }

    await _loadFullFormats(url);
  }

  Future<void> _loadFullFormats(String url) async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final info = await ref.read(extractorServiceProvider).extract(url);
      if (!mounted || _currentUrl != url) return;
      setState(() {
        _isLoading = false;
        _mediaInfo = info;
      });
    } on ExtractorException catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _enqueueQuickPreset({
    required MediaMode mode,
    required String format,
    required QualityOption quality,
  }) async {
    final url = _currentUrl;
    final preview = _quickPreview;
    if (_isSubmitting || url == null || preview == null) return;
    final info = MediaInfo(
      url: url,
      title: preview.title,
      author: preview.author,
      source: MediaSourceType.youtube,
      extractorLabel: 'Ready',
      thumbnailUrl: preview.thumbnailUrl,
      isNonDrm: true,
      videoQualities: mode == MediaMode.video ? [quality] : const [],
      audioQualities: mode == MediaMode.audio ? [quality] : const [],
    );
    await _onFormatSelected(
      FormatPickerSelection(
        mode: mode,
        format: format,
        quality: quality,
        buttonLabel: '$format · ${quality.label}',
      ),
      overrideInfo: info,
    );
  }

  Future<void> _onFormatSelected(
    FormatPickerSelection selection, {
    MediaInfo? overrideInfo,
  }) async {
    if (_isSubmitting) return;
    final info = overrideInfo ?? _mediaInfo;
    if (info == null) return;
    _isSubmitting = true;

    HapticFeedback.lightImpact();

    try {
      await ref.read(downloadsProvider.notifier).enqueueAndPersistOnly(
            mediaInfo: info,
            mode: selection.mode,
            format: selection.format,
            quality: selection.quality,
          );
      await ref.read(shareIntentServiceProvider).enqueueInMainApp();

      if (!mounted) return;
      setState(() {
        _confirmationBanner =
            'Queued in StreamVault · ${selection.format} ${selection.quality.label}';
      });

      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (mounted) {
        await ref.read(shareIntentServiceProvider).closeOverlay();
      }
    } finally {
      _isSubmitting = false;
    }
  }

  Future<void> _dismiss() async {
    await ref.read(shareIntentServiceProvider).closeOverlay();
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // Tap outside to dismiss scrim
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _dismiss,
              child: const SizedBox.expand(),
            ),
          ),

          // Bottom sheet container
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              top: false,
              child: _confirmationBanner != null
                  ? _buildConfirmationPill(theme, isDark)
                  : _mediaInfo != null
                      ? FormatPickerSheet(
                          info: _mediaInfo!,
                          initialVideoContainer: settings.defaultVideoContainer,
                          initialAudioContainer: settings.defaultAudioContainer,
                          onSelected: _onFormatSelected,
                          onClose: _dismiss,
                        )
                      : _buildStatusSheet(theme, isDark),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusSheet(ThemeData theme, bool isDark) {
    final sheetBg = isDark ? AppColors.darkSecondaryBg : AppColors.lightSurface;
    final borderColor = isDark ? AppColors.darkBorder : AppColors.lightBorder;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: borderColor, width: 1)),
      ),
      child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      gradient: AppColors.brandGradientVertical,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(
                      Icons.download_for_offline_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _isLoading
                          ? 'Fetching media...'
                          : (_quickPreview != null
                              ? 'Quick Download'
                              : 'Could not fetch link'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _dismiss,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              if (_currentUrl != null) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _currentUrl!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.mono(
                      context,
                      fontSize: 11.5,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (_quickPreview != null && (_isLoading || _error == null)) ...[
                Row(
                  children: [
                    SizedBox(
                      width: 96,
                      child: MediaThumbnail(
                        thumbnailUrl: _quickPreview!.thumbnailUrl,
                        source: MediaSourceType.youtube,
                        borderRadius: 10,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _quickPreview!.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _quickPreview!.author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              if (_isLoading) ...[
                const Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ShimmerBox(width: 68, height: 32, borderRadius: 10),
                    ShimmerBox(width: 74, height: 32, borderRadius: 10),
                    ShimmerBox(width: 66, height: 32, borderRadius: 10),
                    ShimmerBox(width: 82, height: 32, borderRadius: 10),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Loading qualities...',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ] else if (_quickPreview != null && _error == null) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _QuickPresetChip(
                      label: 'MP3 · 128 kbps',
                      icon: Icons.audiotrack_rounded,
                      onTap: () => _enqueueQuickPreset(
                        mode: MediaMode.audio,
                        format: 'MP3',
                        quality: const QualityOption(
                          id: 'preset_mp3_128',
                          label: '128 kbps',
                          resolution: '128 kbps',
                          bitrateKbps: 128,
                          targetBitrateKbps: 128,
                          isAudioOnly: true,
                        ),
                      ),
                    ),
                    _QuickPresetChip(
                      label: 'MP4 · 360p',
                      icon: Icons.videocam_rounded,
                      onTap: () => _enqueueQuickPreset(
                        mode: MediaMode.video,
                        format: 'MP4',
                        quality: const QualityOption(
                          id: 'preset_mp4_360',
                          label: '360p',
                          resolution: '640×360',
                          height: 360,
                          containerHint: 'MP4',
                        ),
                      ),
                    ),
                    _QuickPresetChip(
                      label: 'MP4 · 720p',
                      icon: Icons.hd_rounded,
                      onTap: () => _enqueueQuickPreset(
                        mode: MediaMode.video,
                        format: 'MP4',
                        quality: const QualityOption(
                          id: 'preset_mp4_720',
                          label: '720p',
                          resolution: '1280×720',
                          height: 720,
                          containerHint: 'MP4',
                        ),
                      ),
                    ),
                    _QuickPresetChip(
                      label: 'MP4 · 1080p',
                      icon: Icons.high_quality_rounded,
                      onTap: () => _enqueueQuickPreset(
                        mode: MediaMode.video,
                        format: 'MP4',
                        quality: const QualityOption(
                          id: 'preset_mp4_1080',
                          label: '1080p',
                          resolution: '1920×1080',
                          height: 1080,
                          containerHint: 'MP4',
                          isBest: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _currentUrl == null
                        ? null
                        : () => _loadFullFormats(_currentUrl!),
                    icon: const Icon(Icons.tune_rounded, size: 16),
                    label: const Text('Show all formats'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
              ] else if (_error != null) ...[
                GlassCard(
                  borderColor: AppColors.rose.withValues(alpha: 0.45),
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: AppColors.rose,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _error!,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    if (_currentUrl != null)
                      Expanded(
                        child: GradientButton(
                          label: 'Retry',
                          icon: Icons.refresh_rounded,
                          height: 46,
                          onPressed: () {
                            _lastFetchedUrl = null;
                            _fetchSharedUrl(_currentUrl!);
                          },
                        ),
                      ),
                    if (_currentUrl != null) const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: _dismiss,
                        child: const Text('Close'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
    );
  }

  Widget _buildConfirmationPill(ThemeData theme, bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: isDark
              ? AppColors.darkBg.withValues(alpha: 0.94)
              : AppColors.lightSurface.withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: AppColors.emerald.withValues(alpha: 0.65),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.emerald.withValues(alpha: 0.25),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.check_circle_rounded,
              color: AppColors.emerald,
              size: 22,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                _confirmationBanner!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickPresetChip extends StatelessWidget {
  const _QuickPresetChip({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? AppColors.lavender : AppColors.lightPrimary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkInput : AppColors.lightElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: accent.withValues(alpha: isDark ? 0.30 : 0.22),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: accent),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
