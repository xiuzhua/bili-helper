// 橘猫的招牌画法：斜 8 度的外形、虎斑条纹、被拉长的猫（进度）、三道杠。
// kit.dart 用它拼零件，页面一般不用直接碰。
//
// 全是几条路径，不模糊、不开离屏层，老机器也画得动。
// 斜切角度取自标题字体得意黑（SIL OFL 1.1）的倾角 8 度，字和形状才对得齐；
// 「整个界面只用一个斜切角度」的想法来自 osu!（MIT），代码是自己写的。
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'kit.dart' show MzX, Mo, calm;

/// tan(8°)：往右上斜
const kSlant = 0.1405;

/// 把一块矩形里的路径斜过来（绕中心），左右各往里收一点，不会画到框外面
Path slantPath(Rect r, double radius, {double k = kSlant}) {
  final inset = math.min(k * r.height / 2, r.width / 2);
  final b = Rect.fromLTRB(r.left + inset, r.top, r.right - inset, r.bottom);
  final rad = math.min(radius, b.shortestSide / 2);
  final p = Path()..addRRect(RRect.fromRectAndRadius(b, Radius.circular(rad)));
  // x' = x - k * (y - cy)
  final m = Matrix4.identity()
    ..setEntry(0, 1, -k)
    ..setEntry(0, 3, k * r.center.dy);
  return p.transform(m.storage);
}

/// 斜的圆角框：按钮、滑块、选中的标签
class SlantBorder extends OutlinedBorder {
  final double radius;
  final double k;
  const SlantBorder({this.radius = 12, this.k = kSlant, super.side});

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.strokeInset);
  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      slantPath(rect.deflate(side.strokeInset), radius, k: k);
  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      slantPath(rect, radius, k: k);
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    canvas.drawPath(
      slantPath(rect.deflate(side.width / 2), radius, k: k),
      side.toPaint(),
    );
  }

  @override
  SlantBorder copyWith({BorderSide? side, double? radius}) =>
      SlantBorder(radius: radius ?? this.radius, k: k, side: side ?? this.side);
  @override
  ShapeBorder scale(double t) =>
      SlantBorder(radius: radius * t, k: k, side: side.scale(t));
  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is SlantBorder
      ? SlantBorder(
          radius: lerpDouble(a.radius, radius, t)!,
          k: lerpDouble(a.k, k, t)!,
          side: BorderSide.lerp(a.side, side, t),
        )
      : super.lerpFrom(a, t);
  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => b is SlantBorder
      ? SlantBorder(
          radius: lerpDouble(radius, b.radius, t)!,
          k: lerpDouble(k, b.k, t)!,
          side: BorderSide.lerp(side, b.side, t),
        )
      : super.lerpTo(b, t);
  @override
  bool operator ==(Object o) =>
      o is SlantBorder && o.radius == radius && o.k == k && o.side == side;
  @override
  int get hashCode => Object.hash(radius, k, side);
}

/// 在 [r] 里画一排等宽斜条纹（外面自己先裁好）。[phase] 是往右走了多少像素
void paintStripes(
  Canvas canvas,
  Rect r,
  Color color, {
  double w = 5,
  double gap = 9,
  double phase = 0,
  double k = 0.5,
}) {
  final p = Paint()..color = color;
  final step = w + gap;
  final lean = r.height * k;
  final path = Path();
  for (
    var x = r.left - lean - step + phase % step;
    x < r.right + step;
    x += step
  ) {
    path
      ..moveTo(x + lean, r.top)
      ..lineTo(x + lean + w, r.top)
      ..lineTo(x + w, r.bottom)
      ..lineTo(x, r.bottom)
      ..close();
  }
  canvas.drawPath(path, p);
}

/// 虎斑：几道从边上伸进来、越来越细的条纹，像猫背上那几道
class TabbyPainter extends CustomPainter {
  final Color color;

  /// 从哪边伸进来
  final AxisDirection from;

  /// 一道有多宽（底部）
  final double width;

  /// 最长的一道伸进去多少（占这个方向的比例）
  final double reach;

  /// 再长也不超过这么多像素：大窗口里不会拉成一根面条
  final double most;
  final int count;

