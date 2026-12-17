import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'mascot_animation_controller.dart';
import 'mascot_state.dart';

/// حرف F هلامي تفاعلي، مرسوم بالكامل؛ لا يعتمد على صورة أو ملف خارجي.
class FloosyMascot extends StatefulWidget {
  final MascotState state;
  final double height;
  final ValueNotifier<double> audioLevel;
  final String semanticLabel;
  const FloosyMascot({
    super.key,
    required this.state,
    required this.audioLevel,
    this.height = 136,
    required this.semanticLabel,
  });

  @override
  State<FloosyMascot> createState() => _FloosyMascotState();
}

/// يدير دورة حياة الرسم ويوقف الحركة عند مغادرة التطبيق أو تعطيلها.
class _FloosyMascotState extends State<FloosyMascot>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final animation = MascotAnimationController(vsync: this);
  bool foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    animation.configure(
      next: widget.state,
      animate:
          foreground &&
          !MediaQuery.disableAnimationsOf(context) &&
          TickerMode.valuesOf(context).enabled,
    );
    return Semantics(
      label: widget.semanticLabel,
      button: true,
      onTap: animation.tap,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        height: widget.height,
        child: Center(
          child: AspectRatio(
            aspectRatio: 1.25,
            child: LayoutBuilder(
              builder: (_, box) {
                void track(Offset p) => animation.look(
                  Offset(
                    (p.dx / box.maxWidth - .5) * 2,
                    (p.dy / box.maxHeight - .5) * 2,
                  ),
                );
                return MouseRegion(
                  onHover: (e) => track(e.localPosition),
                  onExit: (_) => animation.look(Offset.zero),
                  child: GestureDetector(
                    onTapDown: (e) => track(e.localPosition),
                    onPanUpdate: (e) => track(e.localPosition),
                    onTap: animation.tap,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: FloosyMascotPainter(
                          animation: animation,
                          audioLevel: widget.audioLevel,
                          dark: Theme.of(context).brightness == Brightness.dark,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// هندسة الوجه ثابتة في شرائط F: العينان في الأعلى والفم في المنتصف.
class FloosyMascotPainter extends CustomPainter {
  final MascotAnimationController animation;
  final ValueNotifier<double> audioLevel;
  final bool dark;
  static const eyeCenters = [Offset(111, 49), Offset(146, 49)];
  static const mouthCenter = Offset(114, 99);
  static const upperBar = Rect.fromLTWH(78, 23, 96, 49);
  static const middleBar = Rect.fromLTWH(78, 80, 71, 37);

  FloosyMascotPainter({
    required this.animation,
    required this.audioLevel,
    required this.dark,
  }) : super(repaint: Listenable.merge([animation, audioLevel]));

  /// مسار موحّد بزوايا مستديرة؛ سماكة الجذع لا تحمل ملامح الوجه.
  static Path body() => Path()
    ..moveTo(64, 23)
    ..lineTo(158, 23)
    ..quadraticBezierTo(176, 23, 176, 41)
    ..lineTo(176, 52)
    ..quadraticBezierTo(176, 70, 158, 70)
    ..lineTo(94, 70)
    ..lineTo(94, 80)
    ..lineTo(133, 80)
    ..quadraticBezierTo(151, 80, 151, 98)
    ..lineTo(151, 101)
    ..quadraticBezierTo(151, 119, 133, 119)
    ..lineTo(94, 119)
    ..lineTo(94, 165)
    ..quadraticBezierTo(94, 183, 76, 183)
    ..lineTo(64, 183)
    ..quadraticBezierTo(46, 183, 46, 165)
    ..lineTo(46, 41)
    ..quadraticBezierTo(46, 23, 64, 23)
    ..close();

  /// يرسم العمق والإضاءة والظل ثم الوجه فوق نفس تحويل الجسم.
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate((size.width - size.height * 1.25) / 2, 0);
    canvas.scale(size.height / 220);
    final a = animation, t = a.reducedMotion ? 0.0 : a.seconds;
    final level = audioLevel.value;
    final listening =
        a.state == MascotState.listening ||
        a.state == MascotState.recordingLocked;
    final processing =
        a.state == MascotState.thinking || a.state == MascotState.analyzing;
    final reaction = a.reaction;
    final bounce = math.sin(reaction * math.pi) * 13;
    final rise = a.float * 3 - bounce;
    canvas.drawOval(
      Rect.fromCenter(
        center: const Offset(121, 202),
        width: 91 - rise,
        height: 13,
      ),
      Paint()
        ..color = const Color(0xFF15B59D).withValues(alpha: dark ? .18 : .13)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawCircle(
      const Offset(120, 103),
      96,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFF29E2B5).withValues(alpha: .13),
            Colors.transparent,
          ],
        ).createShader(const Rect.fromLTWH(24, 7, 192, 192)),
    );
    for (var i = 0; i < 7; i++) {
      final angle = i * math.pi * 2 / 7 + t * .09;
      final p = Offset(
        123 + math.cos(angle) * (90 + i % 2 * 7),
        105 + math.sin(angle) * 74,
      );
      final paint = Paint()
        ..color = const Color(0xFF50DEBC).withValues(alpha: .25 + i % 3 * .12);
      if (processing && i.isEven) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: p, width: 7, height: 10),
            const Radius.circular(2),
          ),
          paint,
        );
      } else {
        canvas.drawCircle(p, i.isEven ? 2 : 1.1, paint);
      }
    }
    canvas.save();
    canvas.translate(120, 106 + rise);
    canvas.rotate(
      (a.reducedMotion ? 0 : math.sin(t * .95) * .025) +
          a.gaze.dx * .035 -
          reaction * .1,
    );
    final pulse = listening ? level * .035 : 0.0;
    canvas.scale(1 + pulse + reaction * .04, 1 - pulse * .4 + reaction * .04);
    canvas.translate(-120, -106);
    final path = body();
    canvas.drawShadow(
      path.shift(const Offset(5, 9)),
      const Color(0xFF001E1B),
      11,
      true,
    );
    for (var depth = 8; depth >= 1; depth--) {
      canvas.drawPath(
        path.shift(Offset(depth * .85, depth * .75)),
        Paint()
          ..color = Color.lerp(
            const Color(0xFF066D5E),
            const Color(0xFF19B78C),
            1 - depth / 10,
          )!,
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFC9FFE8),
            Color(0xFF64ECC0),
            Color(0xFF20C49B),
            Color(0xFF078B70),
          ],
          stops: [0, .25, .65, 1],
        ).createShader(const Rect.fromLTWH(46, 23, 130, 160)),
    );
    canvas.save();
    canvas.clipPath(path);
    canvas.drawOval(
      const Rect.fromLTWH(28, -17, 168, 78),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xC0FFFFFF), Color(0x00FFFFFF)],
        ).createShader(const Rect.fromLTWH(28, 10, 168, 60)),
    );
    canvas.drawPath(
      Path()
        ..moveTo(58, 76)
        ..lineTo(58, 157)
        ..quadraticBezierTo(58, 169, 70, 170),
      Paint()
        ..color = Colors.white.withValues(alpha: .32)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 5,
    );
    canvas.drawPath(
      Path()
        ..moveTo(65, 31)
        ..quadraticBezierTo(108, 27, 156, 32),
      Paint()
        ..color = Colors.white.withValues(alpha: .65)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3,
    );
    canvas.restore();
    final previous = MascotExpression.forState(a.previous);
    final current = MascotExpression.forState(
      reaction > .1 ? MascotState.surprised : a.state,
    );
    double blend(double x, double y) => ui.lerpDouble(x, y, a.transition)!;
    final eyeScale = blend(previous.eyes, current.eyes);
    for (var i = 0; i < 2; i++) {
      final center = eyeCenters[i];
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(1, (1 - a.blink * .94) * eyeScale);
      canvas.drawOval(
        const Rect.fromLTWH(-12, -15, 24, 30),
        Paint()
          ..shader = const LinearGradient(
            colors: [Colors.white, Color(0xFFD4F8EB)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ).createShader(const Rect.fromLTWH(-12, -15, 24, 30)),
      );
      final pupil = Offset(
        a.gaze.dx * 3.1 + (processing ? -1 : 0),
        a.gaze.dy * 3,
      );
      canvas.drawOval(
        Rect.fromCenter(center: pupil, width: 10, height: 15),
        Paint()..color = const Color(0xFF093F3B),
      );
      canvas.drawCircle(
        pupil + const Offset(-1.8, -3.3),
        2.4,
        Paint()..color = Colors.white,
      );
      canvas.drawCircle(
        pupil + const Offset(2, 2),
        1,
        Paint()..color = const Color(0xFF6CDCCA),
      );
      canvas.restore();
      final brow = blend(previous.brows, current.brows) * (i == 0 ? 2 : -1.2);
      canvas.drawPath(
        Path()
          ..moveTo(center.dx - 8, 30 + brow)
          ..quadraticBezierTo(center.dx, 26 + brow, center.dx + 8, 29 + brow),
        Paint()
          ..color = const Color(0xFF117361)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 2.3,
      );
    }
    canvas.drawOval(
      const Rect.fromLTWH(95, 65, 13, 4),
      Paint()..color = const Color(0x66FF9FA6),
    );
    canvas.drawOval(
      const Rect.fromLTWH(153, 64, 12, 4),
      Paint()..color = const Color(0x66FF9FA6),
    );
    var openness = blend(previous.mouth, current.mouth);
    // تحريك الفم صوتيًا يتطلب شدة حقيقية؛ لا نولّد شدة وهمية للنطق.
    if (listening || a.state == MascotState.speaking) openness += level * .55;
    final smile = blend(previous.smile, current.smile);
    canvas.drawPath(
      Path()
        ..moveTo(103, 96)
        ..quadraticBezierTo(114, 96 + smile * 12, 125, 96),
      Paint()
        ..color = const Color(0xFF08594B)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.6,
    );
    if (openness > .15) {
      canvas.drawOval(
        Rect.fromCenter(
          center: mouthCenter,
          width: 15,
          height: 3 + openness * 11,
        ),
        Paint()..color = const Color(0xFF084F45),
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: mouthCenter + const Offset(0, 3),
          width: 8,
          height: 3,
        ),
        Paint()..color = const Color(0xFFFAACB1),
      );
    }
    if (processing) {
      for (var i = 0; i < 3; i++) {
        canvas.drawCircle(
          Offset(106 + i * 12, 11 - math.sin(t * 4 - i) * 2),
          2,
          Paint()..color = const Color(0xFF7CE9CB),
        );
      }
    }
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant FloosyMascotPainter oldDelegate) =>
      oldDelegate.animation != animation ||
      oldDelegate.audioLevel != audioLevel ||
      oldDelegate.dark != dark;
}
