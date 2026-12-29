import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Geometric Obsidian Violet brand mark matching the adaptive launcher icon.
class StreamVaultLogo extends StatelessWidget {
  const StreamVaultLogo({
    super.key,
    this.size = 34,
    this.borderRadius = 10,
  });

  final double size;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: isDark
            ? const LinearGradient(
                colors: [
                  Color(0xFF0D0B18),
                  Color(0xFF3B208A),
                  AppColors.lightPrimary,
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : AppColors.lightBrandGradient,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: Colors.white.withValues(alpha: isDark ? 0.14 : 0.22),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.lightPrimary.withValues(alpha: isDark ? 0.34 : 0.24),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: const CustomPaint(
        painter: _VaultMarkPainter(),
      ),
    );
  }
}

class _VaultMarkPainter extends CustomPainter {
  const _VaultMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Bold geometric download/vault arrow centered in the badge
    final arrowPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final path = Path()
      ..moveTo(w * 0.42, h * 0.22)
      ..lineTo(w * 0.58, h * 0.22)
      ..lineTo(w * 0.58, h * 0.47)
      ..lineTo(w * 0.72, h * 0.47)
      ..lineTo(w * 0.50, h * 0.71)
      ..lineTo(w * 0.28, h * 0.47)
      ..lineTo(w * 0.42, h * 0.47)
      ..close();
    canvas.drawPath(path, arrowPaint);

    // Subtle cyan vault base bar
    final barPaint = Paint()
      ..color = AppColors.cyan
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.085
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawLine(
      Offset(w * 0.29, h * 0.79),
      Offset(w * 0.71, h * 0.79),
      barPaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
