// 学习、AI、设置这几页共用的小零件：圆环、卡片、小节标题、任务行、空状态、完成页。
// 颜色全部从主题拿，换风格、暗色、纯黑都跟着变；动画都看「减弱动态效果」，不循环。
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../adapt.dart';
import '../catfood.dart';
import '../ui.dart';
import '../desk_keys.dart';

/// 动画时长；系统开了「减弱动态效果」就是 0
Duration calmMs(BuildContext c, int ms) => MediaQuery.disableAnimationsOf(c)
    ? Duration.zero
    : Duration(milliseconds: ms);

/// 答对、做完用的绿：不刺眼，压在卡片上字也清楚
Color goodColor(BuildContext c) => c.mz.down.ink;

Color badColor(BuildContext c) =>
    isDark(c) ? const Color(0xFFF0A092) : Theme.of(c).colorScheme.error;

/// 强调色叠在卡片上的浅底
Color washOf(BuildContext c, Color x, [double a = 0.12]) =>
    Color.alphaBlend(x.withValues(alpha: isDark(c) ? a + 0.06 : a), c.mz.card);

const kTab = [FontFeature.tabularFigures()];

/// 学习区的标准卡片：就是公用的 [MzCard]，下面自带一点间距。
/// 里面是一行行能点的内容时（padding 是 0），按下的水波纹也裁成圆角
class SoftCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double radius;
  const SoftCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Sp.l),
    this.margin = const EdgeInsets.only(bottom: Sp.m),
    this.onTap,
    this.onLongPress,
    this.radius = Rd.l,
  });

  @override
  Widget build(BuildContext context) => MzCard(
    margin: margin,
    radius: radius,
    padding: EdgeInsets.zero,
    onTap: onTap,
    onLongPress: onLongPress,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius - 1),
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// 小节标题，右边可以放一个按钮
class SectionHead extends StatelessWidget {
  final String title;
  final Widget? action;
  final String sub;
  const SectionHead(this.title, {super.key, this.action, this.sub = ''});

  @override
  Widget build(BuildContext context) =>
      MzSection(title, sub: sub, trailing: action);
}

/// 卡片里一行行之间的细线
class RowLine extends StatelessWidget {
  final double indent;
  const RowLine({super.key, this.indent = 16});
  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    thickness: 1,
    indent: indent,
    endIndent: 16,
    color: context.mz.edge,
  );
}

/// 进度圆环；不给颜色就是主题的渐变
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
  Widget build(BuildContext context) => RepaintBoundary(
    child: MzRing(
      value,
      size: size,
      stroke: stroke,
      colors: color == null ? null : [color!, color!],
      child: child,
    ),
  );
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

