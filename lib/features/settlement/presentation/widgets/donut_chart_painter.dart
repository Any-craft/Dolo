import 'dart:math';
import 'package:flutter/material.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';

class SpendsDonutChart extends StatelessWidget {
  final Map<String, double> categories;
  final String? centerTitle;
  final String? centerSubtitle;
  final bool isOverBudget;

  const SpendsDonutChart({
    super.key,
    required this.categories,
    this.centerTitle,
    this.centerSubtitle,
    this.isOverBudget = false,
  });

  @override
  Widget build(BuildContext context) {
    final double total = categories.values.fold(0, (sum, val) => sum + val);
    final isDark = context.isDark;

    return AspectRatio(
      aspectRatio: 1.25,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: DonutChartPainter(
                categories: categories,
                total: total,
                trackColor: AppColors.pill(isDark),
              ),
            ),
          ),
          if (centerTitle != null || centerSubtitle != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 56),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (centerTitle != null)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        centerTitle!,
                        style: AppTypography.heroBalance.copyWith(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: isOverBudget
                              ? AppColors.roseInk(isDark)
                              : AppColors.ink(isDark),
                        ),
                      ),
                    ),
                  if (centerSubtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      centerSubtitle!,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: AppTypography.caption.copyWith(
                        fontSize: 12.5,
                        color: AppColors.muted(isDark),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class DonutChartPainter extends CustomPainter {
  final Map<String, double> categories;
  final double total;
  final Color trackColor;

  DonutChartPainter({
    required this.categories,
    required this.total,
    this.trackColor = const Color(0xFFE5E7EB),
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = min(size.width / 2, size.height / 2) - 16;
    final strokeWidth = radius * 0.28;
    final rect = Rect.fromCircle(center: center, radius: radius - strokeWidth / 2);

    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = trackColor;
    canvas.drawArc(rect, 0, 2 * pi, false, trackPaint);

    if (total <= 0) return;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.butt;

    final gap = categories.length > 1 ? 0.035 : 0.0;
    double startAngle = -pi / 2;

    categories.forEach((name, amount) {
      final rawSweep = (amount / total) * 2 * pi;
      final sweepAngle = max(0.0, rawSweep - gap);
      paint.color = AppColors.category(name);

      canvas.drawArc(rect, startAngle + gap / 2, sweepAngle, false, paint);
      startAngle += rawSweep;
    });
  }

  @override
  bool shouldRepaint(covariant DonutChartPainter oldDelegate) =>
      oldDelegate.total != total ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.categories != categories;
}