  /// 出场进度：0 还没伸出来，1 伸满
  final double grow;
  const TabbyPainter(
    this.color, {
    this.from = AxisDirection.right,
    this.width = 18,
    this.reach = 0.5,
    this.most = 420,
    this.count = 5,
    this.grow = 1,
  });

  static const _len = [0.62, 1.0, 0.74, 0.92, 0.55, 0.8, 0.46];

  @override
  void paint(Canvas canvas, Size s) {
    final paint = Paint()..color = color;
    final path = Path();
    final horiz = from == AxisDirection.right || from == AxisDirection.left;
    final span = horiz ? s.height : s.width;
    final deep = math.min((horiz ? s.width : s.height) * reach, most) * grow;
    if (deep <= 0) return;
    final step = span / count;
    for (var i = 0; i < count; i++) {
      final l = deep * _len[i % _len.length];
      final c = step * (i + 0.5);
      // 在「边在上、往下伸」的坐标里画一道，再转到对应的边
      // 根部宽、尖端细，中间往一侧弯一点
      final w = width * (0.8 + 0.2 * _len[(i + 2) % _len.length]);
      final bend = l * 0.16;
      Offset at(double a, double d) => switch (from) {
        AxisDirection.up => Offset(a - d * kSlant, d),
        AxisDirection.down => Offset(a + d * kSlant, s.height - d),
        AxisDirection.right => Offset(s.width - d, a),
        AxisDirection.left => Offset(d, a),
      };
      final a = at(c - w / 2, -2);
      final b = at(c + w / 2, -2);
      final tip = at(c + bend, l);
      final c1 = at(c - w * 0.42 + bend * 0.2, l * 0.55);
      final c2 = at(c + w * 0.62 + bend * 0.3, l * 0.5);
      path
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(c1.dx, c1.dy, tip.dx, tip.dy)
        ..quadraticBezierTo(c2.dx, c2.dy, b.dx, b.dy)
        ..close();
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(TabbyPainter o) =>
      o.color != color ||
      o.from != from ||
      o.width != width ||
      o.reach != reach ||
      o.count != count ||
      o.grow != grow;
}

/// 猫头上的三道杠。标题前面的记号；[t] 从 0 到 1 依次长出来
class MarkPainter extends CustomPainter {
  final Color color;
  final double t;
  const MarkPainter(this.color, {this.t = 1});

  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()..color = color;
    final w = s.width / 5.2;
    for (var i = 0; i < 3; i++) {
      final g = ((t * 1.6) - i * 0.3).clamp(0.0, 1.0);
      if (g <= 0) continue;
      final h = s.height * (i == 1 ? 1.0 : 0.72) * g;
      final x = i * w * 1.9 + s.height * kSlant * 0.4;
      final r = Rect.fromLTWH(x, (s.height - h) / 2, w, h);
      canvas.drawPath(slantPath(r.inflate(h * kSlant / 2), w / 2, k: 0.22), p);
    }
  }

  @override
  bool shouldRepaint(MarkPainter o) => o.color != color || o.t != t;
}

/// 猫现在什么状态：在跑 / 歇着 / 到了 / 摔了
enum CatMood { run, rest, done, fail }

/// 进度就是一只被拉长的橘猫：尾巴在起点，头走到哪，进度就到哪。终点放一条鱼。
/// 不会自己一直动，只有 [value] 变了才往前走
class LongCat extends StatelessWidget {
  final double value;
  final CatMood mood;
  final double height;

  /// 终点的小鱼
  final bool fish;
  final Color? fur, stripe, belly, track, fishColor;
  const LongCat(
    this.value, {
    super.key,
    this.mood = CatMood.run,
    this.height = 44,
    this.fish = true,
    this.fur,
    this.stripe,
    this.belly,
    this.track,
    this.fishColor,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      value: '${(value.clamp(0, 1) * 100).round()}%',
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value.clamp(0.0, 1.0).toDouble()),
        duration: calm(context)
            ? Duration.zero
            : const Duration(milliseconds: 900),
        curve: Mo.out,
        builder: (_, v, _) => RepaintBoundary(
          child: CustomPaint(
            size: Size(double.infinity, height),
            painter: _CatPainter(
              v,
              mood,
              fur ?? z.fur,
              stripe ?? z.stripe,
              belly ?? z.belly,
              track ?? cs.onSurface.withValues(alpha: 0.12),
              fish && mood != CatMood.done,
              fishColor ?? z.study.base,
            ),
          ),
        ),
      ),
    );
  }
}