/// 空的、出错的。短句直接用 [MzEmpty]；说明比较长的（怎么用、为什么没有），
/// 图标缩小一点，字用正文的大小左右留宽，好读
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
    this.icon = Icons.pets_rounded,
    this.sticker = 'box',
    this.action,
    this.onAction,
    this.tonal = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final h = context.mz.study;
    return CenterScroll(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (CatFood.on)
              ClipRRect(
                borderRadius: BorderRadius.circular(Rd.xl),
                child: CatSticker(sticker, size: 136),
              )
            else
              SizedBox(
                width: 180,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const LongCat(
                      0.62,
                      height: 98,
                      mood: CatMood.rest,
                      fish: false,
                    ),
                    Positioned(
                      left: 14,
                      top: 0,
                      child: MzIcon(icon, hue: h, size: 32),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 20),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.7,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
            if (onAction != null) ...[
              const SizedBox(height: 20),
              tonal
                  ? OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(132, 46),
                      ),
                      onPressed: onAction,
                      child: Text(action ?? '好'),
                    )
                  : MzButton(action ?? '好', onTap: onAction),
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
    final fg = solid ? context.mz.onFur : color;
    final r = BorderRadius.circular(Rd.m);
    return MzPress(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: r,
          color: solid ? context.mz.fur : washOf(context, color, 0.1),
          border: solid
              ? null
              : Border.all(color: color.withValues(alpha: 0.32)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: r,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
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

  /// 压在页头色块上时给字的颜色
  final Color? on;
  const StepBar({super.key, required this.marks, required this.at, this.on});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = on ?? cs.onSurface;
    final track = fg.withValues(alpha: 0.22);
    final z = context.mz;
    // 太多格就看不清了，换成一整条
    if (marks.length > 40) {
      return MzBar(
        marks.isEmpty ? 0 : at / marks.length,
        height: 8,
        track: track,
      );
    }
    return Row(
      children: [
        for (var i = 0; i < marks.length; i++)
          Expanded(
            child: AnimatedContainer(
              duration: calmMs(context, 220),
              // 正在做的这格高一点
              height: i == at ? 12 : 8,
              margin: EdgeInsets.only(left: i == 0 ? 0 : 4),
              decoration: ShapeDecoration(
                shape: const SlantBorder(radius: 2.5, k: 0.4),
                color: switch (marks[i]) {
                  true => on == null ? goodColor(context) : z.down.vivid,
                  false => on == null ? badColor(context) : z.music.vivid,
                  null => i == at ? z.fur : track,
                },
              ),
            ),
          ),
      ],
    );
  }
}

/// 压在标题栏下面的那一排格子，颜色接着标题栏
class HeadSteps extends StatelessWidget {
  final List<bool?> marks;
  final int at;
  const HeadSteps({super.key, required this.marks, required this.at});

  @override
  Widget build(BuildContext context) {
    final t = headTone(context, context.mz.study);
    return ColoredBox(
      color: t.bg,
      child: SizedBox(
        height: 30,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 14),
          child: Center(
            child: StepBar(marks: marks, at: at, on: t.on),
          ),
        ),
      ),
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
                                  ? const ClipOval(
                                      child: CatSticker('party', size: 122),
                                    )
                                  : Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '$right',
                                          style: Ty.num(
                                            44,
                                            color: cs.onSurface,
                                          ),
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
                        style: Ty.page(context).copyWith(fontSize: 26),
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
                                          style: Ty.num(
                                            21,
                                            color: cs.onSurface,
                                          ),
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
    final z = context.mz;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _BurstPainter(_c, [
            z.find.base,
            z.music.base,
            z.data.base,
            z.down.base,
            z.study.base,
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

/// 自己问的那句：靠右一个浅底气泡
class AskBubble extends StatelessWidget {
  final Widget child;
  const AskBubble({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: Container(
      margin: const EdgeInsets.only(top: 16, bottom: 8, left: 40),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 11),
      constraints: const BoxConstraints(maxWidth: 520),
      decoration: BoxDecoration(
        color: context.mz.study.soft,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(Rd.l),
          topRight: Radius.circular(Rd.l),
          bottomLeft: Radius.circular(Rd.l),
          bottomRight: Radius.circular(6),
        ),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontSize: 15.5,
          height: 1.55,
          color: Theme.of(context).colorScheme.onSurface,
        ),
        child: child,
      ),
    ),
  );
}

/// 各处「问一句」的输入条：上面一排现成的问法，下面圆角输入框 + 发送 / 停止
class AskBar extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final bool enabled;
  final bool busy;
  final VoidCallback onSend;

  /// 不给就没有停止键，忙的时候发送键变灰
  final VoidCallback? onStop;
  final List<String> quick;
  final ValueChanged<String>? onQuick;
  final bool enterSends;
  const AskBar({
    super.key,
    required this.controller,
    required this.hint,
    required this.onSend,
    this.enabled = true,
    this.busy = false,
    this.onStop,
    this.quick = const [],
    this.onQuick,
    this.enterSends = true,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final line = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Rd.xl),
      borderSide: BorderSide(color: z.edge),
    );
    final stop = busy && onStop != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (quick.isNotEmpty)
          HDrag(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              child: Row(
                children: [
                  for (final q in quick)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: MzChip(q, onTap: () => onQuick?.call(q)),
                    ),
                ],
              ),
            ),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 12, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    enabled: enabled,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: enterSends
                        ? TextInputAction.send
                        : TextInputAction.newline,
                    onSubmitted: enterSends ? (_) => onSend() : null,
                    style: const TextStyle(fontSize: 15.5),
                    decoration: InputDecoration(
                      hintText: hint,
                      filled: true,
                      fillColor: z.card,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 13,
                      ),
                      border: line,
                      enabledBorder: line,
                      disabledBorder: line,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Opacity(
                  opacity: enabled && (!busy || stop) ? 1 : 0.4,
                  child: Semantics(
                    button: true,
                    label: stop ? '停止' : '发送',
                    child: MzPress(
                      onTap: !enabled
                          ? null
                          : stop
                          ? onStop
                          : busy
                          ? null
                          : onSend,
                      child: Container(
                        width: 46,
                        height: 46,
                        decoration: ShapeDecoration(
                          shape: const SlantBorder(radius: 13),
                          color: z.fur,
                        ),
                        child: Icon(
                          stop
                              ? Icons.stop_rounded
                              : Icons.arrow_upward_rounded,
                          color: z.onFur,
                          size: 22,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 两面的卡片，换 [back] 就翻过去（带一点透视）；减弱动态效果时直接换面
class FlipFace extends StatelessWidget {
  final bool back;
  final Widget front;
  final Widget rear;
  const FlipFace({
    super.key,
    required this.back,
    required this.front,
    required this.rear,
  });

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: back ? 1 : 0),
    duration: calmMs(context, 360),
    curve: Curves.easeInOutCubic,
    builder: (context, v, _) {
      final r = v > 0.5;
      return Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..setEntry(3, 2, 0.0011)
          ..rotateY(v * math.pi),
        child: Transform(
          alignment: Alignment.center,
          transform: Matrix4.rotationY(r ? math.pi : 0),
          child: r ? rear : front,
        ),
      );
    },
  );
}
