import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/media_info.dart';
import '../models/quality_option.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'glass_card.dart';
import 'media_thumbnail.dart';

class FormatPickerSelection {
  const FormatPickerSelection({
    required this.mode,
    required this.format,
    required this.quality,
    required this.buttonLabel,
  });

  final MediaMode mode;
  final String format; // MP3, M4A, AAC, OGG, WAV, MP4, MKV, WEBM
  final QualityOption quality;
  final String buttonLabel;
}

class _FormatChoice {
  const _FormatChoice({
    required this.id,
    required this.mode,
    required this.format,
    required this.title,
    required this.subtitle,
    required this.buttonSuffix,
    required this.quality,
    this.badge,
  });

  final String id;
  final MediaMode mode;
  final String format;
  final String title;
  final String subtitle;
  final String buttonSuffix;
  final QualityOption quality;
  final String? badge;
}

/// Snaptube-inspired "Download as" modal bottom sheet supporting quick picks
/// and an expanded "More formats -> All >" view for all audio & video formats.
class FormatPickerSheet extends StatefulWidget {
  const FormatPickerSheet({
    super.key,
    required this.info,
    this.initialMode = MediaMode.video,
    this.initialVideoContainer = 'MP4',
    this.initialAudioContainer = 'M4A',
    this.onSelected,
    this.onClose,
  });

  final MediaInfo info;
  final MediaMode initialMode;
  final String initialVideoContainer;
  final String initialAudioContainer;
  final ValueChanged<FormatPickerSelection>? onSelected;
  final VoidCallback? onClose;

  static Future<FormatPickerSelection?> show(
    BuildContext context, {
    required MediaInfo info,
    MediaMode initialMode = MediaMode.video,
    String initialVideoContainer = 'MP4',
    String initialAudioContainer = 'M4A',
  }) {
    return showModalBottomSheet<FormatPickerSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => FormatPickerSheet(
        info: info,
        initialMode: initialMode,
        initialVideoContainer: initialVideoContainer,
        initialAudioContainer: initialAudioContainer,
      ),
    );
  }

  @override
  State<FormatPickerSheet> createState() => _FormatPickerSheetState();
}

class _FormatPickerSheetState extends State<FormatPickerSheet> {
  bool _showAllFormats = false;
  String _videoContainerFilter = 'MP4';
  late String _selectedId;

  late final List<_FormatChoice> _quickAudioChoices;
  late final List<_FormatChoice> _quickVideoChoices;
  late final List<_FormatChoice> _allAudioChoices;
  late final Map<String, List<_FormatChoice>> _allVideoByContainer;

  @override
  void initState() {
    super.initState();
    _videoContainerFilter = const ['MP4', 'MKV', 'WEBM']
            .contains(widget.initialVideoContainer.toUpperCase())
        ? widget.initialVideoContainer.toUpperCase()
        : 'MP4';

    _quickAudioChoices = _buildQuickAudioChoices();
    _quickVideoChoices = _buildQuickVideoChoices();
    _allAudioChoices = _buildAllAudioChoices();
    _allVideoByContainer = {
      'MP4': _buildVideoChoicesForContainer('MP4'),
      'MKV': _buildVideoChoicesForContainer('MKV'),
      'WEBM': _buildVideoChoicesForContainer('WEBM'),
    };

    if (widget.initialMode == MediaMode.audio && _quickAudioChoices.isNotEmpty) {
      _selectedId = _quickAudioChoices.first.id;
    } else if (_quickVideoChoices.isNotEmpty) {
      // Prefer 720p or 1080p if available, otherwise the first quick video pick.
      final preferred = _quickVideoChoices.firstWhere(
        (c) => c.quality.height == 720 || c.quality.height == 1080,
        orElse: () => _quickVideoChoices.first,
      );
      _selectedId = preferred.id;
    } else if (_quickAudioChoices.isNotEmpty) {
      _selectedId = _quickAudioChoices.first.id;
    } else {
      _selectedId = _allAudioChoices.first.id;
    }
  }

  QualityOption get _baseAudioQuality {
    if (widget.info.audioQualities.isNotEmpty) {
      return widget.info.audioQualities.first;
    }
    if (widget.info.videoQualities.isNotEmpty) {
      final v = widget.info.videoQualities.first;
      return QualityOption(
        id: 'audio_fallback',
        label: 'Best Audio',
        resolution: 'Extracted Audio',
        isAudioOnly: true,
        streamUrl: v.streamUrl,
        httpHeaders: v.httpHeaders,
      );
    }
    return QualityOption(
      id: 'audio_source',
      label: 'Best Audio',
      resolution: 'Audio',
      isAudioOnly: true,
      streamUrl: widget.info.url,
    );
  }