class _CatPainter extends CustomPainter {
  final double v;
  final CatMood mood;
  final Color fur, stripe, belly, track, fishColor;
  final bool fish;
  _CatPainter(
    this.v,
    this.mood,
    this.fur,
    this.stripe,
    this.belly,
    this.track,
    this.fish,
    this.fishColor,
  );

  static const _dark = Color(0xFF17182B);
  static const _nose = Color(0xFFFF8FA8);

  @override
  void paint(Canvas canvas, Size s) {
    final u = s.height / 40;
    final ground = 37 * u;
    final p = Paint();
    // 地面：还没走到的那一段
    canvas.drawRRect(
      RRect.fromLTRBR(
        0,
        ground - 1.6 * u,
        s.width,
        ground + 1.6 * u,
        Radius.circular(1.6 * u),
      ),
      p..color = track,
    );
    // 猫最短 46u（刚起步也是一整只猫），头走到最右边算 100%
    final minHead = 34 * u, maxHead = s.width - 15 * u;
    final hx = maxHead <= minHead ? minHead : minHead + (maxHead - minHead) * v;
    // 快到嘴边了就不画
    if (fish && hx < s.width - 28 * u) {
      paintFish(canvas, Offset(s.width - 8 * u, ground - 8 * u), u, fishColor);
    }
    final lie = mood == CatMood.rest; // 歇着：趴下来，腿收起来
    final legs = lie ? 1.5 * u : 7 * u;
    final top = ground - legs - 17 * u, bot = ground - legs;
    const tailX = 9.0;
    // 尾巴
    final tail = Path()..moveTo(tailX * u, top + 7 * u);
    if (lie) {
      tail.cubicTo(-1 * u, top + 6 * u, 0, bot + 1 * u, 13 * u, bot - 1 * u);
    } else {
      tail.cubicTo(
        -1 * u,
        top + 5 * u,
        1.5 * u,
        top - 8 * u,
        7 * u,
        top - 7.5 * u,
      );
    }
    canvas.drawPath(
      tail,
      Paint()
        ..color = stripe
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.4 * u
        ..strokeCap = StrokeCap.round,
    );
    // 腿
    p.color = fur;
    void leg(double x, Color c) => canvas.drawRRect(
      RRect.fromLTRBR(
        x - 2.6 * u,
        bot - 5 * u,
        x + 2.6 * u,
        ground,
        Radius.circular(2.6 * u),
      ),
      p..color = c,
    );
    if (!lie) {
      leg(12 * u, stripe);
      leg(hx - 13 * u, stripe);
      leg(17.5 * u, fur);
      leg(hx - 7.5 * u, fur);
    }
    // 身子
    final body = RRect.fromLTRBR(6 * u, top, hx, bot, Radius.circular(8.5 * u));
    canvas.save();
    canvas.clipRRect(body);
    canvas.drawRect(body.outerRect, p..color = fur);
    canvas.drawRect(
      Rect.fromLTRB(6 * u, bot - 5 * u, hx, bot),
      p..color = belly,
    );
    // 背上的条纹：越往下越细；跟着进度一起往前走
    final path = Path();
    final step = 9 * u;
    for (var x = 13 * u; x < hx - 13 * u; x += step) {
      final l = ((x / step).round().isEven ? 9.5 : 7.0) * u;
      path
        ..moveTo(x + 1.5 * u, top - u)
        ..lineTo(x + 5 * u, top - u)
        ..quadraticBezierTo(x + 3.6 * u, top + l * 0.6, x + 1.6 * u, top + l)
        ..quadraticBezierTo(x + 1.2 * u, top + l * 0.4, x + 1.5 * u, top - u)
        ..close();
    }
    canvas.drawPath(path, p..color = stripe);
    canvas.restore();
    _head(canvas, Offset(hx + 1 * u, lie ? top + 6 * u : top + 1 * u), u);
  }

