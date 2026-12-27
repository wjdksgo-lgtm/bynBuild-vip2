import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const appName = '𝐴𝐿𝑀𝐴𝐾𝑆𝐸𝐾𝐸';
const store = FlutterSecureStorage();
const _glow = Color(0xFF4F8CFF);

class Brand extends StatefulWidget {
  const Brand({super.key});
  @override
  State<Brand> createState() => _BrandState();
}

class _BrandState extends State<Brand> with SingleTickerProviderStateMixin {
  late final glow =
      AnimationController(vsync: this, duration: const Duration(seconds: 2))
        ..repeat(reverse: true);

  @override
  void dispose() {
    glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: glow,
        builder: (_, __) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(children: [
            SizedBox(
                width: 220,
                height: 160,
                child: CustomPaint(painter: _Building(glow.value))),
            const SizedBox(height: 12),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(appName,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(fontSize: 34, color: Colors.white, shadows: [
                    Shadow(color: _glow, blurRadius: 8 + 16 * glow.value),
                    Shadow(color: _glow, blurRadius: 24 * glow.value),
                  ])),
            ),
          ]),
        ),
      );
}

class _Building extends CustomPainter {
  _Building(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 220, size.height / 160);
    final line = Paint()
      ..color = _glow
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final halo = Paint()
      ..color = _glow.withOpacity(0.3 + 0.5 * t)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    final shape = Path()
      // المبنيان
      ..addRect(const Rect.fromLTRB(20, 60, 85, 150))
      ..addRect(const Rect.fromLTRB(85, 95, 135, 150))
      // الرافعة
      ..moveTo(170, 150)
      ..lineTo(170, 15)
      ..lineTo(60, 15)
      ..moveTo(170, 15)
      ..lineTo(205, 15)
      ..moveTo(170, 40)
      ..lineTo(125, 15)
      ..moveTo(110, 15)
      ..lineTo(110, 55)
      ..addRect(const Rect.fromLTRB(96, 55, 124, 75))
      ..moveTo(5, 150)
      ..lineTo(215, 150);
    canvas.drawPath(shape, halo);
    canvas.drawPath(shape, line);
    final window = Paint()..color = Colors.white.withOpacity(0.4 + 0.6 * t);
    for (var x = 30.0; x < 80; x += 18) {
      for (var y = 72.0; y < 135; y += 20) {
        canvas.drawRect(Rect.fromLTWH(x, y, 9, 11), window);
      }
    }
    for (var x = 95.0; x < 130; x += 18) {
      canvas.drawRect(Rect.fromLTWH(x, 110, 9, 11), window);
    }
  }

  @override
  bool shouldRepaint(_Building old) => old.t != t;
}
