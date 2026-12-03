import 'package:flutter/material.dart';

/// The four-colour Google "G", drawn with a custom painter so the app does not
/// depend on an extra image asset.
class GoogleGMark extends StatelessWidget {
  final double size;

  const GoogleGMark({super.key, this.size = 22});

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _GoogleGMarkPainter()),
    );
  }
}

class _GoogleGMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width * 0.39;
    final stroke = size.width * 0.18;
    final ring = Rect.fromCircle(center: center, radius: radius);
    const colors = [
      Color(0xFF4285F4), // Blue
      Color(0xFF34A853), // Green
      Color(0xFFFBBC05), // Yellow
      Color(0xFFEA4335), // Red
    ];
    const starts = [-0.78, 0.78, 2.35, 3.92];

    for (var i = 0; i < colors.length; i++) {
      final paint = Paint()
        ..color = colors[i]
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(ring, starts[i], 1.48, false, paint);
    }

    canvas.drawLine(
      Offset(center.dx + radius * 0.04, center.dy),
      Offset(size.width - stroke * 0.15, center.dy),
      Paint()
        ..color = const Color(0xFF4285F4)
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt,
    );
  }

  @override
  bool shouldRepaint(covariant _GoogleGMarkPainter oldDelegate) => false;
}