  void _head(Canvas canvas, Offset c, double u) {
    final p = Paint()..color = fur;
    Offset o(double x, double y) => c + Offset(x * u, y * u);
    // 耳朵
    for (final d in const [-1.0, 1.0]) {
      final ear = Path()
        ..moveTo(o(d * 11, -2).dx, o(0, -2).dy)
        ..lineTo(o(d * 9.6, -13.5).dx, o(0, -13.5).dy)
        ..quadraticBezierTo(
          o(d * 9, -14.6).dx,
          o(0, -14.6).dy,
          o(d * 8, -13.6).dx,
          o(0, -13.6).dy,
        )
        ..lineTo(o(d * 1.6, -7).dx, o(0, -7).dy)
        ..close();
      canvas.drawPath(ear, p..color = fur);
      final inner = Path()
        ..moveTo(o(d * 9.4, -6).dx, o(0, -6).dy)
        ..lineTo(o(d * 8.8, -11).dx, o(0, -11).dy)
        ..lineTo(o(d * 5, -7).dx, o(0, -7).dy)
        ..close();
      canvas.drawPath(inner, p..color = _nose);
    }
    final face = RRect.fromRectAndRadius(
      Rect.fromCenter(center: c, width: 25 * u, height: 19 * u),
      Radius.circular(9 * u),
    );
    canvas.drawRRect(face, p..color = fur);
    // 额头三道杠、脸颊两道
    p.color = stripe;
    for (final (x, l) in const [(-3.4, 4.0), (0.0, 5.2), (3.4, 4.0)]) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          o(x - 0.8, 0).dx,
          o(0, -9.6).dy,
          o(x + 0.8, 0).dx,
          o(0, -9.6 + l).dy,
          Radius.circular(0.8 * u),
        ),
        p,
      );
    }
    // 嘴边一圈白
    canvas.save();
    canvas.clipRRect(face);
    canvas.drawOval(
      Rect.fromCenter(center: o(0, 6.6), width: 14 * u, height: 9.4 * u),
      p..color = belly,
    );
    canvas.restore();
    // 眼睛
    final line = Paint()
      ..color = _dark
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * u
      ..strokeCap = StrokeCap.round;
    for (final d in const [-1.0, 1.0]) {
      final e = o(d * 6, 0.4);
      switch (mood) {
        case CatMood.run:
          canvas.drawOval(
            Rect.fromCenter(center: e, width: 3.1 * u, height: 4.2 * u),
            Paint()..color = _dark,
          );
          canvas.drawCircle(
            e + Offset(0.6 * u, -1 * u),
            0.8 * u,
            Paint()..color = Colors.white,
          );
        case CatMood.rest:
          canvas.drawArc(
            Rect.fromCenter(center: e, width: 5 * u, height: 3.4 * u),
            0.2,
            math.pi - 0.4,
            false,
            line,
          );
        case CatMood.done:
          canvas.drawArc(
            Rect.fromCenter(
              center: e + Offset(0, 1.2 * u),
              width: 5 * u,
              height: 4 * u,
            ),
            math.pi + 0.2,
            math.pi - 0.4,
            false,
            line,
          );
        case CatMood.fail:
          final k = 1.7 * u;
          canvas.drawLine(e + Offset(-k, -k), e + Offset(k, k), line);
          canvas.drawLine(e + Offset(-k, k), e + Offset(k, -k), line);
      }
    }
    // 鼻子
    canvas.drawPath(
      Path()
        ..moveTo(o(-1.4, 3.4).dx, o(0, 3.4).dy)
        ..lineTo(o(1.4, 3.4).dx, o(0, 3.4).dy)
        ..lineTo(o(0, 5).dx, o(0, 5).dy)
        ..close(),
      Paint()..color = _nose,
    );
    // 嘴
    final m = Paint()
      ..color = _dark
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9 * u
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromLTRB(o(-3.4, 0).dx, o(0, 4.2).dy, o(0, 0).dx, o(0, 7).dy),
      0.2,
      math.pi - 0.5,
      false,
      m,
    );
    canvas.drawArc(
      Rect.fromLTRB(o(0, 0).dx, o(0, 4.2).dy, o(3.4, 0).dx, o(0, 7).dy),
      0.3,
      math.pi - 0.5,
      false,
      m,
    );
  }

  @override
  bool shouldRepaint(_CatPainter o) =>
      o.v != v ||
      o.mood != mood ||
      o.fur != fur ||
      o.track != track ||
      o.fish != fish;
}

/// 封面图右边的斜切：在图上盖一条和卡片同色的斜边，不用裁图（滚动列表里也不卡）
class SlantEdge extends StatelessWidget {
  final Widget child;
  final Color color;

