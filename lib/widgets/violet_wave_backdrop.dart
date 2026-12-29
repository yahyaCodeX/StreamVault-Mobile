import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Lightweight translucent violet wave/ribbon layered across the top-right
/// behind the header and hero with a subtle continuous drift.
class VioletWaveBackdrop extends StatefulWidget {
  const VioletWaveBackdrop({super.key});

  @override
  State<VioletWaveBackdrop> createState() => _VioletWaveBackdropState();
}

class _VioletWaveBackdropState extends State<VioletWaveBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return CustomPaint(
              painter: _VioletWavePainter(
                phase: _controller.value,
                isDark: isDark,
              ),
              size: Size.infinite,
            );
          },
        ),
      ),
    );
  }
}

class _VioletWavePainter extends CustomPainter {
  const _VioletWavePainter({
    required this.phase,
    required this.isDark,
  });

  final double phase;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = math.min(size.height * 0.42, 340.0);
    final drift = (phase - 0.5) * 18.0;

    // Soft top-right ambient ribbon 1
    final path1 = Path()
      ..moveTo(w * 0.18, 0)
      ..cubicTo(
        w * 0.44,
        h * 0.22 + drift,
        w * 0.72,
        h * 0.14 - drift * 0.6,
        w,
        h * 0.52 + drift * 0.4,
      )
      ..lineTo(w, 0)
      ..close();

    final paint1 = Paint()
      ..shader = LinearGradient(
        colors: isDark
            ? [
                const Color(0xFF9E7AFF).withValues(alpha: 0.16),
                const Color(0xFF6A3DF5).withValues(alpha: 0.05),
              ]
            : [
                const Color(0xFF6D4AFF).withValues(alpha: 0.13),
                const Color(0xFF9E7AFF).withValues(alpha: 0.03),
              ],
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    canvas.drawPath(path1, paint1);

    // Secondary overlapping ribbon 2
    final path2 = Path()
      ..moveTo(w * 0.36, 0)
      ..cubicTo(
        w * 0.58,
        h * 0.32 - drift * 0.7,
        w * 0.80,
        h * 0.38 + drift * 0.5,
        w,
        h * 0.74 - drift * 0.3,
      )
      ..lineTo(w, 0)
      ..close();

    final paint2 = Paint()
      ..shader = LinearGradient(
        colors: isDark
            ? [
                const Color(0xFF6A3DF5).withValues(alpha: 0.14),
                const Color(0xFF48D9D0).withValues(alpha: 0.04),
              ]
            : [
                const Color(0xFF4D2FE0).withValues(alpha: 0.09),
                const Color(0xFF6D4AFF).withValues(alpha: 0.02),
              ],
        begin: Alignment.topCenter,
        end: Alignment.bottomRight,
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    canvas.drawPath(path2, paint2);
  }

  @override
  bool shouldRepaint(_VioletWavePainter oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.isDark != isDark;
}
