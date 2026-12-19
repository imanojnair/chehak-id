import 'package:material_ui/material_ui.dart';

class MiniBirdIcon extends StatelessWidget {
  final Color color;

  const MiniBirdIcon({super.key, required this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 15,
      height: 15,
      child: CustomPaint(painter: _BirdIconPainter(color)),
    );
  }
}

class _BirdIconPainter extends CustomPainter {
  final Color color;

  const _BirdIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 15.0;
    final sy = size.height / 15.0;
    Offset pt(double x, double y) => Offset(x * sx, y * sy);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final body = Path()
      ..moveTo(1.5 * sx, 11.4 * sy)
      ..quadraticBezierTo(4.8 * sx, 7.6 * sy, 7.5 * sx, 5.6 * sy)
      ..quadraticBezierTo(8.8 * sx, 2.8 * sy, 10.6 * sx, 3.0 * sy)
      ..quadraticBezierTo(11.8 * sx, 3.2 * sy, 12.1 * sx, 4.4 * sy)
      ..lineTo(13.8 * sx, 4.9 * sy)
      ..lineTo(12.0 * sx, 5.6 * sy)
      ..quadraticBezierTo(11.8 * sx, 9.2 * sy, 8.2 * sx, 10.8 * sy)
      ..lineTo(4.2 * sx, 11.2 * sy)
      ..close();
    canvas.drawPath(body, stroke);

    final wing = Path()
      ..moveTo(5.2 * sx, 9.4 * sy)
      ..quadraticBezierTo(7.4 * sx, 7.2 * sy, 9.4 * sx, 7.6 * sy)
      ..quadraticBezierTo(8.4 * sx, 9.6 * sy, 5.2 * sx, 9.4 * sy);
    canvas.drawPath(wing, stroke);

    canvas.drawLine(pt(7.8, 10.8), pt(7.6, 13.0), stroke);
    canvas.drawLine(pt(9.3, 10.5), pt(9.3, 13.0), stroke);
    canvas.drawLine(pt(6.2, 13.0), pt(10.8, 13.0), stroke);

    final eye = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawCircle(pt(10.6, 4.3), 0.7 * sx, eye);
  }

  @override
  bool shouldRepaint(covariant _BirdIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