  /// 切哪一边
  final bool right;
  const SlantEdge({
    super.key,
    required this.child,
    required this.color,
    this.right = true,
  });

  @override
  Widget build(BuildContext context) =>
      CustomPaint(foregroundPainter: _EdgePainter(color, right), child: child);
}

class _EdgePainter extends CustomPainter {
  final Color c;
  final bool right;
  _EdgePainter(this.c, this.right);
  @override
  void paint(Canvas canvas, Size s) {
    final d = s.height * kSlant * 1.6;
    final p = Path();
    if (right) {
      p
        ..moveTo(s.width + 1, 0)
        ..lineTo(s.width + 1, s.height)
        ..lineTo(s.width - d, s.height)
        ..lineTo(s.width, 0)
        ..close();
    } else {
      p
        ..moveTo(-1, 0)
        ..lineTo(d, 0)
        ..lineTo(0, s.height)
        ..lineTo(-1, s.height)
        ..close();
    }
    canvas.drawPath(p, Paint()..color = c);
  }

  @override
  bool shouldRepaint(_EdgePainter o) => o.c != c || o.right != right;
}

/// 标签页底下那道：一小截斜杠
class SlantUnderline extends Decoration {
  final Color color;
  const SlantUnderline(this.color);
  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _UnderPainter(color);
}

class _UnderPainter extends BoxPainter {
  final Color c;
  _UnderPainter(this.c);
  @override
  void paint(Canvas canvas, Offset o, ImageConfiguration cfg) {
    final s = cfg.size;
    if (s == null) return;
    final w = math.min(26.0, s.width);
    final r = Rect.fromLTWH(
      o.dx + (s.width - w) / 2,
      o.dy + s.height - 7,
      w,
      5,
    );
    canvas.drawPath(slantPath(r, 2, k: 0.6), Paint()..color = c);
  }
}

/// 滑杆的拖柄：一颗猫头。拖着的时候大一圈、眯起眼
class CatThumb extends SliderComponentShape {
  final Color stripe;
  final double r;
  const CatThumb({required this.stripe, this.r = 10});

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(r + 2);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final a = activationAnimation.value;
    final on = enableAnimation.value;
    final fur = Color.lerp(
      sliderTheme.disabledThumbColor ?? Colors.grey,
      sliderTheme.thumbColor,
      on,
    )!;
    paintCatHead(
      context.canvas,
      center,
      r * (1 + 0.22 * a),
      fur: fur,
      stripe: Color.lerp(fur, stripe, on)!,
      squint: a > 0.5,
    );
  }
}

/// 小号猫头（拖柄、进度条的头）：[r] 是脸的半径
void paintCatHead(
  Canvas canvas,
  Offset c,
  double r, {
  required Color fur,
  required Color stripe,
  bool squint = false,
  bool face = true,
}) {
  final p = Paint()..color = fur;
  for (final d in const [-1.0, 1.0]) {
    canvas.drawPath(
      Path()
        ..moveTo(c.dx + d * r * 1.02, c.dy - r * 0.1)
        ..lineTo(c.dx + d * r * 0.92, c.dy - r * 1.36)
        ..lineTo(c.dx + d * r * 0.12, c.dy - r * 0.72)
        ..close(),
      p,
    );
  }
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromCenter(center: c, width: r * 2.2, height: r * 1.8),
      Radius.circular(r * 0.86),
    ),
    p,
  );
  if (!face) return;
  p.color = stripe;
  for (final x in const [-0.3, 0.0, 0.3]) {
    canvas.drawRect(
      Rect.fromLTWH(
        c.dx + (x - 0.07) * r,
        c.dy - r * 0.9,
        r * 0.14,
        r * (x == 0 ? 0.46 : 0.34),
      ),
      p,
    );
  }
  final e = Paint()
    ..color = const Color(0xFF17182B)
    ..strokeWidth = r * 0.17
    ..strokeCap = StrokeCap.round;
  for (final d in const [-1.0, 1.0]) {
    final o = c + Offset(d * r * 0.5, r * 0.08);
    if (squint) {
      canvas.drawLine(o + Offset(-r * 0.18, 0), o + Offset(r * 0.18, 0), e);
    } else {
      canvas.drawOval(
        Rect.fromCenter(center: o, width: r * 0.26, height: r * 0.38),
        Paint()..color = const Color(0xFF17182B),
      );
    }
  }
  canvas.drawCircle(
    c + Offset(0, r * 0.42),
    r * 0.13,
    Paint()..color = const Color(0xFFFF8FA8),
  );
}

