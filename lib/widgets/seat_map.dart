import 'dart:math';
import 'package:flutter/material.dart';
import '../models/seat_area.dart';

/// 球場の席の図（上が外野、下がホーム）。席を押すと選べる。席種の名前と価格を図の中に書く
class SeatMap extends StatelessWidget {
  final Map<String, int> prices;
  final String selected;
  final ValueChanged<String> onSelect;
  const SeatMap({super.key, required this.prices, required this.selected, required this.onSelect});

  // 席の場所：(席種, 始まりの角度, 終わりの角度, 内側の半径, 外側の半径)。角度は真上（センター）から時計回り、半径は図の幅の半分を 1 とする
  static const _in0 = 0.50, _in1 = 0.77, _up0 = 0.80, _up1 = 0.99;
  static const zones = [
    ('right', 13.0, 66.0, _in0, _in1),
    ('b', 69.0, 98.0, _in0, _in1),
    ('a', 100.0, 129.0, _in0, _in1),
    ('s', 131.0, 157.0, _in0, _in1),
    ('net', 159.0, 201.0, _in0, _in1),
    ('s', 203.0, 229.0, _in0, _in1),
    ('a', 231.0, 260.0, _in0, _in1),
    ('b', 262.0, 291.0, _in0, _in1),
    ('left', 294.0, 347.0, _in0, _in1),
    ('upper', 72.0, 288.0, _up0, _up1),
  ];
  static const _squash = 0.92; // 縦の縮み

  static Offset _center(Size s) => Offset(s.width / 2, s.width / 2 * _squash * 0.80);

  static String? hit(Offset p, Size s) {
    final d = p - _center(s);
    final x = d.dx / (s.width / 2), y = d.dy / (s.width / 2 * _squash);
    final r = sqrt(x * x + y * y);
    var a = atan2(x, -y) * 180 / pi;
    if (a < 0) a += 360;
    for (final (k, a0, a1, r0, r1) in zones) {
      if (a >= a0 - 1 && a <= a1 + 1 && r >= r0 - 0.015 && r <= r1 + 0.015) return k;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final w = min(c.maxWidth, 460.0);
      final size = Size(w, w / 2 * _squash * 1.80);
      return Center(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            final k = hit(d.localPosition, size);
            if (k != null) onSelect(k);
          },
          child: CustomPaint(size: size, painter: _SeatPainter(Map.of(prices), selected, DefaultTextStyle.of(context).style)),
        ),
      );
    });
  }
}

class _SeatPainter extends CustomPainter {
  final Map<String, int> prices;
  final String selected;
  final TextStyle font; // 画面と同じフォント
  _SeatPainter(this.prices, this.selected, this.font);

  @override
  void paint(Canvas canvas, Size size) {
    final c = SeatMap._center(size);
    final rx = size.width / 2, ry = rx * SeatMap._squash;
    Offset at(double deg, double r) => c + Offset(sin(deg * pi / 180) * r * rx, -cos(deg * pi / 180) * r * ry);

    // グラウンド：外野の芝、内野の土、ベース
    const f = 0.46;
    canvas.drawOval(Rect.fromCenter(center: c, width: rx * 2 * f, height: ry * 2 * f), Paint()..color = const Color(0xFFD6EAD0));
    final home = c + Offset(0, ry * 0.30);
    final b = rx * 0.17;
    final diamond = Path()
      ..moveTo(home.dx, home.dy)
      ..lineTo(home.dx + b, home.dy - b)
      ..lineTo(home.dx, home.dy - b * 2)
      ..lineTo(home.dx - b, home.dy - b)
      ..close();
    canvas.drawPath(diamond, Paint()..color = const Color(0xFFE7D3B5));
    final line = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.5;
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCenter(center: c, width: rx * 2 * f, height: ry * 2 * f)));
    canvas.drawLine(home, home + Offset(rx, -rx), line);
    canvas.drawLine(home, home + Offset(-rx, -rx), line);
    canvas.restore();

    for (final (k, a0, a1, r0, r1) in SeatMap.zones) {
      final area = SeatArea.byKey(k);
      final on = k == selected;
      final path = Path();
      final n = max(2, ((a1 - a0) / 3).ceil());
      for (var i = 0; i <= n; i++) {
        final o = at(a0 + (a1 - a0) * i / n, r1);
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      for (var i = n; i >= 0; i--) {
        final o = at(a0 + (a1 - a0) * i / n, r0);
        path.lineTo(o.dx, o.dy);
      }
      path.close();
      canvas.drawPath(path, Paint()..color = Color(area.color).withValues(alpha: on ? 1 : 0.78));
      if (on) {
        canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3
              ..color = const Color(0xFF1C1917));
      }
    }
    // 席種の名前と価格
    final fs = (size.width / 360 * 10.5).clamp(9.0, 13.0);
    for (final (k, a0, a1, r0, r1) in SeatMap.zones) {
      final area = SeatArea.byKey(k);
      final text = k == 'upper' ? '${area.short}  ${prices[k]}円' : '${area.short}\n${prices[k]}円';
      final tp = TextPainter(
        text: TextSpan(text: text, style: font.copyWith(color: Colors.white, fontSize: fs, height: 1.15, letterSpacing: 0, fontWeight: FontWeight.w800)),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout();
      final o = at((a0 + a1) / 2, (r0 + r1) / 2);
      tp.paint(canvas, o - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_SeatPainter old) => old.selected != selected || SeatArea.all.any((a) => old.prices[a.key] != prices[a.key]);
}