  int? _estimateAudioBytes(int bitrateKbps) {
    final dur = widget.info.duration;
    if (dur != null && dur.inSeconds > 0) {
      return (dur.inSeconds * (bitrateKbps * 1000 / 8)).round();
    }
    return _baseAudioQuality.estimatedBytes;
  }

  _FormatChoice _makeAudioChoice({
    required String id,
    required String format,
    required int bitrateKbps,
    required String title,
    required String subtitle,
    required String buttonSuffix,
    String? badge,
  }) {
    final estBytes = _estimateAudioBytes(bitrateKbps);
    final quality = QualityOption(
      id: id,
      label: format == 'WAV' ? 'Lossless' : '$bitrateKbps kbps',
      resolution: subtitle,
      bitrateKbps: bitrateKbps,
      targetBitrateKbps: bitrateKbps,
      estimatedBytes: estBytes,
      containerHint: format,
      isAudioOnly: true,
      streamUrl: _baseAudioQuality.streamUrl,
      httpHeaders: _baseAudioQuality.httpHeaders,
    );
    return _FormatChoice(
      id: id,
      mode: MediaMode.audio,
      format: format,
      title: title,
      subtitle: subtitle,
      buttonSuffix: buttonSuffix,
      quality: quality,
      badge: badge,
    );
  }

  List<_FormatChoice> _buildQuickAudioChoices() {
    return [
      _makeAudioChoice(
        id: 'quick_m4a_128',
        format: 'M4A',
        bitrateKbps: 128,
        title: 'Fast (M4A)',
        subtitle: '128 kbps · Smallest size',
        buttonSuffix: 'M4A 128k',
        badge: 'FAST',
      ),
      _makeAudioChoice(
        id: 'quick_mp3_128',
        format: 'MP3',
        bitrateKbps: 128,
        title: 'Classic MP3',
        subtitle: '128 kbps · MP3',
        buttonSuffix: 'Classic MP3 128k',
      ),
      _makeAudioChoice(
        id: 'quick_mp3_320',
        format: 'MP3',
        bitrateKbps: 320,
        title: 'High Quality MP3',
        subtitle: '320 kbps · MP3',
        buttonSuffix: 'MP3 320k',
        badge: 'HQ',
      ),
    ];
  }

  List<_FormatChoice> _buildAllAudioChoices() {
    return [
      _makeAudioChoice(
        id: 'all_mp3_64',
        format: 'MP3',
        bitrateKbps: 64,
        title: 'MP3 · 64 kbps',
        subtitle: 'Compact voice / podcast',
        buttonSuffix: 'MP3 64k',
      ),
      _makeAudioChoice(
        id: 'all_mp3_128',
        format: 'MP3',
        bitrateKbps: 128,
        title: 'MP3 · 128 kbps',
        subtitle: 'Standard compatibility',
        buttonSuffix: 'MP3 128k',
      ),
      _makeAudioChoice(
        id: 'all_mp3_192',
        format: 'MP3',
        bitrateKbps: 192,
        title: 'MP3 · 192 kbps',
        subtitle: 'Balanced quality',
        buttonSuffix: 'MP3 192k',
      ),
      _makeAudioChoice(
        id: 'all_mp3_320',
        format: 'MP3',
        bitrateKbps: 320,
        title: 'MP3 · 320 kbps',
        subtitle: 'Maximum MP3 fidelity',
        buttonSuffix: 'MP3 320k',
        badge: 'HQ',
      ),
      _makeAudioChoice(
        id: 'all_m4a_128',
        format: 'M4A',
        bitrateKbps: 128,
        title: 'M4A · 128 kbps',
        subtitle: 'AAC in MP4 container (fast)',
        buttonSuffix: 'M4A 128k',
        badge: 'FAST',
      ),
      _makeAudioChoice(
        id: 'all_m4a_192',
        format: 'M4A',
        bitrateKbps: 192,
        title: 'M4A · 192 kbps',
        subtitle: 'High-efficiency AAC',
        buttonSuffix: 'M4A 192k',
      ),
      _makeAudioChoice(
        id: 'all_aac_128',
        format: 'AAC',
        bitrateKbps: 128,
        title: 'AAC · 128 kbps',
        subtitle: 'Raw ADTS AAC stream',
        buttonSuffix: 'AAC 128k',
      ),
      _makeAudioChoice(
        id: 'all_aac_192',
        format: 'AAC',
        bitrateKbps: 192,
        title: 'AAC · 192 kbps',
        subtitle: 'High-bitrate AAC stream',
        buttonSuffix: 'AAC 192k',
      ),
      _makeAudioChoice(
        id: 'all_ogg_128',
        format: 'OGG',
        bitrateKbps: 128,
        title: 'OGG · 128 kbps',
        subtitle: 'Opus in OGG container',
        buttonSuffix: 'OGG 128k',
      ),
      _makeAudioChoice(
        id: 'all_ogg_192',
        format: 'OGG',
        bitrateKbps: 192,
        title: 'OGG · 192 kbps',
        subtitle: 'High-clarity Opus audio',
        buttonSuffix: 'OGG 192k',
      ),
      _makeAudioChoice(
        id: 'all_wav_pcm',
        format: 'WAV',
        bitrateKbps: 1411,
        title: 'WAV · Lossless PCM',
        subtitle: 'Uncompressed 16-bit PCM',
        buttonSuffix: 'WAV Lossless',
        badge: 'LOSSLESS',
      ),
    ];
  }

