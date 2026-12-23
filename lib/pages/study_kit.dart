// 学习、AI、设置这几页共用的小零件：圆环、卡片、小节标题、任务行、空状态、完成页。
// 颜色全部从主题拿，换风格、暗色、纯黑都跟着变；动画都看「减弱动态效果」，不循环。
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../adapt.dart';
import '../catfood.dart';
import '../ui.dart';

/// 系统开了「减弱动态效果」就不动
Duration calm(BuildContext c, int ms) => MediaQuery.disableAnimationsOf(c)
    ? Duration.zero
    : Duration(milliseconds: ms);

/// 答对、做完用的绿：不刺眼，压在卡片上字也清楚
Color goodColor(BuildContext c) =>
    isDark(c) ? const Color(0xFF9DC590) : const Color(0xFF4A7A41);

Color badColor(BuildContext c) =>
    isDark(c) ? const Color(0xFFE99A8E) : Theme.of(c).colorScheme.error;

/// 强调色叠在卡片上的浅底
Color washOf(BuildContext c, Color x, [double a = 0.12]) => Color.alphaBlend(
  x.withValues(alpha: isDark(c) ? a + 0.06 : a),
  ticketFill(c),
);

/// 装饰浅底：亮色直接用主题的粉彩，暗色压到卡片里
Color softTint(BuildContext c, Color tint) => isDark(c)
    ? Color.lerp(ticketFill(c), tint, 0.16)!
    : Color.lerp(ticketFill(c), tint, 0.8)!;

const kTab = [FontFeature.tabularFigures()];

/// 一张安静的卡片：细边、没有阴影
class SoftCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;
  final Color? line;
  final double radius;
  const SoftCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin = const EdgeInsets.only(bottom: 12),
    this.onTap,
    this.onLongPress,
    this.color,
    this.line,
    this.radius = 20,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: margin,
    child: Material(
      color: color ?? ticketFill(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: line ?? glassEdge(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null && onLongPress == null
          ? Padding(padding: padding, child: child)
          : InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Padding(padding: padding, child: child),
            ),
    ),
  );
}

/// 小节标题：左边标题，右边可以放一个动作
class SectionHead extends StatelessWidget {
  final String title;
  final Widget? action;
  final String sub;
  const SectionHead(this.title, {super.key, this.action, this.sub = ''});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 0, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: serifStyle(18, color: cs.onSurface)),
                  if (sub.isNotEmpty)
                    Text(
                      sub,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

/// 图标垫一块浅色
class IconPad extends StatelessWidget {
  final IconData icon;
  final Color? tint;
  final Color? fg;
  final double size;
  const IconPad(this.icon, {super.key, this.tint, this.fg, this.size = 40});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: softTint(context, tint ?? context.tint.peach),
      borderRadius: BorderRadius.circular(size * 0.32),
    ),
    child: Icon(
      icon,
      size: size * 0.52,
      color: fg ?? Theme.of(context).colorScheme.onSurface,
    ),
  );
}

/// 进度圆环，第一次出现从 0 转到位，之后只补变化的那段
class Ring extends StatelessWidget {
  final double value;
  final double size;
  final double stroke;
  final Color? color;
  final Widget? child;
  const Ring({
    super.key,
    required this.value,
    this.size = 84,
    this.stroke = 8,
    this.color,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value.clamp(0.0, 1.0)),
        duration: calm(context, 700),
        curve: Curves.easeOutCubic,
        builder: (context, v, child) => CustomPaint(
          painter: _RingPainter(
            v,
            stroke,
            color ?? cs.primary,
            cs.onSurface.withValues(alpha: isDark(context) ? 0.14 : 0.08),
          ),
          child: SizedBox(
            width: size,
            height: size,
            child: Center(child: child),
          ),
        ),
        child: child,
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double v, stroke;
  final Color c, track;
  _RingPainter(this.v, this.stroke, this.c, this.track);

  @override
  void paint(Canvas canvas, Size size) {
    final r = (size.shortestSide - stroke) / 2;
    final o = size.center(Offset.zero);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(o, r, p..color = track);
    if (v > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: o, radius: r),
        -math.pi / 2,
        2 * math.pi * v,
        false,
        p..color = c,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter o) =>
      o.v != v || o.c != c || o.track != track || o.stroke != stroke;
}

/// 圆头进度条
class SoftBar extends StatelessWidget {
  final double value;
  final double height;
  final Color? color;
  const SoftBar(this.value, {super.key, this.height = 6, this.color});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0.0, 1.0)),
      duration: calm(context, 500),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: LinearProgressIndicator(
          value: v,
          minHeight: height,
          color: color ?? cs.primary,
          backgroundColor: cs.onSurface.withValues(
            alpha: isDark(context) ? 0.14 : 0.08,
          ),
        ),
      ),
    );
  }
}

