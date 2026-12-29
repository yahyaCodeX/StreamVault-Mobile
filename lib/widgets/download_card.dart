import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/download_job.dart';
import '../models/quality_option.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'app_toast.dart';

/// Displays a single download job in Obsidian Violet style with an 80x56
/// thumbnail, clean metadata, thin active progress bar, and compact actions.
class DownloadCard extends StatelessWidget {
  const DownloadCard({
    super.key,
    required this.job,
    required this.onCancel,
    required this.onRetry,
    required this.onRemove,
    required this.onOpen,
    required this.onCopyUrl,
    this.onCopyStreamUrl,
  });

  final DownloadJob job;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onRemove;
  final VoidCallback onOpen;
  final VoidCallback onCopyUrl;
  final VoidCallback? onCopyStreamUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.darkSurface : AppColors.lightSurface;
    final hairline = isDark
        ? const Color(0x1AB49AFF) // rgba(180,154,255,0.10)
        : AppColors.lightBorder;
    final primaryText = isDark ? AppColors.darkText : AppColors.lightText;
    final secondaryText =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextMuted;
    final mutedText =
        isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;

    final isAudio = job.mode == MediaMode.audio;
    final pct = (job.progress * 100).clamp(0, 100).toStringAsFixed(0);
    final actualBytes =
        job.downloadedBytes > 0 ? job.downloadedBytes : job.totalBytes;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: hairline, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CardThumbnail(
                thumbnailUrl: job.thumbnailUrl,
                isAudio: isAudio,
                isDark: isDark,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      job.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: primaryText,
                        fontWeight: FontWeight.w600,
                        height: 1.28,
                      ),
                    ),
                    const SizedBox(height: 5),
                    if (job.status == DownloadStatus.completed) ...[
                      Text(
                        _completedMetaLine(actualBytes),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: secondaryText,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (isDark)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.emerald.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  color: AppColors.emerald,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              const Text(
                                'Saved',
                                style: TextStyle(
                                  color: AppColors.emerald,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                color: Color(0xFF10B981),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            const Text(
                              'Saved',
                              style: TextStyle(
                                color: Color(0xFF5E5778),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                    ] else if (job.status.isActive) ...[
                      Text(
                        '${job.format} · ${job.qualityLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: secondaryText,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _ActiveStatusRow(
                        job: job,
                        pct: pct,
                        mutedText: mutedText,
                        isDark: isDark,
                      ),
                    ] else ...[
                      Text(
                        '${job.format} · ${job.qualityLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: secondaryText,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _StatusPill(
                        label: job.status.label,
                        isDark: isDark,
                        isFailed: job.status == DownloadStatus.failed,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              _TrailingActions(
                job: job,
                isDark: isDark,
                mutedText: mutedText,
                onOpen: onOpen,
                onCancel: onCancel,
                onRetry: onRetry,
                onRemove: onRemove,
                onCopyUrl: onCopyUrl,
                onCopyStreamUrl: onCopyStreamUrl,
              ),
            ],
          ),

          // Thin 4px violet -> cyan progress bar for active/processing jobs
          if (job.status.isActive) ...[
            const SizedBox(height: 10),
            _ThinGradientProgressBar(
              progress: job.progress,
              isDark: isDark,
            ),
            if (job.statusNote != null && job.statusNote!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                job.statusNote!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: mutedText,
                  fontSize: 11.5,
                ),
              ),
            ],
          ],

          // Compact soft error box for failed/cancelled jobs
          if (job.error != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.rose.withValues(alpha: 0.10)
                    : const Color(0xFFFCF4F5),
                borderRadius: BorderRadius.circular(10),
                border: isDark
                    ? null
                    : Border.all(color: const Color(0xFFE8CDD2)),
              ),
              child: Text(
                job.error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isDark
                      ? const Color(0xFFFF9EAD)
                      : const Color(0xFFA6263E),
                  fontSize: 12,
                ),
              ),
            ),
          ],

          if (job.status == DownloadStatus.failed &&
              job.hlsDebugLog != null &&
              job.hlsDebugLog!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkInput : AppColors.lightElevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'HLS Debug Log',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: secondaryText,
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: () {
                          Clipboard.setData(
                            ClipboardData(text: job.hlsDebugLog!),
                          );
                          AppToast.show(
                            context,
                            'HLS debug log copied.',
                            type: ToastType.info,
                          );
                        },
                        child: Text(
                          'Copy Log',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? AppColors.lavender
                                : AppColors.lightPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    job.hlsDebugLog!,
                    style: AppTheme.mono(
                      context,
                      fontSize: 10.5,
                      color: mutedText,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _completedMetaLine(int actualBytes) {
    if (actualBytes > 0) {
      return '${job.format} · ${Formatters.bytes(actualBytes)}';
    }
    return '${job.format} · ${job.qualityLabel}';
  }
}

class _CardThumbnail extends StatelessWidget {
  const _CardThumbnail({
    required this.thumbnailUrl,
    required this.isAudio,
    required this.isDark,
  });

  final String? thumbnailUrl;
  final bool isAudio;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final hasThumb = thumbnailUrl != null && thumbnailUrl!.trim().isNotEmpty;

    return Stack(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: SizedBox(
            width: 80,
            height: 56,
            child: hasThumb
                ? CachedNetworkImage(
                    imageUrl: thumbnailUrl!,
                    memCacheWidth: 240,
                    memCacheHeight: 168,
                    fit: BoxFit.cover,
                    placeholder: (_, __) => _fallback(),
                    errorWidget: (_, __, ___) => _fallback(),
                  )
                : _fallback(),
          ),
        ),
        if (isAudio)
          Positioned(
            right: 4,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: AppColors.darkBg.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: AppColors.lavender.withValues(alpha: 0.35),
                ),
              ),
              child: const Icon(
                Icons.music_note_rounded,
                size: 11,
                color: AppColors.lavender,
              ),
            ),
          ),
      ],
    );
  }

  Widget _fallback() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? const [AppColors.darkInput, AppColors.deepPurple]
              : const [AppColors.lightElevated, Color(0xFFDCD2F5)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Icon(
          isAudio ? Icons.audiotrack_rounded : Icons.play_arrow_rounded,
          color: isDark ? AppColors.lavender : AppColors.lightPrimary,
          size: 24,
        ),
      ),
    );
  }
}