  String _friendlyVideoTitle(QualityOption q) {
    final h = q.height;
    if (h == null) return 'Original (${q.label})';
    if (h >= 2160) return '4K Ultra HD (${q.label})';
    if (h >= 1440) return '2K QHD (${q.label})';
    if (h >= 1080) return 'Full HD (${q.label})';
    if (h >= 720) return 'High quality (${q.label})';
    if (h >= 480) return 'Standard (${q.label})';
    return 'Fast (${q.label})';
  }

  List<_FormatChoice> _buildQuickVideoChoices() {
    final videos = widget.info.videoQualities;
    if (videos.isEmpty) return const [];

    // Pick quick representative resolutions (up to 5) from lowest to highest.
    final sorted = [...videos]
      ..sort((a, b) => (a.height ?? 0).compareTo(b.height ?? 0));

    final picked = <QualityOption>[];
    if (sorted.length <= 5) {
      picked.addAll(sorted);
    } else {
      const targetHeights = [360, 480, 720, 1080, 1440, 2160];
      for (final th in targetHeights) {
        for (final q in sorted) {
          if (q.height == th && !picked.any((p) => p.id == q.id)) {
            picked.add(q);
            break;
          }
        }
      }
      if (picked.isEmpty) {
        picked.addAll(sorted.take(4));
      }
    }

    return picked.map((q) {
      return _FormatChoice(
        id: 'quick_video_${q.id}',
        mode: MediaMode.video,
        format: _videoContainerFilter,
        title: _friendlyVideoTitle(q),
        subtitle: '${q.resolution} · $_videoContainerFilter',
        buttonSuffix: '$_videoContainerFilter ${q.label}',
        quality: q,
        badge: q.isBest ? 'BEST' : null,
      );
    }).toList();
  }

  List<_FormatChoice> _buildVideoChoicesForContainer(String container) {
    return widget.info.videoQualities.map((q) {
      return _FormatChoice(
        id: 'all_video_${container}_${q.id}',
        mode: MediaMode.video,
        format: container,
        title: '$container · ${q.label}',
        subtitle: q.resolution,
        buttonSuffix: '$container ${q.label}',
        quality: q.copyWith(containerHint: container),
        badge: q.isBest ? 'BEST' : null,
      );
    }).toList();
  }

  _FormatChoice? get _selectedChoice {
    final all = [
      ..._quickAudioChoices,
      ..._quickVideoChoices,
      ..._allAudioChoices,
      ...?_allVideoByContainer['MP4'],
      ...?_allVideoByContainer['MKV'],
      ...?_allVideoByContainer['WEBM'],
    ];
    for (final c in all) {
      if (c.id == _selectedId) return c;
    }
    return _quickVideoChoices.isNotEmpty
        ? _quickVideoChoices.first
        : _quickAudioChoices.first;
  }

