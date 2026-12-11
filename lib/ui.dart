// 视觉组件库：风格参考秀猪给的两张「订阅记账」海报
// —— 暖赭石 / 石墨灰渐变头部、扇形叠放的票根卡片、大号数字、刻度尺、磨砂胶囊底栏
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

class Pal {
  static const terracotta = Color(0xFFC8623F); // 主色：赭石
  static const clay = Color(0xFF9A4632); // 头部最深处
  static const peach = Color(0xFFF6D5C4);
  static const cream = Color(0xFFFBF4EF);
  static const indigo = Color(0xFF2F3A8F); // 深靛蓝卡（海报里的 Plasma 卡）
  static const indigoLight = Color(0xFF5862C4);
  static const graphite = Color(0xFF4F5359); // 日历页的石墨灰
  static const slate = Color(0xFF3A4374); // UP 页
  static const plum = Color(0xFF8E4461); // 任务页（带一点 B站 粉）
  static const lavender = Color(0xFFDCDDF7);
  static const mint = Color(0xFFD6EBDD);
  static const lemon = Color(0xFFF4EBC4);
  static const sky = Color(0xFFD3E2F5);
  static const rose = Color(0xFFF3D3DC);
  static const needle = Color(0xFFE5483B);
  static const bgLight = Color(0xFFF3F0EC);
  static const bgDark = Color(0xFF151517);
}

/// 全局主题：赭石主色、暖灰底、胶囊按钮、大圆角
ThemeData appTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: Pal.terracotta,
    brightness: b,
    dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
  ).copyWith(primary: dark ? const Color(0xFFE88A66) : Pal.terracotta);
  final bg = dark ? Pal.bgDark : Pal.bgLight;
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, scaffoldBackgroundColor: bg);
  final card = dark ? const Color(0xFF1E1E21) : Colors.white;
  return base.copyWith(
    cardTheme: base.cardTheme.copyWith(
      elevation: 0,
      color: card,
      surfaceTintColor: Colors.transparent,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: dark ? Colors.white10 : Colors.white),
      ),
    ),
    appBarTheme: AppBarThemeData(
      centerTitle: false,
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.3,
        color: scheme.onSurface,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: card,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide(color: dark ? Colors.white10 : const Color(0x14000000)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: const StadiumBorder()),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
    ),
    chipTheme: base.chipTheme.copyWith(shape: const StadiumBorder()),
    dialogTheme: DialogThemeData(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
  );
}

bool isDark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

Color glassFill(BuildContext c, [double a = 0.78]) =>
    isDark(c) ? Colors.white.withValues(alpha: 0.07) : Colors.white.withValues(alpha: a);

Color glassEdge(BuildContext c) =>
    isDark(c) ? Colors.white.withValues(alpha: 0.10) : Colors.white.withValues(alpha: 0.9);

Color ticketFill(BuildContext c) => isDark(c) ? const Color(0xFF26262A) : Colors.white;

List<BoxShadow> softShadow(BuildContext c) => isDark(c)
    ? const []
    : const [BoxShadow(color: Color(0x12000000), blurRadius: 18, offset: Offset(0, 6))];

String groupDigits(String s) {
  final neg = s.startsWith('-');
  final d = neg ? s.substring(1) : s;
  final b = StringBuffer();
  for (var i = 0; i < d.length; i++) {
    if (i > 0 && (d.length - i) % 3 == 0) b.write(',');
    b.write(d[i]);
  }
  return '${neg ? '-' : ''}$b';
}

