import 'package:flutter/material.dart';

import '../models/quality_option.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Responsive 2-column quality picker cards.
class QualityGrid extends StatelessWidget {
  const QualityGrid({
    super.key,
    required this.qualities,
    required this.selectedId,
    required this.onSelect,
  });

  final List<QualityOption> qualities;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    if (qualities.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          'No downloadable qualities detected for this mode.',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      );
    }

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: qualities.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        mainAxisExtent: 86,
      ),
      itemBuilder: (context, index) {
        final q = qualities[index];
        final isSelected = q.id == selectedId || (selectedId == null && index == 0);
        return _QualityCard(
          option: q,
          isSelected: isSelected,
          onTap: () => onSelect(q.id),
        );
      },
    );
  }
}

class _QualityCard extends StatelessWidget {
  const _QualityCard({
    required this.option,
    required this.isSelected,
    required this.onTap,
  });

  final QualityOption option;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);

    final accent = isDark ? AppColors.violet : AppColors.lightPrimary;
    final bg = isSelected
        ? (isDark
            ? accent.withValues(alpha: 0.16)
            : AppColors.lightSelectedFill)
        : (isDark ? AppColors.darkInput : AppColors.lightElevated);
    final borderColor = isSelected
        ? accent
        : (isDark ? AppColors.darkBorder : AppColors.lightBorder);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: borderColor,
              width: isSelected ? 1.5 : 1,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: accent.withValues(alpha: isDark ? 0.18 : 0.12),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      option.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isSelected
                            ? (isDark ? AppColors.darkText : AppColors.lightPrimary)
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                  if (option.isBest)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        gradient: isDark
                            ? AppColors.brandGradient
                            : AppColors.lightBrandGradient,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'Best',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      option.resolution,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.mono(
                        context,
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (option.estimatedBytes != null && option.estimatedBytes! > 0)
                    Text(
                      '~${Formatters.bytes(option.estimatedBytes!)}',
                      style: AppTheme.mono(
                        context,
                        fontSize: 10.5,
                        color: isSelected
                            ? (isDark ? AppColors.lavender : AppColors.lightPrimary)
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