  void _confirmSelection() {
    final choice = _selectedChoice;
    if (choice == null) return;
    HapticFeedback.lightImpact();
    final selection = FormatPickerSelection(
      mode: choice.mode,
      format: choice.format,
      quality: choice.quality,
      buttonLabel: 'Download · ${choice.buttonSuffix}',
    );
    if (widget.onSelected != null) {
      widget.onSelected!(selection);
    } else {
      Navigator.of(context).pop(selection);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final sheetBg = isDark ? AppColors.darkSecondaryBg : AppColors.lightSurface;
    final borderColor = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final selected = _selectedChoice;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.86,
      ),
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: borderColor, width: 1)),
      ),
      child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    if (_showAllFormats)
                      IconButton(
                        tooltip: 'Back',
                        onPressed: () => setState(() => _showAllFormats = false),
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                    Expanded(
                      child: Text(
                        _showAllFormats ? 'All Formats' : 'Download as',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: widget.onClose ?? () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),

              // Compact media thumbnail + title bar
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : Colors.black.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 88,
                        child: MediaThumbnail(
                          thumbnailUrl: widget.info.thumbnailUrl,
                          mediaId: widget.info.mediaId,
                          source: widget.info.source,
                          borderRadius: 9,
                          iconSize: 28,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.info.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.info.duration != null
                                  ? '${widget.info.author} · ${Formatters.duration(widget.info.duration)}'
                                  : widget.info.author,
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
                ),
              ),

              // Scrollable options list
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: _showAllFormats
                      ? _buildAllFormatsView(theme, isDark)
                      : _buildQuickView(theme, isDark),
                ),
              ),

              // Bottom gradient CTA
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: borderColor)),
                ),
                child: GradientButton(
                  label: selected != null
                      ? 'Download · ${selected.buttonSuffix}'
                      : 'Select Format',
                  icon: Icons.download_rounded,
                  onPressed: selected != null ? _confirmSelection : null,
                ),
              ),
            ],
          ),
        );
  }

  Widget _buildQuickView(ThemeData theme, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(theme, icon: Icons.music_note_rounded, title: 'Music'),
        const SizedBox(height: 6),
        ..._quickAudioChoices.map((c) => _buildOptionTile(c, theme, isDark)),
        if (_quickVideoChoices.isNotEmpty) ...[
          const SizedBox(height: 14),
          _sectionHeader(theme, icon: Icons.play_circle_fill_rounded, title: 'Video'),
          const SizedBox(height: 6),
          ..._quickVideoChoices.map((c) => _buildOptionTile(c, theme, isDark)),
        ],
        const SizedBox(height: 10),
        Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _showAllFormats = true),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                color: (isDark ? AppColors.violet : AppColors.lightPrimary)
                    .withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: (isDark ? AppColors.violet : AppColors.lightPrimary)
                      .withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.tune_rounded,
                    size: 19,
                    color: isDark ? AppColors.lavender : AppColors.lightPrimary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'More formats',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    'All',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isDark ? AppColors.lavender : AppColors.lightPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: isDark ? AppColors.lavender : AppColors.lightPrimary,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAllFormatsView(ThemeData theme, bool isDark) {
    final videoList = _allVideoByContainer[_videoContainerFilter] ?? const [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          theme,
          icon: Icons.audiotrack_rounded,
          title: 'Audio (MP3 · M4A · AAC · OGG · WAV)',
        ),
        const SizedBox(height: 6),
        ..._allAudioChoices.map((c) => _buildOptionTile(c, theme, isDark)),
        if (widget.info.videoQualities.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _sectionHeader(
                  theme,
                  icon: Icons.videocam_rounded,
                  title: 'Video',
                ),
              ),
              Wrap(
                spacing: 6,
                children: const ['MP4', 'MKV', 'WEBM'].map((fmt) {
                  return fmt;
                }).map((fmt) {
                  final active = _videoContainerFilter == fmt;
                  return ChoiceChip(
                    label: Text(fmt),
                    selected: active,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) =>
                        setState(() => _videoContainerFilter = fmt),
                    selectedColor:
                        (isDark ? AppColors.violet : AppColors.lightPrimary)
                            .withValues(alpha: 0.24),
                    side: BorderSide(
                      color: active
                          ? (isDark ? AppColors.violet : AppColors.lightPrimary)
                          : theme.colorScheme.outline,
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...videoList.map((c) => _buildOptionTile(c, theme, isDark)),
        ],
      ],
    );
  }

  Widget _sectionHeader(
    ThemeData theme, {
    required IconData icon,
    required String title,
  }) {
    final isDark = theme.brightness == Brightness.dark;
    return Row(
      children: [
        Icon(
          icon,
          size: 17,
          color: isDark ? AppColors.lavender : AppColors.lightPrimary,
        ),
        const SizedBox(width: 6),
        Text(
          title,
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.onSurface,
          ),
        ),
      ],
    );
  }

  Widget _buildOptionTile(_FormatChoice choice, ThemeData theme, bool isDark) {
    final selected = _selectedId == choice.id;
    final accent = isDark ? AppColors.violet : AppColors.lightPrimary;
    final sizeText = choice.quality.estimatedBytes != null
        ? Formatters.bytes(choice.quality.estimatedBytes!)
        : '—';

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: () => setState(() => _selectedId = choice.id),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: selected
                  ? accent.withValues(alpha: isDark ? 0.16 : 0.10)
                  : (isDark ? AppColors.darkSurface : AppColors.lightElevated),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: selected ? accent : theme.colorScheme.outline,
                width: selected ? 1.3 : 0.9,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  choice.mode == MediaMode.audio
                      ? Icons.music_note_rounded
                      : Icons.play_arrow_rounded,
                  size: 20,
                  color: selected
                      ? (isDark ? AppColors.lavender : AppColors.lightPrimary)
                      : theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              choice.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (choice.badge != null) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.emerald.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: AppColors.emerald.withValues(alpha: 0.5),
                                ),
                              ),
                              child: Text(
                                choice.badge!,
                                style: const TextStyle(
                                  color: AppColors.emerald,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        choice.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  sizeText,
                  style: AppTheme.mono(
                    context,
                    fontSize: 11.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  size: 20,
                  color: selected
                      ? accent
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