/// 小标签
class SoftTag extends StatelessWidget {
  final String text;
  final Color? color;
  final IconData? icon;
  const SoftTag(this.text, {super.key, this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: washOf(context, c, 0.09),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: c),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                color: c,
                fontFeatures: kTab,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 空的、出错的：猫粮模式放贴纸，平时放一个浅底图标
class QuietNote extends StatelessWidget {
  final String text;
  final IconData icon;
  final String sticker;
  final String? action;
  final VoidCallback? onAction;
  final bool tonal;
  const QuietNote(
    this.text, {
    super.key,
    this.icon = Icons.spa_outlined,
    this.sticker = 'box',
    this.action,
    this.onAction,
    this.tonal = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return CenterScroll(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (CatFood.on)
              CatSticker(sticker, size: 132)
            else
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: softTint(context, context.tint.lavender),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 32, color: cs.onSurfaceVariant),
              ),
            const SizedBox(height: 18),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.65,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
            if (onAction != null) ...[
              const SizedBox(height: 18),
              tonal
                  ? FilledButton.tonal(
                      onPressed: onAction,
                      child: Text(action ?? '好'),
                    )
                  : FilledButton(
                      onPressed: onAction,
                      child: Text(action ?? '好'),
                    ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 大按钮：练习页底下那种，上面一行大字，下面一行小字
class BigChoice extends StatelessWidget {
  final String label;
  final String sub;
  final IconData? icon;
  final Color color;
  final bool solid;
  final VoidCallback? onTap;
  const BigChoice({
    super.key,
    required this.label,
    required this.color,
    this.sub = '',
    this.icon,
    this.solid = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = solid ? cs.onPrimary : color;
    return Material(
      color: solid ? color : washOf(context, color, 0.1),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: solid
            ? BorderSide.none
            : BorderSide(color: color.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 19, color: fg),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
                if (sub.isNotEmpty)
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: fg.withValues(alpha: 0.82),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 练习页顶上那条：做到第几个，对的绿、错的红，没做的留白
class StepBar extends StatelessWidget {
  /// 每一格：null 没做，true 对，false 错
  final List<bool?> marks;
  final int at;
  const StepBar({super.key, required this.marks, required this.at});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final track = cs.onSurface.withValues(alpha: isDark(context) ? 0.16 : 0.09);
    // 太多格就看不清了，换成一整条
    if (marks.length > 40) {
      return SoftBar(marks.isEmpty ? 0 : at / marks.length, height: 5);
    }
    return Row(
      children: [
        for (var i = 0; i < marks.length; i++)
          Expanded(
            child: AnimatedContainer(
              duration: calm(context, 220),
              height: 5,
              margin: EdgeInsets.only(left: i == 0 ? 0 : 3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                color: switch (marks[i]) {
                  true => goodColor(context),
                  false => badColor(context).withValues(alpha: 0.75),
                  null => i == at ? cs.primary.withValues(alpha: 0.55) : track,
                },
              ),
            ),
          ),
      ],
    );
  }
}

/// 做完一轮：圆环转到位、撒一把纸片（只一次），下面放统计和要再看的
class FinishView extends StatelessWidget {
  final String title;
  final String sub;
  final int right;
  final int total;
  final List<(String, String)> stats;
  final List<Widget> more;
  final List<Widget> buttons;
  const FinishView({
    super.key,
    required this.title,
    required this.sub,
    required this.right,
    required this.total,
    this.stats = const [],
    this.more = const [],
    required this.buttons,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final v = total == 0 ? 1.0 : right / total;
    return SafeArea(
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 208,
                        child: Stack(
                          alignment: Alignment.center,
                          clipBehavior: Clip.none,
                          children: [
                            const Positioned.fill(child: PaperBurst()),
                            Ring(
                              value: v,
                              size: 152,
                              stroke: 11,
                              color: goodColor(context),
                              child: CatFood.on
                                  ? const CatSticker('party', size: 104)
                                  : Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '$right',
                                          style: serifStyle(
                                            44,
                                            color: cs.onSurface,
                                            height: 1,
                                          ).copyWith(fontFeatures: kTab),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '共 $total',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: serifStyle(24, color: cs.onSurface),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        sub,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          height: 1.6,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      if (stats.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        SoftCard(
                          margin: EdgeInsets.zero,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              for (final (a, b) in stats)
                                Expanded(
                                  child: Column(
                                    children: [
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          a,
                                          style: serifStyle(
                                            21,
                                            color: cs.onSurface,
                                          ).copyWith(fontFeatures: kTab),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        b,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                      if (more.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        ...more,
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 508),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
              child: Row(
                children: [
                  for (final (i, b) in buttons.indexed) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(child: b),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一把小纸片，从中间散开、落下、淡掉，只放一次；减弱动态效果时不出现
class PaperBurst extends StatefulWidget {
  const PaperBurst({super.key});
  @override
  State<PaperBurst> createState() => _PaperBurstState();
}

class _PaperBurstState extends State<PaperBurst>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      if (!MediaQuery.disableAnimationsOf(context)) _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tint;
    final cs = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _BurstPainter(_c, [
            cs.primary,
            goodColor(context),
            t.indigoLight,
            Color.lerp(t.lemon, cs.primary, 0.35)!,
            t.plum,
          ]),
        ),
      ),
    );
  }
}

class _BurstPainter extends CustomPainter {
  final Animation<double> a;
  final List<Color> cs;
  _BurstPainter(this.a, this.cs) : super(repaint: a);

  @override
  void paint(Canvas canvas, Size size) {
    final v = a.value;
    if (v <= 0 || v >= 1) return;
    final o = size.center(Offset.zero);
    final out = Curves.easeOutCubic.transform(v);
    final rnd = math.Random(7);
    final p = Paint();
    for (var i = 0; i < 34; i++) {
      final ang = rnd.nextDouble() * 2 * math.pi;
      final far = 84 + rnd.nextDouble() * 84;
      final spin = (rnd.nextDouble() - 0.5) * 9;
      final w = 5 + rnd.nextDouble() * 5;
      final d = Offset(
        math.cos(ang) * far * out * 1.15,
        math.sin(ang) * far * out + 46 * v * v,
      );
      p.color = cs[i % cs.length].withValues(alpha: (1 - v * v).clamp(0, 1));
      canvas
        ..save()
        ..translate(o.dx + d.dx, o.dy + d.dy)
        ..rotate(ang + spin * v)
        ..drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset.zero, width: w, height: w * 0.55),
            const Radius.circular(1.6),
          ),
          p,
        )
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_BurstPainter o) => false;
}
