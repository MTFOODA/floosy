import 'package:flutter/material.dart';

class FloosyAIAvatar extends StatelessWidget {
  final double size;
  const FloosyAIAvatar({super.key, this.size = 36});
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Floosy AI',
    image: true,
    child: Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF185779), Color(0xFF062C49), Color(0xFF021D36)],
        ),
        shape: BoxShape.circle,
        border: Border.fromBorderSide(BorderSide(color: Color(0x5500D4C2))),
      ),
      child: ExcludeSemantics(
        child: CustomPaint(
          size: Size.square(size * .78),
          painter: const _FloosyFMark(),
        ),
      ),
    ),
  );
}

/// A font-independent monogram: rounded wallet spine, angled card edges and a
/// turquoise folded top bar, matching the navy/teal Floosy wallet identity.
class _FloosyFMark extends CustomPainter {
  const _FloosyFMark();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    final body = Path()
      ..moveTo(29, 20)
      ..lineTo(78, 20)
      ..quadraticBezierTo(82, 20, 79, 24)
      ..lineTo(70, 36)
      ..lineTo(44, 36)
      ..quadraticBezierTo(40, 36, 40, 40)
      ..lineTo(40, 47)
      ..lineTo(68, 47)
      ..quadraticBezierTo(71, 47, 69, 50)
      ..lineTo(60, 62)
      ..lineTo(40, 62)
      ..lineTo(40, 78)
      ..quadraticBezierTo(40, 85, 33, 85)
      ..lineTo(27, 85)
      ..quadraticBezierTo(22, 85, 22, 79)
      ..lineTo(22, 29)
      ..quadraticBezierTo(22, 20, 29, 20)
      ..close();
    canvas.drawPath(body, Paint()..color = const Color(0xFFF5FDFF));
    final card = Path()
      ..moveTo(32, 17)
      ..lineTo(79, 17)
      ..quadraticBezierTo(84, 17, 81, 21)
      ..lineTo(71, 34)
      ..lineTo(31, 34)
      ..quadraticBezierTo(25, 34, 27, 28)
      ..lineTo(29, 21)
      ..quadraticBezierTo(30, 17, 32, 17)
      ..close();
    canvas.drawPath(
      card,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF62F4DE), Color(0xFF00CCBC), Color(0xFF009DAB)],
        ).createShader(const Rect.fromLTWH(27, 17, 56, 20)),
    );
    canvas.drawPath(
      Path()
        ..moveTo(31, 34)
        ..lineTo(43, 34)
        ..lineTo(40, 42)
        ..close(),
      Paint()..color = const Color(0xFF087F95),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FloosyFMark oldDelegate) => false;
}
