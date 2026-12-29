import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/media_info.dart';
import '../models/quality_option.dart';
import '../providers/downloads_provider.dart';
import '../providers/media_provider.dart';
import '../providers/settings_provider.dart';
import '../services/share_intent_service.dart';
import '../theme/app_theme.dart';
import '../utils/url_validator.dart';
import '../widgets/app_toast.dart';
import '../widgets/clapperboard_graphic.dart';
import '../widgets/developer_footer.dart';
import '../widgets/format_picker_sheet.dart';
import '../widgets/glass_card.dart';
import '../widgets/preview_card.dart';
import '../widgets/quality_grid.dart';
import '../widgets/skeleton_loader.dart';

class DownloaderScreen extends ConsumerStatefulWidget {
  const DownloaderScreen({super.key, required this.onQueued});

  final VoidCallback onQueued;

  @override
  ConsumerState<DownloaderScreen> createState() => _DownloaderScreenState();
}

class _DownloaderScreenState extends ConsumerState<DownloaderScreen>
    with WidgetsBindingObserver {
  final TextEditingController _urlController = TextEditingController();
  bool _sheetOpen = false;
  bool _isFetching = false;
  bool _isStartingDownload = false;
  String? _clipboardUrl;
  MediaSourceType? _clipboardSource;
  String? _dismissedClipboardUrl;
  String? _lastAutoFetchedUrl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final currentUrl = ref.read(mediaSelectionProvider).url;
    if (currentUrl.isNotEmpty) {
      _urlController.text = currentUrl;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkClipboard());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkClipboard();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _checkClipboard() async {
    try {
      final mediaState = ref.read(mediaSelectionProvider);
      if (mediaState.isLoading) return;

      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final extracted = ShareIntentService.extractFirstUrl(data?.text);
      if (extracted == null) return;

      final validation = UrlValidator.validate(extracted);
      if (!validation.isValid || validation.sourceType == null) return;

      final currentUrl = _urlController.text.trim();
      final loadedUrl = mediaState.url.trim();
      if (extracted == _lastAutoFetchedUrl ||
          extracted == _dismissedClipboardUrl ||
          extracted == currentUrl ||
          extracted == loadedUrl) {
        return;
      }

      if (!mounted) return;
      _lastAutoFetchedUrl = extracted;
      setState(() {
        _clipboardUrl = null;
        _clipboardSource = null;
      });
      _urlController.text = extracted;
      ref.read(mediaSelectionProvider.notifier).updateUrl(extracted);
      await _fetch();
    } catch (_) {
      // Clipboard access can be restricted in background; ignore quietly.
    }
  }

  Future<void> _fetchFromClipboardBanner() async {
    final url = _clipboardUrl;
    if (url == null) return;
    HapticFeedback.lightImpact();
    setState(() {
      _dismissedClipboardUrl = url;
      _clipboardUrl = null;
      _clipboardSource = null;
    });
    _urlController.text = url;
    ref.read(mediaSelectionProvider.notifier).updateUrl(url);
    await _fetch();
  }

  void _dismissClipboardBanner() {
    HapticFeedback.lightImpact();
    setState(() {
      _dismissedClipboardUrl = _clipboardUrl;
      _clipboardUrl = null;
      _clipboardSource = null;
    });
  }

  Future<void> _pasteFromClipboard() async {
    HapticFeedback.lightImpact();
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (mounted) {
        AppToast.show(context, 'Clipboard is empty.', type: ToastType.warning);
      }
      return;
    }

    _urlController.text = text;
    ref.read(mediaSelectionProvider.notifier).updateUrl(text);

    if (ref.read(settingsProvider).autoAnalyzeClipboard) {
      await _fetch();
    }
  }

  Future<void> _fetch() async {
    if (_isFetching || ref.read(mediaSelectionProvider).isLoading) return;
    _isFetching = true;
    HapticFeedback.lightImpact();
    FocusScope.of(context).unfocus();
    try {
      await ref
          .read(mediaSelectionProvider.notifier)
          .fetchMedia(_urlController.text);
    } finally {
      _isFetching = false;
    }
  }

  void _startDownload() {
    if (_isStartingDownload) return;
    final state = ref.read(mediaSelectionProvider);
    final info = state.mediaInfo;
    final quality = state.selectedQuality;
    if (info == null || quality == null) return;
    _isStartingDownload = true;

    HapticFeedback.lightImpact();
    ref.read(downloadsProvider.notifier).enqueue(
          mediaInfo: info,
          mode: state.mode,
          format: state.activeContainer,
          quality: quality,
        );

    AppToast.show(
      context,
      'Queued: ${state.activeContainer} · ${quality.label}',
      type: ToastType.success,
    );
    widget.onQueued();
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      _isStartingDownload = false;
    });
  }

  Future<void> _openFormatPicker(MediaInfo info) async {
    if (!mounted || _sheetOpen) return;
    _sheetOpen = true;
    try {
      final state = ref.read(mediaSelectionProvider);
      final selection = await FormatPickerSheet.show(
        context,
        info: info,
        initialMode: state.mode,
        initialVideoContainer: state.videoContainer,
        initialAudioContainer: state.audioContainer,
      );
      if (!mounted || selection == null) return;

      ref.read(downloadsProvider.notifier).enqueue(
            mediaInfo: info,
            mode: selection.mode,
            format: selection.format,
            quality: selection.quality,
          );

      AppToast.show(
        context,
        'Queued: ${selection.format} · ${selection.quality.label}',
        type: ToastType.success,
      );
      widget.onQueued();
    } finally {
      _sheetOpen = false;
    }
  }

  Future<void> _copySummary() async {
    final info = ref.read(mediaSelectionProvider).mediaInfo;
    if (info == null) return;
    await Clipboard.setData(ClipboardData(text: info.toSummaryInfo()));
    if (mounted) {
      AppToast.show(
        context,
        'Copied media info to clipboard.',
        type: ToastType.success,
      );
    }
  }

  void _clear() {
    HapticFeedback.lightImpact();
    _urlController.clear();
    ref.read(mediaSelectionProvider.notifier).clear();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(
      mediaSelectionProvider.select((s) => s.url),
      (_, next) {
        if (_urlController.text != next) {
          _urlController.value = TextEditingValue(
            text: next,
            selection: TextSelection.collapsed(offset: next.length),
          );
        }
      },
    );

    final state = ref.watch(mediaSelectionProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppColors.violet : AppColors.lightPrimary;
    final containers = state.mode == MediaMode.video
        ? const ['MP4', 'MKV', 'WEBM']
        : const ['MP3', 'M4A', 'AAC', 'OGG', 'WAV'];

    ref.listen<MediaSelectionState>(mediaSelectionProvider, (prev, next) {
      if (next.mediaInfo != null &&
          !next.isLoading &&
          prev?.mediaInfo != next.mediaInfo) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _openFormatPicker(next.mediaInfo!);
          }
        });
      }
    });

    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hPad = constraints.maxWidth > 600 ? 28.0 : 16.0;
          return ListView(
            padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 28),
            children: [
              Text(
                'Download your media',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Paste a video link to get started.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),

              if (_clipboardUrl != null) ...[
                _ClipboardQuickFetchBanner(
                  url: _clipboardUrl!,
                  source: _clipboardSource ?? MediaSourceType.direct,
                  onFetch: _fetchFromClipboardBanner,
                  onDismiss: _dismissClipboardBanner,
                ),
                const SizedBox(height: 12),
              ],

              // Primary pill URL input & full-width pill CTA
              GlassCard(
                borderRadius: 22,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _urlController,
                      onChanged: (v) =>
                          ref.read(mediaSelectionProvider.notifier).updateUrl(v),
                      onSubmitted: (_) => _fetch(),
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.search,
                      style: AppTheme.mono(context, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Paste video link',
                        filled: true,
                        fillColor: isDark
                            ? AppColors.darkInput
                            : AppColors.lightInput,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(
                            color: isDark
                                ? AppColors.darkBorder
                                : AppColors.lightBorder,
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(
                            color: isDark
                                ? AppColors.darkBorder
                                : AppColors.lightBorder,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(
                            color: isDark
                                ? AppColors.darkFocusBorder
                                : AppColors.lightPrimary,
                            width: 1.5,
                          ),
                        ),
                        prefixIcon: Icon(
                          Icons.link_rounded,
                          color: isDark
                              ? AppColors.lavender
                              : AppColors.lightPrimary,
                        ),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_urlController.text.isNotEmpty ||
                                state.mediaInfo != null)
                              IconButton(
                                tooltip: 'Clear',
                                onPressed: _clear,
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            IconButton(
                              tooltip: 'Paste',
                              onPressed: _pasteFromClipboard,
                              icon: Icon(
                                Icons.content_paste_rounded,
                                size: 20,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (state.validationError != null) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            size: 16,
                            color: AppColors.rose,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              state.validationError!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppColors.rose,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    GradientButton(
                      label: state.isLoading ? 'Fetching...' : 'Fetch Media',
                      icon: state.isLoading ? null : Icons.bolt_rounded,
                      borderRadius: 999,
                      isLoading: false,
                      onPressed: state.isLoading ? null : _fetch,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              if (state.isLoading) ...[
                if (!(state.loadingNote ?? '').toLowerCase().contains('in-app player')) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      state.loadingNote ?? 'Analyzing link...',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const MediaPreviewSkeleton(),
                ],
              ] else if (state.error != null)
                GlassCard(
                  borderColor: AppColors.rose.withValues(alpha: 0.45),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: AppColors.rose,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Could not fetch media',
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: AppColors.rose,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              state.error!,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              else if (state.mediaInfo != null) ...[
                PreviewCard(
                  info: state.mediaInfo!,
                  onChooseFormat: () => _openFormatPicker(state.mediaInfo!),
                ),

                const SizedBox(height: 10),

                // Inline Mode + Container + Quality selector
                GlassCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SegmentedButton<MediaMode>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: MediaMode.video,
                            label: Text('Video'),
                            icon: Icon(Icons.videocam_rounded),
                          ),
                          ButtonSegment(
                            value: MediaMode.audio,
                            label: Text('Audio Only'),
                            icon: Icon(Icons.audiotrack_rounded),
                          ),
                        ],
                        selected: {state.mode},
                        onSelectionChanged: (set) => ref
                            .read(mediaSelectionProvider.notifier)
                            .setMode(set.first),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Format',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: containers.map((fmt) {
                          final selected = state.activeContainer == fmt;
                          return ChoiceChip(
                            label: Text(
                              fmt,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: selected
                                    ? Colors.white
                                    : (isDark
                                        ? AppColors.darkTextSecondary
                                        : AppColors.lightTextSecondary),
                              ),
                            ),
                            selected: selected,
                            showCheckmark: false,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            onSelected: (_) => ref
                                .read(mediaSelectionProvider.notifier)
                                .setContainer(fmt),
                            selectedColor: accent,
                            backgroundColor: isDark
                                ? AppColors.darkInput
                                : AppColors.lightElevated,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            side: BorderSide(
                              color: selected
                                  ? accent
                                  : (isDark
                                      ? AppColors.darkBorder
                                      : AppColors.lightBorder),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Quality',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      QualityGrid(
                        qualities: state.availableQualities,
                        selectedId: state.selectedQuality?.id,
                        onSelect: (id) => ref
                            .read(mediaSelectionProvider.notifier)
                            .selectQuality(id),
                      ),
                      const SizedBox(height: 16),
                      GradientButton(
                        label: state.selectedQuality != null
                            ? 'Download ${state.activeContainer} · ${state.selectedQuality!.label}'
                            : 'Select Quality',
                        icon: Icons.download_rounded,
                        onPressed: state.selectedQuality != null
                            ? _startDownload
                            : null,
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(44),
                                side: BorderSide(color: theme.colorScheme.outline),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _copySummary,
                              icon: const Icon(Icons.copy_rounded, size: 17),
                              label: const Text('Copy Info'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(44),
                                side: BorderSide(color: theme.colorScheme.outline),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _clear,
                              icon: const Icon(
                                Icons.restart_alt_rounded,
                                size: 17,
                              ),
                              label: const Text('Clear'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ] else ...[
                _EmptyDownloaderState(
                  onChipTap: (hint) {
                    HapticFeedback.selectionClick();
                    AppToast.show(context, hint, type: ToastType.info);
                  },
                ),
                const SizedBox(height: 18),
                const DeveloperFooter(compact: true),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ClipboardQuickFetchBanner extends StatelessWidget {
  const _ClipboardQuickFetchBanner({
    required this.url,
    required this.source,
    required this.onFetch,
    required this.onDismiss,
  });

  final String url;
  final MediaSourceType source;
  final VoidCallback onFetch;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppColors.violet : AppColors.lightPrimary;

    return GlassCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      borderRadius: 16,
      borderColor: accent.withValues(alpha: 0.4),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              source.displayName,
              style: TextStyle(
                color: isDark ? AppColors.lavender : AppColors.lightPrimary,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Link in clipboard',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.mono(
                    context,
                    fontSize: 11,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          GradientButton(
            label: 'Fetch Link',
            height: 36,
            borderRadius: 10,
            onPressed: onFetch,
          ),
          IconButton(
            tooltip: 'Dismiss',
            visualDensity: VisualDensity.compact,
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }
}

class _EmptyDownloaderState extends StatelessWidget {
  const _EmptyDownloaderState({required this.onChipTap});

  final ValueChanged<String> onChipTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Popular Formats',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _SourceChip(
                label: 'YouTube',
                icon: Icons.play_circle_filled_rounded,
                onTap: () => onChipTap('Paste any YouTube or Shorts link above.'),
              ),
              const SizedBox(width: 8),
              _SourceChip(
                label: 'Vimeo',
                icon: Icons.videocam_rounded,
                onTap: () => onChipTap('Paste any public Vimeo link above.'),
              ),
              const SizedBox(width: 8),
              _SourceChip(
                label: 'MP4 / HLS',
                icon: Icons.high_quality_rounded,
                onTap: () => onChipTap('Direct .mp4, .webm, and .m3u8 streams supported.'),
              ),
              const SizedBox(width: 8),
              _SourceChip(
                label: 'Social',
                icon: Icons.share_rounded,
                onTap: () => onChipTap('Share directly from any app to StreamVault.'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        GlassCard(
          borderRadius: 22,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
          child: Row(
            children: [
              const ClapperboardGraphic(size: 74),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Save videos and audio in one tap',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Fast • Reliable • Secure',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark
                            ? AppColors.lavender
                            : AppColors.lightPrimary,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({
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
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: accent),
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