/// 终点的小鱼。[u] = 1 时大约 16 宽
void paintFish(Canvas canvas, Offset c, double u, Color color) {
  final p = Paint()..color = color;
  canvas.drawOval(
    Rect.fromCenter(center: c, width: 11 * u, height: 6.6 * u),
    p,
  );
  canvas.drawPath(
    Path()
      ..moveTo(c.dx + 3.6 * u, c.dy)
      ..lineTo(c.dx + 8 * u, c.dy - 3.4 * u)
      ..lineTo(c.dx + 8 * u, c.dy + 3.4 * u)
      ..close(),
    p,
  );
  canvas.drawCircle(
    c + Offset(-3 * u, -0.6 * u),
    0.8 * u,
    p..color = Colors.white,
  );
}

/// 贴着左下角的一块斜板：右边那条边斜 8 度的两倍，右上角磨圆
class WedgePainter extends CustomPainter {
  final Color color;
  const WedgePainter(this.color);
  @override
  void paint(Canvas canvas, Size s) {
    final d = s.height * kSlant * 2;
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..lineTo(s.width - 12, 0)
        ..quadraticBezierTo(s.width, 0, s.width - 2.6, 10)
        ..lineTo(s.width - d, s.height)
        ..lineTo(0, s.height)
        ..close(),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(WedgePainter o) => o.color != color;
}

/// 一道斜线，隔开两个数字
class SlashPainter extends CustomPainter {
  final Color color;
  const SlashPainter(this.color);
  @override
  void paint(Canvas canvas, Size s) => canvas.drawLine(
    Offset(s.width / 2 + s.height * kSlant, 2),
    Offset(s.width / 2 - s.height * kSlant, s.height - 2),
    Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round,
  );

  @override
  bool shouldRepaint(SlashPainter o) => o.color != color;
}

// ---------------- 翻页的斜切 ----------------

const _sweepK = 0.3; // 翻页那一刀比平时斜得多一点，才有速度

/// 那一刀现在切在哪（屏幕正中那一行的横坐标）。[e] 0 = 还在右边外面，1 = 已经扫出左边
double _sweepX(Size s, double e) {
  final half = s.height * _sweepK / 2;
  final band = s.width * 0.22;
  return lerpDouble(s.width + half, -half - band, e)!;
}

/// 那一刀右边的部分
class SlashClip extends CustomClipper<Path> {
  final double e;
  const SlashClip(this.e);
  @override
  Path getClip(Size s) {
    if (e >= 1) return Path()..addRect(Offset.zero & s);
    final half = s.height * _sweepK / 2;
    // 往左多盖一点条纹，接缝就藏在条纹底下
    final x = _sweepX(s, e) + 6;
    return Path()
      ..moveTo(x + half, 0)
      ..lineTo(s.width + half * 2 + 60, 0)
      ..lineTo(s.width + half * 2 + 60, s.height)
      ..lineTo(x - half, s.height)
      ..close();
  }

  @override
  bool shouldReclip(SlashClip o) => o.e != e;
}

/// 扫过去的三道条纹：宽的毛色、窄的深橘、最前面一道夜色
class SlashSweep extends CustomPainter {
  final double e;
  final Color fur, stripe, night;
  const SlashSweep(this.e, this.fur, this.stripe, this.night);
  @override
  void paint(Canvas canvas, Size s) {
    final half = s.height * _sweepK / 2;
    final u = s.width * 0.22;
    final x = _sweepX(s, e) + 10;
    final p = Paint();
    void bar(double a, double b, Color c) => canvas.drawPath(
      Path()
        ..moveTo(x - a * u + half, 0)
        ..lineTo(x - b * u + half, 0)
        ..lineTo(x - b * u - half, s.height)
        ..lineTo(x - a * u - half, s.height)
        ..close(),
      p..color = c,
    );
    bar(0, 0.56, fur);
    bar(0.56, 0.74, stripe);
    bar(0.86, 0.96, night);
  }

  @override
  bool shouldRepaint(SlashSweep o) => o.e != e;
}
