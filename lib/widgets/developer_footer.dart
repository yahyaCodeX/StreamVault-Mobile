import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Refined developer attribution footer for StreamVault Mobile.
class DeveloperFooter extends StatelessWidget {
  const DeveloperFooter({
    super.key,
    this.compact = false,
  });

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 1,
          margin: EdgeInsets.symmetric(horizontal: compact ? 44 : 20),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Colors.transparent,
                (isDark ? AppColors.violet : AppColors.lightPrimary)
                    .withValues(alpha: 0.35),
                Colors.transparent,
              ],
            ),
          ),
        ),
        SizedBox(height: compact ? 14 : 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Crafted with ♥ by ',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            ShaderMask(
              shaderCallback: (bounds) => (isDark
                      ? AppColors.brandGradient
                      : AppColors.lightBrandGradient)
                  .createShader(bounds),
              child: Text(
                'Yahya',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ],
        ),
        if (!compact) ...[
          const SizedBox(height: 6),
          Text(
            'StreamVault Mobile · v1.0.0',
            style: AppTheme.mono(
              context,
              fontSize: 11,
              color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
            ),
          ),
        ],
      ],
    );
  }
}
