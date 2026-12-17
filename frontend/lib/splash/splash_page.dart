import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/providers/login_provider.dart';

class SplashPage extends ConsumerStatefulWidget {
  const SplashPage({super.key});

  @override
  ConsumerState<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends ConsumerState<SplashPage> {
  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      await ref.read(loginProvider.notifier).initializeAuth();
    } catch (_) {
      // Fall through to the existing session check.
    }
    if (!mounted) return;
    final token = await ref.read(loginProvider.notifier).getValidToken();
    if (!mounted) return;
    Navigator.pushReplacementNamed(context, token == null ? '/login' : '/main');
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.55, 1],
            colors: dark
                ? const [
                    Color(0xFF0B1120),
                    Color(0xFF102839),
                    Color(0xFF245568),
                  ]
                : const [
                    Color(0xFFE8F8F3),
                    Color(0xFFF9FDFA),
                    Color(0xFFFCF8ED),
                  ],
          ),
        ),
        child: CustomPaint(
          painter: _Village(dark),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final side = math.min(
                  320.0,
                  constraints.biggest.shortestSide * 0.70,
                );
                return _Wordmark(side: side, dark: dark);
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark({required this.side, required this.dark});

  final double side;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final ink = dark ? const Color(0xFF78E7C1) : const Color(0xFF0B785B);
    final still = MediaQuery.disableAnimationsOf(context);

    return Align(
      alignment: const Alignment(0, -0.21),
      child: Semantics(
        label: context.l10n.tr('app.name'),
        role: SemanticsRole.loadingSpinner,
        excludeSemantics: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // The bundled square has transparent margins above and below
            // its wordmark. Reserve the visible height before decoding.
            Align(
              heightFactor: 0.46,
              child: Image.asset(
                'assets/images/splash1.png',
                width: side,
                height: side,
                color: ink,
                colorBlendMode: BlendMode.srcIn,
              ),
            ),
            SizedBox(height: side * 0.1),
            SizedBox(
              width: side * 0.30,
              height: math.min(20.0, side * 0.15),
              child: Center(
                child: still
                    ? Icon(Icons.more_horiz_rounded, color: ink, size: 20)
                    : RepaintBoundary(
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          color: ink,
                          backgroundColor: ink.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// A static landscape echoes the house in the logo. The illustration is drawn
// in a 390 × 230 artboard; the hills continue to both edges on wide displays.
class _Village extends CustomPainter {
  const _Village(this.dark);
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scale = math.min(size.width / 390, size.height / 660);
    final stretch = size.width / (390 * scale);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(0, size.height - 230 * scale);
    canvas.scale(scale);

    final paint = Paint();
    void hill(Path path, Color color) {
      // Stretch only the terrain. Trees and houses keep their proportions.
      canvas.save();
      canvas.scale(stretch, 1);
      path
        ..lineTo(390, 231)
        ..lineTo(0, 231)
        ..close();
      canvas.drawPath(path, paint..color = color);
      canvas.restore();
    }

    final distant = dark ? const Color(0xFF285768) : const Color(0xFFC4E6DC);
    final middle = dark ? const Color(0xFF20606A) : const Color(0xFF8ECDCA);
    final meadow = dark ? const Color(0xFF174A52) : const Color(0xFF62B6A4);
    final forest = dark ? const Color(0xFF102F3C) : const Color(0xFF228A7B);

    canvas.save();
    canvas.translate((stretch - 1) * 195, 0);
    _sky(canvas);
    canvas.restore();
    hill(
      Path()
        ..moveTo(0, 80)
        ..cubicTo(74, 66, 135, 129, 218, 93)
        ..cubicTo(276, 67, 311, 54, 390, 84),
      distant,
    );
    hill(
      Path()
        ..moveTo(0, 116)
        ..cubicTo(118, 54, 156, 149, 253, 115)
        ..quadraticBezierTo(321, 91, 390, 108),
      middle,
    );

    _tree(canvas, 276 * stretch, 134, 34, meadow);
    _tree(canvas, 357 * stretch, 125, 39, meadow);
    _house(canvas, 302 * stretch, 130, 0.58);
    _house(canvas, 332 * stretch, 126, 0.43);
    hill(
      Path()
        ..moveTo(0, 146)
        ..cubicTo(152, 202, 226, 115, 390, 123),
      meadow,
    );

    _tree(canvas, 30 * stretch, 155, 64, forest);
    _tree(canvas, 52 * stretch, 157, 45, forest);
    _tree(canvas, 145 * stretch, 160, 41, forest);
    _house(canvas, 95 * stretch, 154, 1.12);
    hill(
      Path()
        ..moveTo(0, 151)
        ..cubicTo(159, 134, 222, 198, 390, 183),
      forest,
    );

    canvas.save();
    canvas.scale(stretch, 1);
    canvas.drawPath(
      Path()
        ..moveTo(99, 149)
        ..cubicTo(249, 161, 86, 185, 237, 231)
        ..lineTo(158, 231)
        ..cubicTo(98, 180, 220, 167, 91, 149)
        ..close(),
      paint..color = dark ? const Color(0xFF28717B) : const Color(0xFFA0DBBE),
    );
    canvas.restore();

    hill(
      Path()
        ..moveTo(0, 230)
        ..cubicTo(182, 272, 268, 137, 390, 153),
      dark ? const Color(0xFF0A212F) : const Color(0xFF106A63),
    );
    canvas.restore();
  }

  void _sky(Canvas canvas) {
    final paint = Paint();
    if (dark) {
      paint.color = const Color(0xFFFFE9BB);
      canvas.drawPath(
        Path.combine(
          PathOperation.difference,
          Path()..addOval(
            Rect.fromCircle(center: const Offset(215, 56), radius: 26),
          ),
          Path()..addOval(
            Rect.fromCircle(center: const Offset(228, 47), radius: 25),
          ),
        ),
        paint,
      );
      for (final star in const [
        Offset(42, 29),
        Offset(129, 68),
        Offset(181, 24),
        Offset(267, 55),
        Offset(313, 31),
        Offset(364, 59),
      ]) {
        canvas.drawCircle(star, 1.4, paint);
      }
    } else {
      const center = Offset(215, 82);
      canvas.drawCircle(center, 51, paint..color = const Color(0x22FFBA43));
      canvas.drawCircle(center, 36, paint..color = const Color(0xFFFFCE75));
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF519989);
      for (final bird in const [
        Offset(105, 54),
        Offset(128, 36),
        Offset(151, 48),
      ]) {
        canvas.drawPath(
          Path()
            ..moveTo(bird.dx - 7, bird.dy)
            ..relativeQuadraticBezierTo(4, 0, 7, 4)
            ..relativeQuadraticBezierTo(3, -4, 7, -4),
          paint,
        );
      }
    }
  }

  void _tree(Canvas canvas, double x, double y, double height, Color color) {
    final bounds = Rect.fromCenter(
      center: Offset(x, y - height * 0.62),
      width: height * 0.5,
      height: height * 0.76,
    );
    final paint = Paint()..color = color;
    canvas.drawOval(bounds, paint);
    paint
      ..strokeWidth = 2
      ..color = dark ? const Color(0xFF091C2C) : const Color(0xFF106A63);
    canvas.drawLine(Offset(x, y), bounds.center, paint);
  }

  void _house(Canvas canvas, double x, double y, double scale) {
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(scale);
    final paint = Paint();
    canvas.drawPath(
      Path()
        ..moveTo(-22, 2)
        ..lineTo(-22, -30)
        ..lineTo(0, -48)
        ..lineTo(22, -30)
        ..lineTo(22, 2)
        ..close(),
      paint..color = dark ? const Color(0xFF467988) : const Color(0xFFFFF5DF),
    );
    canvas.drawPath(
      Path()
        ..moveTo(-26, -27)
        ..lineTo(0, -48)
        ..lineTo(26, -27),
      paint
        ..color = dark ? const Color(0xFF102F3C) : const Color(0xFF14685E)
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    paint
      ..style = PaintingStyle.fill
      ..color = dark ? const Color(0xFFFFD082) : const Color(0xFF2C9180);
    canvas.drawRRect(
      RRect.fromLTRBR(-6, -16, 6, 5, const Radius.circular(6)),
      paint,
    );
    for (final dx in [-5.0, 1.0]) {
      for (final dy in [-33.0, -27.0]) {
        canvas.drawRect(Rect.fromLTWH(dx, dy, 4, 4), paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Village oldDelegate) => oldDelegate.dark != dark;
}
