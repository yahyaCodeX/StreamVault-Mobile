import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Animated striped progress bar for active downloads and processing jobs.
class AnimatedStripedProgressBar extends StatefulWidget {
  const AnimatedStripedProgressBar({
    super.key,
    required this.progress,
    this.isActive = false,
    this.isCompleted = false,
    this.isError = false,
    this.height = 10,
  });

  final double progress;
  final bool isActive;
  final bool isCompleted;
  final bool isError;
  final double height;

  @override
  State<AnimatedStripedProgressBar> createState() =>
      _AnimatedStripedProgressBarState();
}

class _AnimatedStripedProgressBarState
    extends State<AnimatedStripedProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (widget.isActive) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant AnimatedStripedProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.isActive && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final trackColor = isDark
        ? AppColors.darkInput
        : AppColors.lightElevated;
    final clamped = widget.progress.clamp(0.0, 1.0);

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.height),
      child: Container(
        height: widget.height,
        width: double.infinity,
        color: trackColor,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final fillWidth = constraints.maxWidth * clamped;
            return Align(
              alignment: Alignment.centerLeft,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: fillWidth,
                height: widget.height,
                decoration: BoxDecoration(
                  gradient: widget.isCompleted
                      ? const LinearGradient(
                          colors: [AppColors.emerald, Color(0xFF5EEAD4)],
                        )
                      : widget.isError
                          ? const LinearGradient(
                              colors: [AppColors.rose, Color(0xFFFF8FA3)],
                            )
                          : (isDark
                              ? AppColors.brandGradient
                              : AppColors.lightBrandGradient),
                ),
                child: widget.isActive
                    ? AnimatedBuilder(
                        animation: _controller,
                        builder: (context, _) {
                          return CustomPaint(
                            painter: _StripePainter(
                              offsetFactor: _controller.value,
                            ),
                          );
                        },
                      )
                    : null,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _StripePainter extends CustomPainter {
  _StripePainter({required this.offsetFactor});
  final double offsetFactor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.18)
      ..style = PaintingStyle.fill;

    const stripeWidth = 10.0;
    const period = 20.0;
    final shift = offsetFactor * period;

    for (double x = -period + shift; x < size.width + period; x += period) {
      final path = Path()
        ..moveTo(x, size.height)
        ..lineTo(x + stripeWidth, size.height)
        ..lineTo(x + stripeWidth + 8, 0)
        ..lineTo(x + 8, 0)
        ..close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StripePainter oldDelegate) =>
      oldDelegate.offsetFactor != offsetFactor;
}