class _ActiveStatusRow extends StatelessWidget {
  const _ActiveStatusRow({
    required this.job,
    required this.pct,
    required this.mutedText,
    required this.isDark,
  });

  final DownloadJob job;
  final String pct;
  final Color mutedText;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final accent = isDark ? AppColors.lavender : AppColors.lightPrimary;
    final pctInt = (job.progress * 100).round();
    if (pctInt < 1) {
      return const SizedBox.shrink();
    }
    final parts = <String>[
      '$pct%',
      if (job.speedBytesPerSec > 0) Formatters.speed(job.speedBytesPerSec),
      if (job.etaSeconds != null && job.etaSeconds! > 0)
        'ETA ${Formatters.eta(job.etaSeconds)}',
    ];
    return Text(
      parts.join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTheme.mono(
        context,
        fontSize: 11,
        color: accent,
      ),
    );
  }
}

class _ThinGradientProgressBar extends StatefulWidget {
  const _ThinGradientProgressBar({
    required this.progress,
    required this.isDark,
  });

  final double progress;
  final bool isDark;

  @override
  State<_ThinGradientProgressBar> createState() =>
      _ThinGradientProgressBarState();
}

class _ThinGradientProgressBarState extends State<_ThinGradientProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerController;

  @override
  void initState() {
    super.initState();
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _shimmerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clamped = widget.progress.clamp(0.0, 1.0);
    final trackColor =
        widget.isDark ? AppColors.darkInput : AppColors.lightElevated;

    if (clamped < 0.01) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _shimmerController,
            builder: (context, _) {
              final t = _shimmerController.value * 2 - 1;
              return Container(
                height: 4,
                width: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment(t - 0.8, 0),
                    end: Alignment(t + 0.8, 0),
                    colors: [
                      trackColor,
                      AppColors.lightPrimary.withValues(alpha: 0.7),
                      AppColors.cyan.withValues(alpha: 0.85),
                      trackColor,
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 4,
        width: double.infinity,
        color: trackColor,
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: clamped,
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [AppColors.violet, AppColors.cyan],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.isDark,
    required this.isFailed,
  });

  final String label;
  final bool isDark;
  final bool isFailed;

  @override
  Widget build(BuildContext context) {
    if (!isDark) {
      final bg = isFailed ? const Color(0xFFFCF4F5) : const Color(0xFFF2F1F6);
      final fg = isFailed ? const Color(0xFFA6263E) : const Color(0xFF625D75);
      final border = isFailed ? const Color(0xFFE8CDD2) : null;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: border != null ? Border.all(color: border) : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            color: fg,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    final color = isFailed ? AppColors.rose : AppColors.amber;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _TrailingActions extends StatelessWidget {
  const _TrailingActions({
    required this.job,
    required this.isDark,
    required this.mutedText,
    required this.onOpen,
    required this.onCancel,
    required this.onRetry,
    required this.onRemove,
    required this.onCopyUrl,
    this.onCopyStreamUrl,
  });

  final DownloadJob job;
  final bool isDark;
  final Color mutedText;
  final VoidCallback onOpen;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onRemove;
  final VoidCallback onCopyUrl;
  final VoidCallback? onCopyStreamUrl;

  @override
  Widget build(BuildContext context) {
    final accent = isDark ? AppColors.violet : AppColors.lightPrimary;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (job.status == DownloadStatus.completed)
          _PillAction(
            label: 'Open',
            color: isDark ? AppColors.emerald : const Color(0xFFFFFFFF),
            backgroundColor: isDark
                ? AppColors.emerald.withValues(alpha: 0.16)
                : const Color(0xFF18142C),
            filled: true,
            onTap: onOpen,
          )
        else if (job.status.isActive)
          _PillAction(
            label: 'Cancel',
            color: mutedText,
            filled: false,
            onTap: onCancel,
          )
        else
          _PillAction(
            label: 'Retry',
            color: isDark ? accent : const Color(0xFF4930C2),
            backgroundColor: isDark
                ? accent.withValues(alpha: 0.16)
                : const Color(0xFFFFFFFF),
            borderColor: isDark ? null : const Color(0xFFCFC8E8),
            filled: isDark,
            onTap: onRetry,
          ),
        if (!job.status.isActive)
          PopupMenuButton<String>(
            tooltip: 'More actions',
            padding: EdgeInsets.zero,
            icon: Icon(Icons.more_vert_rounded, size: 19, color: mutedText),
            color: isDark ? AppColors.darkSecondaryBg : AppColors.lightSurface,
            onSelected: (value) {
              switch (value) {
                case 'copy':
                  onCopyUrl();
                case 'copy_stream':
                  onCopyStreamUrl?.call();
                case 'remove':
                  onRemove();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'copy',
                child: Text('Copy URL'),
              ),
              if (job.status == DownloadStatus.failed &&
                  job.streamUrl != null &&
                  job.streamUrl!.isNotEmpty &&
                  onCopyStreamUrl != null)
                const PopupMenuItem(
                  value: 'copy_stream',
                  child: Text('Copy Stream URL'),
                ),
              const PopupMenuItem(
                value: 'remove',
                child: Text(
                  'Remove',
                  style: TextStyle(color: AppColors.rose),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _PillAction extends StatelessWidget {
  const _PillAction({
    required this.label,
    required this.color,
    required this.filled,
    required this.onTap,
    this.backgroundColor,
    this.borderColor,
  });

  final String label;
  final Color color;
  final bool filled;
  final VoidCallback onTap;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final bg = backgroundColor ??
        (filled ? color.withValues(alpha: 0.16) : Colors.transparent);
    final border = borderColor != null
        ? Border.all(color: borderColor!)
        : (filled ? null : Border.all(color: color.withValues(alpha: 0.32)));

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: border,
          ),
          child: Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
