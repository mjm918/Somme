import 'package:flutter/widgets.dart';

/// Icons that are filled shapes, drawn here: the line icon set has no
/// filled ones. Each is drawn in a 24 by 24 box and takes one plain color.
enum FilledShape { spark, shield, warning }

class FilledIcon extends StatelessWidget {
  const FilledIcon(this.shape, {super.key, required this.size, required this.color});
  final FilledShape shape;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _FilledPainter(shape, color)),
  );
}

class _FilledPainter extends CustomPainter {
  const _FilledPainter(this.shape, this.color);
  final FilledShape shape;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    switch (shape) {
      case FilledShape.spark:
        // A star with four points and soft inner corners.
        final star = Path()
          ..moveTo(12, 2)
          ..lineTo(14.3, 8.2)
          ..quadraticBezierTo(14.7, 9.3, 15.8, 9.7)
          ..lineTo(22, 12)
          ..lineTo(15.8, 14.3)
          ..quadraticBezierTo(14.7, 14.7, 14.3, 15.8)
          ..lineTo(12, 22)
          ..lineTo(9.7, 15.8)
          ..quadraticBezierTo(9.3, 14.7, 8.2, 14.3)
          ..lineTo(2, 12)
          ..lineTo(8.2, 9.7)
          ..quadraticBezierTo(9.3, 9.3, 9.7, 8.2)
          ..close();
        canvas.drawPath(star, paint);
      case FilledShape.shield:
        final shield = Path()
          ..moveTo(12, 2.2)
          ..lineTo(19.5, 5)
          ..lineTo(19.5, 11.2)
          ..cubicTo(19.5, 16.1, 16.4, 20.1, 12, 21.8)
          ..cubicTo(7.6, 20.1, 4.5, 16.1, 4.5, 11.2)
          ..lineTo(4.5, 5)
          ..close();
        canvas.drawPath(shield, paint);
      case FilledShape.warning:
        final triangle = Path()
          ..moveTo(12, 2.8)
          ..cubicTo(12.6, 2.8, 13.1, 3.1, 13.4, 3.6)
          ..lineTo(21.7, 18.2)
          ..cubicTo(22.3, 19.3, 21.5, 20.6, 20.3, 20.6)
          ..lineTo(3.7, 20.6)
          ..cubicTo(2.5, 20.6, 1.7, 19.3, 2.3, 18.2)
          ..lineTo(10.6, 3.6)
          ..cubicTo(10.9, 3.1, 11.4, 2.8, 12, 2.8)
          ..close();
        // The mark is cut out, so what is behind shows through it.
        final mark = Path()
          ..addRect(const Rect.fromLTWH(11, 9, 2, 5.5))
          ..addRect(const Rect.fromLTWH(11, 16.2, 2, 2));
        canvas.drawPath(Path.combine(PathOperation.difference, triangle, mark), paint);
    }
  }

  @override
  bool shouldRepaint(_FilledPainter old) => old.shape != shape || old.color != color;
}
