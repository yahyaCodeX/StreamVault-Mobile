import 'package:flutter/material.dart';

/// Custom glossy tilted clapperboard graphic with a gentle float animation.
class ClapperboardGraphic extends StatefulWidget {
  const ClapperboardGraphic({super.key, this.size = 76});

  final double size;

  @override
  State<ClapperboardGraphic> createState() => _ClapperboardGraphicState();
}

class _ClapperboardGraphicState extends State<ClapperboardGraphic>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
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
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final dy = (Curves.easeInOutSine.transform(_controller.value) - 0.5) * 5.0;
          return Transform.translate(
            offset: Offset(0, dy),
            child: child,
          );
        },
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: CustomPaint(
            painter: _ClapperboardPainter(isDark: isDark),
          ),
        ),
      ),
    );
  }
}

class _ClapperboardPainter extends CustomPainter {
  const _ClapperboardPainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Soft glow behind the clapperboard
    final glowPaint = Paint()
      ..color = const Color(0xFF6D4AFF).withValues(alpha: isDark ? 0.28 : 0.18)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14);
    canvas.drawCircle(Offset(w * 0.5, h * 0.54), w * 0.34, glowPaint);

    canvas.save();
    canvas.translate(w * 0.5, h * 0.54);
    canvas.rotate(-0.14); // Subtle tilt
    canvas.translate(-w * 0.5, -h * 0.54);

    // Main clapperboard body
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.16, h * 0.34, w * 0.68, h * 0.48),
      Radius.circular(w * 0.10),
    );
    final bodyPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF8E6FFF), Color(0xFF4D2FE0)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(bodyRect.outerRect);
    canvas.drawRRect(bodyRect, bodyPaint);

    // Glossy inner highlight
    final glossPaint = Paint()
      ..shader = LinearGradient(
        colors: [
          Colors.white.withValues(alpha: 0.28),
          Colors.white.withValues(alpha: 0.0),
        ],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(bodyRect.outerRect);
    canvas.drawRRect(bodyRect, glossPaint);

    // Subtle border
    final borderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.32)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawRRect(bodyRect, borderPaint);

    // Tilted top clap bar
    canvas.save();
    canvas.translate(w * 0.16, h * 0.34);
    canvas.rotate(-0.16);
    final clapRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, -h * 0.13, w * 0.68, h * 0.13),
      Radius.circular(w * 0.05),
    );
    final clapPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF2B1C5C), Color(0xFF6D4AFF)],
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
      ).createShader(clapRect.outerRect);
    canvas.drawRRect(clapRect, clapPaint);
    canvas.drawRRect(clapRect, borderPaint);

    // Diagonal white clapper stripes
    final stripePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.85)
      ..style = PaintingStyle.fill;
    for (var i = 0; i < 3; i++) {
      final sx = w * (0.10 + i * 0.19);
      final stripe = Path()
        ..moveTo(sx, -h * 0.13)
        ..lineTo(sx + w * 0.08, -h * 0.13)
        ..lineTo(sx + w * 0.03, 0)
        ..lineTo(sx - w * 0.05, 0)
        ..close();
      canvas.drawPath(stripe, stripePaint);
    }
    canvas.restore();

    // Play triangle inside body
    final playPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final playPath = Path()
      ..moveTo(w * 0.44, h * 0.49)
      ..lineTo(w * 0.61, h * 0.58)
      ..lineTo(w * 0.44, h * 0.67)
      ..close();
    canvas.drawPath(playPath, playPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_ClapperboardPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
