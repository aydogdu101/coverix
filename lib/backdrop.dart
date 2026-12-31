import 'package:flutter/material.dart';

/// The window's backdrop, in the manner of XEEP Vault's: a dark navy light
/// with a warm glow in one corner, and the app icon's sunglasses drawn very
/// large and faint. It shows wherever the video does not cover the window.
class BackdropPainter extends CustomPainter {
  const BackdropPainter();

  // The lens outline of design/icon.svg, in the icon's 100 x 100 space.
  static Path _lens(double cx) {
    final p = Path()
      ..moveTo(0, -16.5)
      ..cubicTo(11.5, -16.5, 20, -10.5, 20, -1)
      ..cubicTo(20, 9.5, 12, 16.5, 0, 16.5)
      ..cubicTo(-12, 16.5, -20, 9.5, -20, -1)
      ..cubicTo(-20, -10.5, -11.5, -16.5, 0, -16.5)
      ..close();
    return p.transform((Matrix4.translationValues(cx, 51, 0)..scaleByDouble(.9, 1.08, 1, 1)).storage);
  }

  static RRect _pill(Offset c) =>
      RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: 15.2, height: 6.6), const Radius.circular(3.3));

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawRect(
        all,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-.4, -1),
            radius: 1.3,
            colors: [Color(0xFF2B3672), Color(0xFF131838), Color(0xFF0A0D1F)],
            stops: [0, .55, 1],
          ).createShader(all));
    canvas.drawRect(
        all,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(.8, 1.5),
            radius: .9,
            colors: [Color(0x59CC2A1C), Color(0x00CC2A1C)],
          ).createShader(all));

    // The glasses span 79 x 36 icon units; make them wider than the window
    // Tall enough that the rims run well into the top row and the controls.
    final k = (size.width * 1.3 / 79).clamp(size.height * 1.0 / 36, double.infinity);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(k);
    canvas.translate(-50, -51);

    final glass = Paint()..color = const Color(0x8C0A0D1F);
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..color = const Color(0x42E2B04A);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 / k
      ..strokeCap = StrokeCap.round
      ..color = const Color(0x80E2B04A);
    final bridge = Path()
      ..moveTo(44.5, 45)
      ..cubicTo(47, 39, 53, 39, 55.5, 45);
    canvas.drawPath(bridge, rim..strokeCap = StrokeCap.round);
    for (final cx in const [28.5, 71.5]) {
      final lens = _lens(cx);
      canvas.drawPath(lens, glass);
      canvas.drawPath(lens, rim);
      canvas.drawPath(lens, line);
      // glare streaks across the glass
      canvas.save();
      canvas.clipPath(lens);
      final dx = cx - 28.5;
      canvas.drawPath(
          Path()..addPolygon([Offset(13 + dx, 33), Offset(21 + dx, 33), Offset(41 + dx, 70), Offset(33 + dx, 70)], true),
          Paint()..color = const Color(0x0FFFFFFF));
      canvas.drawPath(
          Path()
            ..addPolygon([Offset(24 + dx, 33), Offset(27.5 + dx, 33), Offset(47.5 + dx, 70), Offset(44 + dx, 70)], true),
          Paint()..color = const Color(0x0AFFFFFF));
      canvas.restore();
    }
    // the two pills, as faint as the rest
    void pill(Offset c, double angle, Color fill) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(angle);
      canvas.drawRRect(_pill(Offset.zero), Paint()..color = fill);
      canvas.restore();
    }

    pill(const Offset(28.5, 52), .157, const Color(0x38E0453A));
    pill(const Offset(71.5, 52), -.157, const Color(0x384D6FD6));
    canvas.restore();
  }

  @override
  bool shouldRepaint(BackdropPainter oldDelegate) => false;
}