/// 页面顶部的大渐变底色：从深色往下淡到背景色
class Backdrop extends StatelessWidget {
  final Color color;
  final Widget child;
  final double height;
  const Backdrop({super.key, required this.color, required this.child, this.height = 320});

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).scaffoldBackgroundColor;
    final c = isDark(context) ? Color.lerp(color, Colors.black, 0.45)! : color;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: height + MediaQuery.paddingOf(context).top,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color.lerp(c, Colors.black, 0.22)!, c, Color.lerp(c, bg, 0.55)!, bg],
                stops: const [0, 0.38, 0.74, 1],
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// 页面大标题（白字，压在渐变头部上）
class BigHeader extends StatelessWidget {
  final String title;
  final String? sub;
  final List<Widget> actions;
  const BigHeader({super.key, required this.title, this.sub, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    height: 1.15,
                  ),
                ),
                if (sub != null && sub!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      sub!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.82), fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
          for (final a in actions) Padding(padding: const EdgeInsets.only(left: 10), child: a),
        ],
      ),
    );
  }
}

/// 半透明磨砂圆钮 / 胶囊钮（海报右上角那种）
class GlassButton extends StatelessWidget {
  final IconData icon;
  final String? label;
  final String? tooltip;
  final VoidCallback? onTap;
  final bool onDark;
  final Widget? leading; // 替换图标，比如转圈
  const GlassButton({
    super.key,
    required this.icon,
    this.label,
    this.tooltip,
    this.onTap,
    this.onDark = true,
    this.leading,
  });

