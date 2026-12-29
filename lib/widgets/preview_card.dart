import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/media_info.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'glass_card.dart';
import 'media_thumbnail.dart';

/// Displays extracted media thumbnail, source badge, title, author,
/// duration, and format selection CTA.
class PreviewCard extends StatelessWidget {
  const PreviewCard({
    super.key,
    required this.info,
    this.onChooseFormat,
  });

  final MediaInfo info;
  final VoidCallback? onChooseFormat;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return GlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              MediaThumbnail(
                thumbnailUrl: info.thumbnailUrl,
                mediaId: info.mediaId,
                source: info.source,
                borderRadius: 14,
                iconSize: 52,
              ),
              Positioned(
                top: 10,
                left: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.darkBg.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: AppColors.lavender.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    info.source.displayName,
                    style: const TextStyle(
                      color: AppColors.darkText,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (info.duration != null)
                Positioned(
                  bottom: 10,
                  right: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.darkBg.withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      Formatters.duration(info.duration),
                      style: AppTheme.mono(
                        context,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.darkText,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            info.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                Icons.person_outline_rounded,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  info.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.lightTextMuted,
                  ),
                ),
              ),
            ],
          ),
          if (onChooseFormat != null) ...[
            const SizedBox(height: 14),
            GradientButton(
              label: 'Choose Format / Download',
              icon: Icons.download_for_offline_rounded,
              height: 46,
              onPressed: () {
                HapticFeedback.lightImpact();
                onChooseFormat!();
              },
            ),
          ],
        ],
      ),
    );
  }
}
