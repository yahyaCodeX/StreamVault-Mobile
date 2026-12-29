import 'package:flutter/material.dart';

import 'glass_card.dart';
import 'shimmer_box.dart';

/// Clean shimmer loading skeleton shown while extracting media metadata.
class MediaPreviewSkeleton extends StatelessWidget {
  const MediaPreviewSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AspectRatio(
            aspectRatio: 16 / 9,
            child: ShimmerBox(height: 160, borderRadius: 14),
          ),
          const SizedBox(height: 14),
          const ShimmerBox(height: 15, width: double.infinity, borderRadius: 6),
          const SizedBox(height: 8),
          const ShimmerBox(height: 13, width: 170, borderRadius: 6),
          const SizedBox(height: 14),
          Text(
            'Loading qualities...',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          const Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ShimmerBox(width: 68, height: 32, borderRadius: 10),
              ShimmerBox(width: 74, height: 32, borderRadius: 10),
              ShimmerBox(width: 66, height: 32, borderRadius: 10),
              ShimmerBox(width: 78, height: 32, borderRadius: 10),
            ],
          ),
        ],
      ),
    );
  }
}