  @override
  Widget build(BuildContext context) {
    final fg = onDark ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final bg = onDark ? Colors.white.withValues(alpha: 0.18) : glassFill(context);
    final edge = onDark ? Colors.white.withValues(alpha: 0.35) : glassEdge(context);
    final ic = leading ?? Icon(icon, size: label == null ? 22 : 18, color: fg);
    Widget w = ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Material(
          color: bg,
          shape: StadiumBorder(side: BorderSide(color: edge)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: SizedBox(
              height: 44,
              child: label == null
                  ? SizedBox(width: 44, child: Center(child: ic))
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ic,
                          const SizedBox(width: 6),
                          Text(
                            label!,
                            style: TextStyle(color: fg, fontSize: 14, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
    if (onTap == null) w = Opacity(opacity: 0.5, child: w);
    if (tooltip != null) w = Tooltip(message: tooltip!, child: w);
    return w;
  }
}

/// 白色圆角大卡（可点）
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double radius;
  final Color? color;
  final Gradient? gradient;
  final BorderSide? side;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin = EdgeInsets.zero,
    this.radius = 22,
    this.color,
    this.gradient,
    this.side,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return Padding(
      padding: margin,
      child: DecoratedBox(
        decoration: BoxDecoration(borderRadius: r, boxShadow: softShadow(context)),
        child: Material(
          color: gradient == null ? (color ?? glassFill(context, 0.92)) : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: r,
            side: side ?? BorderSide(color: glassEdge(context)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: gradient == null ? null : BoxDecoration(gradient: gradient),
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// 大号数字：整数部分大、小数部分小（海报里的 ¥834.31）
class BigNum extends StatelessWidget {
  final num value;
  final int decimals;
  final String? prefix;
  final String? suffix;
  final double size;
  final Color? color;
  const BigNum(
    this.value, {
    super.key,
    this.decimals = 0,
    this.prefix,
    this.suffix,
    this.size = 34,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final s = value.toStringAsFixed(decimals);
    final parts = s.split('.');
    final frac = parts.length > 1 ? '.${parts[1]}' : '';
    return Text.rich(
      TextSpan(
        style: TextStyle(
          color: color ?? Theme.of(context).colorScheme.onSurface,
          fontWeight: FontWeight.w800,
          height: 1.1,
          fontFeatures: const [ui.FontFeature.tabularFigures()],
        ),
        children: [
          if (prefix != null)
            TextSpan(
              text: prefix,
              style: TextStyle(fontSize: size * 0.5, fontWeight: FontWeight.w700),
            ),
          TextSpan(
            text: groupDigits(parts[0]),
            style: TextStyle(fontSize: size, letterSpacing: -size * 0.03),
          ),
          if (frac.isNotEmpty)
            TextSpan(
              text: frac,
              style: TextStyle(fontSize: size * 0.55, fontWeight: FontWeight.w600),
            ),
          if (suffix != null)
            TextSpan(
              text: suffix,
              style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.w600),
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

// ---------------- 票根卡片 ----------------

Path ticketPath(
  Size s, {
  required double cut,
  required Axis axis,
  double radius = 20,
  double notch = 9,
}) {
  final base = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(radius)));
  final holes = Path();
  if (axis == Axis.vertical) {
    final x = cut >= 0 ? cut : s.width + cut;
    holes
      ..addOval(Rect.fromCircle(center: Offset(x, 0), radius: notch))
      ..addOval(Rect.fromCircle(center: Offset(x, s.height), radius: notch));
  } else {
    final y = cut >= 0 ? cut : s.height + cut;
    holes
      ..addOval(Rect.fromCircle(center: Offset(0, y), radius: notch))
      ..addOval(Rect.fromCircle(center: Offset(s.width, y), radius: notch));
  }
  return Path.combine(PathOperation.difference, base, holes);
}

class _TicketClipper extends CustomClipper<Path> {
  final double cut, radius, notch;
  final Axis axis;
  _TicketClipper(this.cut, this.axis, this.radius, this.notch);
  @override
  Path getClip(Size size) => ticketPath(size, cut: cut, axis: axis, radius: radius, notch: notch);
  @override
  bool shouldReclip(_TicketClipper o) =>
      o.cut != cut || o.axis != axis || o.radius != radius || o.notch != notch;
}

class _TicketPainter extends CustomPainter {
  final double cut, radius, notch;
  final Axis axis;
  final Color fill;
  final Gradient? gradient;
  final Color? stub;
  final Gradient? stubGradient;
  final Color dash;
  final bool shadow;
  _TicketPainter({
    required this.cut,
    required this.axis,
    required this.radius,
    required this.notch,
    required this.fill,
    this.gradient,
    this.stub,
    this.stubGradient,
    required this.dash,
    required this.shadow,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final path = ticketPath(size, cut: cut, axis: axis, radius: radius, notch: notch);
    final rect = Offset.zero & size;
    if (shadow) canvas.drawShadow(path, const Color(0x40000000), 5, false);
    final p = Paint()..color = fill;
    if (gradient != null) p.shader = gradient!.createShader(rect);
    canvas.drawPath(path, p);
    final pos = cut >= 0 ? cut : (axis == Axis.vertical ? size.width : size.height) + cut;
    if (stub != null || stubGradient != null) {
      final r = axis == Axis.vertical
          ? Rect.fromLTRB(pos, 0, size.width, size.height)
          : Rect.fromLTRB(0, pos, size.width, size.height);
      final sp = Paint()..color = stub ?? fill;
      if (stubGradient != null) sp.shader = stubGradient!.createShader(r);
      canvas.save();
      canvas.clipPath(path);
      canvas.drawRect(r, sp);
      canvas.restore();
    }
    final dp = Paint()
      ..color = dash
      ..strokeWidth = 1.3;
    const on = 5.0, off = 4.0;
    if (axis == Axis.vertical) {
      for (var y = notch + 4; y < size.height - notch - 4; y += on + off) {
        canvas.drawLine(
          Offset(pos, y),
          Offset(pos, (y + on).clamp(0, size.height - notch - 4)),
          dp,
        );
      }
    } else {
      for (var x = notch + 6; x < size.width - notch - 6; x += on + off) {
        canvas.drawLine(Offset(x, pos), Offset((x + on).clamp(0, size.width - notch - 6), pos), dp);
      }
    }
  }

  @override
  bool shouldRepaint(_TicketPainter o) =>
      o.cut != cut ||
      o.fill != fill ||
      o.gradient != gradient ||
      o.stub != stub ||
      o.stubGradient != stubGradient ||
      o.dash != dash;
}

/// 票根：两侧（或上下）各一个半圆缺口 + 一条虚线。
/// axis = vertical：竖着切成左右两段（列表行，右边是存根）；
/// axis = horizontal：横着切成上下两段（海报中间那张大卡）。
/// cut ≥ 0 从起点量，< 0 从末端量。
class Ticket extends StatelessWidget {
  final Widget child;
  final double cut;
  final Axis axis;
  final Color? color;
  final Gradient? gradient;
  final Color? stubColor;
  final Gradient? stubGradient;
  final double radius;
  final double notch;
  final bool shadow;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const Ticket({
    super.key,
    required this.child,
    required this.cut,
    this.axis = Axis.vertical,
    this.color,
    this.gradient,
    this.stubColor,
    this.stubGradient,
    this.radius = 20,
    this.notch = 9,
    this.shadow = true,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _TicketPainter(
        cut: cut,
        axis: axis,
        radius: radius,
        notch: notch,
        fill: color ?? ticketFill(context),
        gradient: gradient,
        stub: stubColor,
        stubGradient: stubGradient,
        dash: Theme.of(context).colorScheme.outline.withValues(alpha: 0.45),
        shadow: shadow && !isDark(context),
      ),
      child: ClipPath(
        clipper: _TicketClipper(cut, axis, radius, notch),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(onTap: onTap, onLongPress: onLongPress, child: child),
        ),
      ),
    );
  }
}

/// 扇形叠放的彩色卡片，front 放在最前面
class FanStack extends StatelessWidget {
  final Widget front;
  final double width;
  final double height;
  const FanStack({super.key, required this.front, this.width = 220, this.height = 236});

  @override
  Widget build(BuildContext context) {
    final dark = isDark(context);
    const fan = [
      (-0.27, Pal.rose),
      (0.27, Pal.sky),
      (-0.18, Pal.mint),
      (0.18, Pal.lavender),
      (-0.09, Pal.lemon),
      (0.09, Pal.peach),
    ];
    return SizedBox(
      height: height + 24,
      child: Stack(
        alignment: Alignment.topCenter,
        clipBehavior: Clip.none,
        children: [
          for (final (a, c) in fan)
            Transform.rotate(
              angle: a,
              alignment: const Alignment(0, 1.6),
              child: Container(
                width: width,
                height: height,
                decoration: BoxDecoration(
                  color: dark ? Color.lerp(c, Colors.black, 0.62) : c,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: dark ? 0.08 : 0.85),
                    width: 1.5,
                  ),
                  boxShadow: dark
                      ? null
                      : const [
                          BoxShadow(color: Color(0x1F000000), blurRadius: 10, offset: Offset(0, 4)),
                        ],
                ),
              ),
            ),
          SizedBox(width: width, height: height, child: front),
        ],
      ),
    );
  }
}

/// 经验刻度尺：LV0 ~ LV6，红色指针指到当前进度
class ExpRuler extends StatelessWidget {
  final double value; // 0 ~ max
  final int max;
  const ExpRuler({super.key, required this.value, this.max = 6});

  @override
  Widget build(BuildContext context) {
    final on = Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      height: 40,
      width: double.infinity,
      child: CustomPaint(
        painter: _RulerPainter(
          value.clamp(0, max.toDouble()).toDouble(),
          max,
          on.withValues(alpha: 0.30),
          on.withValues(alpha: 0.55),
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  final double value;
  final int max;
  final Color tick, label;
  _RulerPainter(this.value, this.max, this.tick, this.label);

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 22.0;
    final span = size.width - pad * 2;
    final n = max * 5;
    final p = Paint()
      ..color = tick
      ..strokeWidth = 1.2;
    for (var i = 0; i <= n; i++) {
      final x = pad + span * i / n;
      final major = i % 5 == 0;
      canvas.drawLine(Offset(x, 0), Offset(x, major ? 12 : 6), p);
      if (major) {
        final tp = TextPainter(
          text: TextSpan(
            text: 'LV${i ~/ 5}',
            style: TextStyle(color: label, fontSize: 11),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 17));
      }
    }
    final nx = pad + span * value / max;
    final np = Paint()
      ..color = Pal.needle
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(nx, -22), Offset(nx, 15), np);
  }

  @override
  bool shouldRepaint(_RulerPainter o) => o.value != value || o.tick != tick;
}

/// 斜纹底（海报里「待扣」那块）
class Hatch extends StatelessWidget {
  final Widget? child;
  final double radius;
  const Hatch({super.key, this.child, this.radius = 14});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.10);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CustomPaint(painter: _HatchPainter(c), child: child),
    );
  }
}

class _HatchPainter extends CustomPainter {
  final Color c;
  _HatchPainter(this.c);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = c
      ..strokeWidth = 1.4;
    for (var x = -size.height; x < size.width; x += 7) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), p);
    }
  }

  @override
  bool shouldRepaint(_HatchPainter o) => o.c != c;
}

/// 圆角方块图标（海报日历里的 App 图标格子）
class IconTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  const IconTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: ticketFill(context),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: glassEdge(context)),
                boxShadow: softShadow(context),
              ),
              child: Icon(icon, color: c, size: 26),
            ),
            const SizedBox(height: 6),
            Text(label, maxLines: 1, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

/// 小胶囊标签
class Pill extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  final bool filled;
  const Pill(this.text, {super.key, required this.color, this.icon, this.filled = false});

  @override
  Widget build(BuildContext context) {
    final fg = filled ? Colors.white : color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: filled ? color : color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 4)],
          Text(
            text,
            style: TextStyle(fontSize: 12, color: fg, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

// ---------------- 磨砂胶囊底栏 ----------------

Widget glassPanel(BuildContext c, {required Widget child, double radius = 32}) {
  final dark = isDark(c);
  final r = BorderRadius.circular(radius);
  return DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: r,
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: dark ? 0.45 : 0.12),
          blurRadius: 24,
          offset: const Offset(0, 8),
        ),
      ],
    ),
    child: ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: dark ? const Color(0xCC2A2A2E) : const Color(0xD9FFFFFF),
          shape: RoundedRectangleBorder(
            borderRadius: r,
            side: BorderSide(color: glassEdge(c)),
          ),
          child: child,
        ),
      ),
    ),
  );
}

class NavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int badge;
  const NavItem(this.icon, this.activeIcon, this.label, {this.badge = 0});
}

class FloatingNav extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;
  final List<NavItem> items;
  final IconData actionIcon;
  final String actionTip;
  final VoidCallback onAction;
  const FloatingNav({
    super.key,
    required this.index,
    required this.onTap,
    required this.items,
    required this.actionIcon,
    required this.actionTip,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
        child: Row(
          children: [
            Expanded(
              child: glassPanel(
                context,
                child: SizedBox(
                  height: 64,
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: Row(
                      children: [
                        for (var i = 0; i < items.length; i++)
                          Expanded(child: _item(context, cs, items[i], i == index, () => onTap(i))),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Tooltip(
              message: actionTip,
              child: glassPanel(
                context,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onAction,
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: Icon(actionIcon, size: 26, color: cs.onSurface),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(BuildContext context, ColorScheme cs, NavItem it, bool on, VoidCallback f) {
    final c = on ? cs.primary : cs.onSurfaceVariant;
    final icon = Icon(on ? it.activeIcon : it.icon, size: 23, color: c);
    return InkWell(
      customBorder: const StadiumBorder(),
      onTap: f,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: on ? cs.onSurface.withValues(alpha: 0.07) : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            it.badge > 0 ? Badge(label: Text('${it.badge}'), child: icon) : icon,
            const SizedBox(height: 2),
            Text(
              it.label,
              style: TextStyle(
                fontSize: 11,
                color: c,
                fontWeight: on ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 压在深色渐变上的按钮 / 文字统一改成白色
Widget onDark(BuildContext context, Widget child) {
  final t = Theme.of(context);
  final white = WidgetStatePropertyAll<Color?>(Colors.white);
  return Theme(
    data: t.copyWith(
      textButtonTheme: TextButtonThemeData(style: ButtonStyle(foregroundColor: white)),
      iconButtonTheme: IconButtonThemeData(style: ButtonStyle(foregroundColor: white)),
    ),
    child: DefaultTextStyle.merge(
      style: const TextStyle(color: Colors.white),
      child: child,
    ),
  );
}
