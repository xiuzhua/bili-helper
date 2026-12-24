// 手势的小图标，和试手势页面上描在画面上的骨架。
// 图标是从模型认出来的 21 个关节画出来的，五个手势一个画法，不用另外找图
import 'package:flutter/material.dart';

import 'hand_net.dart' show Sign;

/// 一节一节的骨头：谁连着谁
const handBones = <(int, int)>[
  (0, 1), (1, 2), (2, 3), (3, 4), //
  (5, 6), (6, 7), (7, 8),
  (9, 10), (10, 11), (11, 12),
  (13, 14), (14, 15), (15, 16),
  (17, 18), (18, 19), (19, 20),
  (0, 5), (5, 9), (9, 13), (13, 17), (0, 17),
];

const _shape = <Sign, List<int>>{
  Sign.palm: [
    48, 76, 39, 70, 34, 60, 30, 53, 24, 49, 44, 48, 42, 37, 41, 30, 41, 24, //
    51, 47, 52, 35, 54, 28, 55, 22, 58, 50, 61, 40, 64, 34, 67, 29, 63, 55, //
    68, 48, 72, 44, 75, 39,
  ],
  Sign.fist: [
    54, 70, 44, 67, 35, 58, 32, 47, 37, 40, 38, 45, 37, 37, 39, 46, 39, 49, //
    46, 44, 45, 38, 46, 50, 45, 50, 53, 45, 53, 40, 53, 51, 52, 51, 61, 46, //
    61, 42, 59, 50, 59, 51,
  ],
  Sign.victory: [
    48, 73, 42, 69, 40, 60, 46, 54, 52, 51, 43, 49, 41, 39, 40, 33, 39, 27, //
    49, 49, 50, 38, 50, 31, 51, 25, 54, 52, 56, 46, 52, 53, 50, 58, 59, 57, //
    57, 55, 53, 60, 51, 65,
  ],
  Sign.up: [
    37, 68, 40, 54, 46, 44, 53, 36, 56, 29, 60, 50, 62, 51, 58, 52, 54, 53, //
    62, 58, 63, 58, 58, 59, 55, 60, 62, 66, 61, 64, 57, 64, 54, 65, 60, 73, //
    60, 70, 57, 70, 54, 70,
  ],
  Sign.down: [
    42, 41, 45, 51, 50, 60, 56, 68, 56, 74, 61, 56, 67, 57, 59, 54, 56, 53, //
    63, 49, 68, 51, 59, 48, 56, 48, 63, 43, 68, 44, 59, 43, 57, 43, 62, 36, //
    67, 37, 61, 38, 58, 38,
  ],
};

class HandGlyph extends StatelessWidget {
  final Sign sign;
  final Color color;
  final double size;
  const HandGlyph(this.sign, {super.key, required this.color, this.size = 24});

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _GlyphPainter(_shape[sign] ?? _shape[Sign.palm]!, color),
  );
}

class _GlyphPainter extends CustomPainter {
  final List<int> p;
  final Color color;
  _GlyphPainter(this.p, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    var x0 = 999, y0 = 999, x1 = 0, y1 = 0;
    for (var i = 0; i < 42; i += 2) {
      if (p[i] < x0) x0 = p[i];
      if (p[i] > x1) x1 = p[i];
      if (p[i + 1] < y0) y0 = p[i + 1];
      if (p[i + 1] > y1) y1 = p[i + 1];
    }
    // 手指有粗细，四边留出半根手指
    const fat = 8.0;
    final span = (x1 - x0 > y1 - y0 ? x1 - x0 : y1 - y0) + fat;
    final k = size.shortestSide / span;
    final dx = (size.width - (x1 - x0) * k) / 2 - x0 * k;
    final dy = (size.height - (y1 - y0) * k) / 2 - y0 * k;
    Offset at(int i) => Offset(p[i * 2] * k + dx, p[i * 2 + 1] * k + dy);
    final palm = Path()
      ..addPolygon([
        for (final i in const [0, 1, 2, 5, 9, 13, 17]) at(i),
      ], true);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = fat * k * .92;
    final fill = Paint()..color = color;
    // 一起画完再上色，叠着的地方颜色才不会深一块
    canvas.saveLayer(
      Offset.zero & size,
      Paint()..color = color.withValues(alpha: color.a),
    );
    line.color = fill.color = color.withValues(alpha: 1);
    canvas.drawPath(palm, fill);
    canvas.drawPath(palm, line);
    for (final f in const [
      [2, 3, 4],
      [5, 6, 7, 8],
      [9, 10, 11, 12],
      [13, 14, 15, 16],
      [17, 18, 19, 20],
    ]) {
      final path = Path()..moveTo(at(f[0]).dx, at(f[0]).dy);
      for (final i in f.skip(1)) {
        path.lineTo(at(i).dx, at(i).dy);
      }
      canvas.drawPath(path, line);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter o) => o.p != p || o.color != color;
}

/// 描在摄像头画面上的骨架
class HandLines extends CustomPainter {
  /// 21 个点，占画面几分之几
  final List<double> pts;
  final bool flip;
  final Color color;
  const HandLines(this.pts, {this.flip = false, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (pts.length < 42) return;
    Offset at(int i) => Offset(
      (flip ? 1 - pts[i * 2] : pts[i * 2]) * size.width,
      pts[i * 2 + 1] * size.height,
    );
    final w = (size.shortestSide / 110).clamp(2.0, 5.0);
    final line = Paint()
      ..color = color
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    for (final (a, b) in handBones) {
      canvas.drawLine(at(a), at(b), line);
    }
    final dot = Paint()..color = Colors.white;
    for (var i = 0; i < 21; i++) {
      canvas.drawCircle(at(i), w * .9, dot);
    }
  }

  @override
  bool shouldRepaint(HandLines o) =>
      o.pts != pts || o.flip != flip || o.color != color;
}
