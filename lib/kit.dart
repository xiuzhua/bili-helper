// 喵载界面零件（v1.8 新前端）。ui.dart 已经 export 它，页面只要 import ui.dart。
//
// 一套东西只有一个来源：颜色从 context.mz 拿，间距 Sp，圆角 Rd，动画 Mo，字 Ty。
// 性能约定（小米 6 / 安卓 9 也要顺）：不用 BackdropFilter；圆角一律 RRect（老显卡裁得快）；
// 会一直动的只有「正在播放」的小柱子，离开屏幕（TickerMode）和系统关了动画时都会停。
//
// 参考（只借思路，代码自己写）：
//   PiliPlus（GPL-3.0）悬浮底栏；Namida（自有协议，没有抄代码）把封面预先糊成小图当光晕，不实时模糊；
//   Wonderous（MIT）衬线大标题 + 统一的动画时长表。
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'catfood.dart';
import 'ui.dart';
import 'widgets.dart' show httpsImg;

/// 间距
abstract final class Sp {
  static const xs = 4.0, s = 8.0, m = 12.0, l = 16.0, xl = 24.0, xxl = 32.0;

  /// 页面左右边距
  static const page = 16.0;
}

/// 圆角：小控件 / 按钮输入框 / 卡片 / 大卡片弹窗
abstract final class Rd {
  static const s = 10.0, m = 14.0, l = 20.0, xl = 28.0, pill = 999.0;
}

/// 动画时长和曲线
abstract final class Mo {
  static const fast = Duration(milliseconds: 160);
  static const base = Duration(milliseconds: 280);
  static const slow = Duration(milliseconds: 520);

  /// 进场、展开：快出慢收
  static const out = Cubic(0.16, 1, 0.3, 1);

  /// 选中、弹起：过冲一点点再回来
  static const spring = Cubic(0.34, 1.45, 0.64, 1);
}

/// 系统里关了动画：不做位移和循环动画
bool calm(BuildContext c) => MediaQuery.maybeDisableAnimationsOf(c) ?? false;

/// 字：标题用衬线，其余用系统字体
abstract final class Ty {
  /// 主页问候、空页面这种一屏只有一句的大字
  static TextStyle hero(BuildContext c, {Color? color}) =>
      serifStyle(34, height: 1.16, color: color ?? _on(c));

  /// 页面标题
  static TextStyle page(BuildContext c, {Color? color}) =>
      serifStyle(30, height: 1.18, color: color ?? _on(c));

  /// 卡片里的大标题
  static TextStyle card(BuildContext c, {Color? color}) =>
      serifStyle(21, height: 1.28, color: color ?? _on(c));

  /// 区块标题
  static TextStyle section(BuildContext c, {Color? color}) => TextStyle(
    fontSize: 17,
    height: 1.3,
    fontWeight: FontWeight.w700,
    color: color ?? _on(c),
  );

  /// 列表主文字
  static TextStyle row(BuildContext c, {Color? color}) => TextStyle(
    fontSize: 14.5,
    height: 1.35,
    fontWeight: FontWeight.w500,
    color: color ?? _on(c),
  );

  /// 说明
  static TextStyle sub(BuildContext c, {Color? color}) => TextStyle(
    fontSize: 12.5,
    height: 1.4,
    color: color ?? Theme.of(c).colorScheme.onSurfaceVariant,
  );

  /// 小标签（卡片左上角那种，字距放开一点）
  static TextStyle eyebrow(BuildContext c, {Color? color}) => TextStyle(
    fontSize: 11.5,
    height: 1.3,
    letterSpacing: 0.6,
    fontWeight: FontWeight.w700,
    color: color ?? context0(c),
  );

  /// 数字
  static TextStyle num(double size, {Color? color}) => TextStyle(
    fontSize: size,
    height: 1.1,
    letterSpacing: -size * 0.03,
    fontWeight: FontWeight.w800,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  static Color _on(BuildContext c) => Theme.of(c).colorScheme.onSurface;
  static Color context0(BuildContext c) =>
      Theme.of(c).colorScheme.onSurfaceVariant;
}

/// 一种功能色：[base] 图标、进度；[soft] 浅底；[ink] 压在浅底上的字
@immutable
class Hue {
  final Color base, soft, ink;
  const Hue(this.base, this.soft, this.ink);

  /// 压白字的渐变
  LinearGradient get fill => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color.lerp(base, Colors.white, 0.10)!, _deep(base)],
  );

  static Color _deep(Color c) {
    final h = HSLColor.fromColor(c);
    return h
        .withHue((h.hue + 350) % 360)
        .withLightness((h.lightness * 0.84).clamp(0.0, 1.0))
        .toColor();
  }
}

/// 新前端用到的颜色，全部从当前风格算出来（暖纸、壁纸取色、Catppuccin、纯黑都有对应的一套）
@immutable
class MzColors {
  final bool dark;

  /// 卡片 / 凹进去的底 / 描边
  final Color card, sunk, edge;

  /// 主渐变：[candy] 做装饰（进度条、圆环）；[candyDeep] 上面可以压白字
  final LinearGradient candy, candyDeep;

  /// 听歌 / 学习 / 下载 / 发现 / AI / 数据
  final Hue music, study, down, find, ai, data;

  /// 卡片阴影 / 悬浮条阴影（深色下没有阴影，靠描边和更亮的底分层）
  final List<BoxShadow> raised, floating;

  const MzColors._({
    required this.dark,
    required this.card,
    required this.sunk,
    required this.edge,
    required this.candy,
    required this.candyDeep,
    required this.music,
    required this.study,
    required this.down,
    required this.find,
    required this.ai,
    required this.data,
    required this.raised,
    required this.floating,
  });

  static ThemeData? _key;
  static MzColors? _val;

  static MzColors of(BuildContext c) {
    final th = Theme.of(c);
    if (identical(th, _key)) return _val!;
    _key = th;
    return _val = _make(th);
  }

  static MzColors _make(ThemeData th) {
    final cs = th.colorScheme;
    final dark = th.brightness == Brightness.dark;
    final t =
        th.extension<Tints>() ?? (dark ? Tints.warmDark : Tints.warmLight);
    final card = dark ? t.surfDark : t.cream;
    final a = t.candyA ?? t.indigoLight;
    final b = t.candyB ?? t.plum;
    Hue hue(Color raw) {
      // 换了别的风格时往强调色靠一点，看着是一家的
      final own = t.deepB == const Color(0xFFDD3F78);
      final c = own ? raw : Color.lerp(raw, t.deepB ?? t.indigo, 0.14)!;
      return Hue(
        dark ? Color.lerp(c, Colors.white, 0.16)! : c,
        Color.lerp(card, c, dark ? 0.24 : 0.13)!,
        dark
            ? Color.lerp(c, Colors.white, 0.52)!
            : Color.lerp(c, Colors.black, 0.30)!,
      );
    }

    LinearGradient g(Color x, Color y) => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [x, y],
    );
    final shade = Color.lerp(t.indigo, Colors.black, 0.72)!;
    return MzColors._(
      dark: dark,
      card: card,
      sunk: dark
          ? Color.lerp(cs.surface, Colors.black, 0.22)!
          : Color.lerp(cs.surface, cs.onSurface, 0.045)!,
      edge: dark
          ? Color.lerp(card, Colors.white, 0.09)!
          : cs.outlineVariant.withValues(alpha: 0.75),
      candy: g(a, b),
      candyDeep: g(
        t.deepA ?? t.indigo,
        t.deepB ?? Color.lerp(t.indigo, t.plum, 0.7)!,
      ),
      music: hue(const Color(0xFFDD3F78)),
      study: hue(const Color(0xFF3A73D9)),
      down: hue(const Color(0xFF1F9468)),
      find: hue(const Color(0xFFE8622C)),
      ai: hue(const Color(0xFF7A55DB)),
      data: hue(const Color(0xFFB57A12)),
      raised: dark
          ? const []
          : [
              BoxShadow(
                color: shade.withValues(alpha: 0.05),
                blurRadius: 3,
                offset: const Offset(0, 1),
              ),
              BoxShadow(
                color: shade.withValues(alpha: 0.07),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
      floating: dark
          ? const [
              BoxShadow(
                color: Color(0x73000000),
                blurRadius: 20,
                offset: Offset(0, 8),
              ),
            ]
          : [
              BoxShadow(
                color: shade.withValues(alpha: 0.16),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
    );
  }
}

extension MzX on BuildContext {
  MzColors get mz => MzColors.of(this);
}

// ---------------- 按压 ----------------

/// 按下缩一点、松手弹回。包在任何可点的大块外面；点击本身还是里面的 InkWell 管
class MzPress extends StatefulWidget {
  final Widget child;

  /// 直接给 onTap 就不用里面再套 InkWell（会带一下轻震）
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  const MzPress({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.965,
  });

  @override
  State<MzPress> createState() => _MzPressState();
}

class _MzPressState extends State<MzPress> {
  bool _down = false, _over = false;
  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  /// 鼠标移上来轻轻抬一点（手机上不会触发）
  void _hover(bool v) {
    if (_over != v && mounted) setState(() => _over = v);
  }

  @override
  Widget build(BuildContext context) {
    Widget w = Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: calm(context)
            ? 1
            : _down
            ? widget.scale
            : _over
            ? 1.012
            : 1,
        duration: _down ? const Duration(milliseconds: 90) : Mo.slow,
        curve: _down ? Curves.easeOut : Mo.spring,
        child: widget.child,
      ),
    );
    if (widget.onTap != null || widget.onLongPress != null) {
      w = Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  widget.onTap!();
                },
          onSecondaryTap: widget.onLongPress,
          onLongPress: widget.onLongPress,
          child: w,
        ),
      );
    }
    return MouseRegion(
      cursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      onEnter: (_) => _hover(true),
      onExit: (_) => _hover(false),
      child: w,
    );
  }
}

// ---------------- 猫耳 ----------------

/// 带两只猫耳朵的圆角框：喵载的招牌轮廓。只用在头像、选中的底栏项、空页面、主按钮这几处，别到处贴
class EarsBorder extends ShapeBorder {
  final double radius;

  /// 耳朵高度
  final double ear;
  final BorderSide side;
  const EarsBorder({
    this.radius = 16,
    this.ear = 7,
    this.side = BorderSide.none,
  });

  Path _path(Rect r) {
    final rad = math.min(radius, r.shortestSide / 2);
    final body = Path()
      ..addRRect(RRect.fromRectAndRadius(r, Radius.circular(rad)));
    // 耳朵：根部落在圆角里面一点，尖端磨圆
    final w = ear * 1.9;
    final x = math.max(rad * 0.42, r.width * 0.10);
    Path one(double dir) {
      final cx = dir > 0 ? r.left + x : r.right - x;
      final p = Path()
        ..moveTo(cx - dir * ear * 0.35, r.top + rad * 0.62)
        ..lineTo(cx + dir * w * 0.12, r.top - ear * 0.62)
        ..quadraticBezierTo(
          cx + dir * w * 0.20,
          r.top - ear,
          cx + dir * w * 0.40,
          r.top - ear * 0.72,
        )
        ..lineTo(cx + dir * w * 1.12, r.top + 1.5)
        ..lineTo(cx + dir * w * 1.0, r.top + rad * 0.8)
        ..close();
      return p;
    }

    return Path.combine(
      PathOperation.union,
      Path.combine(PathOperation.union, body, one(1)),
      one(-1),
    );
  }

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);
  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      _path(rect.deflate(side.width));
  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    canvas.drawPath(_path(rect.deflate(side.width / 2)), side.toPaint());
  }

  @override
  ShapeBorder scale(double t) =>
      EarsBorder(radius: radius * t, ear: ear * t, side: side.scale(t));
}

/// 从卡片边上探头的橘猫（App 图标里那只；大肥鱼模式换成鲸鱼娘）。点一下会弹一下，[onTap] 可以让它说句话
class MzPeek extends StatefulWidget {
  final double width;
  final VoidCallback? onTap;
  const MzPeek({super.key, this.width = 108, this.onTap});

  @override
  State<MzPeek> createState() => _MzPeekState();
}

class _MzPeekState extends State<MzPeek> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.value == 0 && !_c.isAnimating) {
      calm(context) ? _c.value = 1 : _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.width * 300 / 468;
    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        if (!calm(context)) _c.forward(from: 0.25);
        widget.onTap?.call();
      },
      child: ClipRect(
        child: SizedBox(
          width: widget.width,
          height: h,
          child: AnimatedBuilder(
            animation: _c,
            child: ListenableBuilder(
              listenable: CatFood.any,
              builder: (_, _) => Image.asset(
                CatFood.peek,
                width: widget.width,
                cacheWidth: 468,
                fit: BoxFit.fitWidth,
                alignment: Alignment.topCenter,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            builder: (_, child) => FractionalTranslation(
              translation: Offset(
                0,
                1 - Curves.easeOutBack.transform(_c.value),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------- 卡片 ----------------

/// 标准卡片：有厚度的底 + 细描边。给 [hue] 就是浅色块，给 [gradient] 就是渐变卡（上面压白字）
class MzCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding, margin;
  final double radius;
  final Color? color;
  final Hue? hue;
  final Gradient? gradient;
  final VoidCallback? onTap, onLongPress;
  const MzCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Sp.l),
    this.margin = EdgeInsets.zero,
    this.radius = Rd.l,
    this.color,
    this.hue,
    this.gradient,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final r = BorderRadius.circular(radius);
    final flat = hue != null;
    final body = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        color: gradient == null ? (color ?? hue?.soft ?? z.card) : null,
        gradient: gradient,
        border: gradient != null || flat ? null : Border.all(color: z.edge),
        boxShadow: flat ? null : z.raised,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          onSecondaryTap: onLongPress,
          onLongPress: onLongPress,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
    return Padding(
      padding: margin,
      child: onTap == null ? body : MzPress(scale: 0.98, child: body),
    );
  }
}

/// 图标小方块：浅底 + 功能色图标；[solid] 是实心渐变 + 白图标
class MzIcon extends StatelessWidget {
  final IconData icon;
  final Hue hue;
  final double size;
  final bool solid;
  const MzIcon(
    this.icon, {
    super.key,
    required this.hue,
    this.size = 40,
    this.solid = false,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: solid ? null : hue.soft,
      gradient: solid ? hue.fill : null,
      borderRadius: BorderRadius.circular(size * 0.34),
    ),
    child: Icon(
      icon,
      size: size * 0.52,
      color: solid ? Colors.white : hue.base,
    ),
  );
}

/// 页面顶上那片柔光（一次画好，不模糊、不动）。放在 Stack 最底下
class MzAura extends StatelessWidget {
  final double height;
  final Color? a, b;
  const MzAura({super.key, this.height = 340, this.a, this.b});

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final bg = Theme.of(context).scaffoldBackgroundColor;
    final k = z.dark ? 0.20 : 0.26;
    final ca = a ?? z.candy.colors.first, cb = b ?? z.candy.colors.last;
    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.9, -1.1),
                    radius: 1.15,
                    colors: [
                      ca.withValues(alpha: k),
                      ca.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(1.1, -0.7),
                    radius: 1.0,
                    colors: [
                      cb.withValues(alpha: k * 0.8),
                      cb.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.35, 1],
                    colors: [bg.withValues(alpha: 0), bg],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 把封面当成一片光：只下一张 32 像素宽的小图放大，天然就是糊的，不用实时模糊。
/// [url] 是 B站 封面地址；空的就用主渐变
class MzCoverAura extends StatelessWidget {
  final String url;

  /// 上面再压多深（0~1）。要放白字给 0.45 以上
  final double dim;
  const MzCoverAura(this.url, {super.key, this.dim = 0.45});

  @override
  Widget build(BuildContext context) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(gradient: context.mz.candyDeep),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        if (url.isEmpty)
          fallback
        else
          Image.network(
            httpsImg(url, '32w_20h_1c'),
            fit: BoxFit.cover,
            cacheWidth: 10,
            filterQuality: FilterQuality.high, // 三次插值，放大才没有方块
            gaplessPlayback: true,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => fallback,
          ),
        ColoredBox(color: Colors.black.withValues(alpha: dim)),
      ],
    );
  }
}

// ---------------- 标题 ----------------

/// 区块标题：左边标题 + 说明，右边一个文字按钮
class MzSection extends StatelessWidget {
  final String title;
  final String? sub;
  final String? action;
  final VoidCallback? onAction;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  const MzSection(
    this.title, {
    super.key,
    this.sub,
    this.action,
    this.onAction,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(4, 22, 0, 10),
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Ty.section(context)),
                if (sub != null && sub!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(sub!, style: Ty.sub(context)),
                  ),
              ],
            ),
          ),
          ?trailing,
          if (action != null)
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 36),
                foregroundColor: cs.primary,
              ),
              onPressed: onAction,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(action!, style: const TextStyle(fontSize: 13)),
                  const Icon(Icons.chevron_right_rounded, size: 18),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------- 按钮 / 标签 / 切换 ----------------

/// 主按钮：糖果渐变 + 白字。一屏最多一颗
class MzButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool wide;
  final double height;
  const MzButton(
    this.label, {
    super.key,
    this.icon,
    this.onTap,
    this.wide = false,
    this.height = 48,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final on = onTap != null;
    return Opacity(
      opacity: on ? 1 : 0.45,
      child: MzPress(
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: height),
          width: wide ? double.infinity : null,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
          decoration: BoxDecoration(
            gradient: z.candyDeep,
            borderRadius: BorderRadius.circular(Rd.pill),
            boxShadow: on && !z.dark
                ? [
                    BoxShadow(
                      color: z.candyDeep.colors.last.withValues(alpha: 0.28),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 20, color: Colors.white),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: // 放不下就整体缩小，按钮上的字不能只剩半句
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 可点的小胶囊（筛选、分类）。选中变实心
class MzChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool on;
  final VoidCallback? onTap;
  final Hue? hue;
  const MzChip(
    this.label, {
    super.key,
    this.icon,
    this.on = false,
    this.onTap,
    this.hue,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    final fg = on ? cs.surface : cs.onSurface;
    return MzPress(
      scale: 0.94,
      child: Material(
        color: on ? cs.onSurface : z.card,
        shape: StadiumBorder(
          side: BorderSide(color: on ? cs.onSurface : z.edge),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 16,
                    color: on ? cs.surface : hue?.base ?? cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.25,
                    color: fg,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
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

/// 分段切换：一颗浮起来的滑块带回弹地滑过去。2~4 项用它，更多用一排 MzChip
class MzSeg extends StatelessWidget {
  final List<String> labels;
  final List<IconData>? icons;
  final int index;
  final ValueChanged<int> onTap;
  const MzSeg({
    super.key,
    required this.labels,
    this.icons,
    required this.index,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    final n = labels.length;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35, // 几格挤一行，字再大就看不全了
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: z.sunk,
          borderRadius: BorderRadius.circular(Rd.pill),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedAlign(
                duration: calm(context) ? Duration.zero : Mo.slow,
                curve: Mo.spring,
                alignment: Alignment(n <= 1 ? 0 : -1 + 2 * index / (n - 1), 0),
                child: FractionallySizedBox(
                  widthFactor: 1 / n,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: z.dark ? cs.surfaceContainerHighest : z.card,
                      borderRadius: BorderRadius.circular(Rd.pill),
                      boxShadow: z.raised,
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < n; i++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == index,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (i == index) return;
                          HapticFeedback.selectionClick();
                          onTap(i);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 9,
                            horizontal: 4,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (icons != null) ...[
                                Icon(
                                  icons![i],
                                  size: 16,
                                  color: i == index
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                ),
                                const SizedBox(width: 5),
                              ],
                              Flexible(
                                child: Text(
                                  labels[i],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.3,
                                    color: i == index
                                        ? cs.onSurface
                                        : cs.onSurfaceVariant,
                                    fontWeight: i == index
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- 进度 ----------------

/// 渐变进度条，头上有一点亮。[value] 为 null = 不知道多久（来回扫，系统关动画时静止）
class MzBar extends StatelessWidget {
  final double? value;
  final double height;
  final Gradient? gradient;
  final Color? track;
  const MzBar(
    this.value, {
    super.key,
    this.height = 6,
    this.gradient,
    this.track,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final cs = Theme.of(context).colorScheme;
    final bg = track ?? cs.onSurface.withValues(alpha: 0.09);
    if (value == null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: LinearProgressIndicator(
          minHeight: height,
          value: calm(context) ? 0.3 : null,
          color: z.candy.colors.last,
          backgroundColor: bg,
        ),
      );
    }
    return Semantics(
      value: '${(value!.clamp(0, 1) * 100).round()}%',
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(height),
        ),
        alignment: Alignment.centerLeft,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value!.clamp(0.0, 1.0).toDouble()),
          duration: calm(context) ? Duration.zero : Mo.slow,
          curve: Mo.out,
          builder: (_, v, _) => v <= 0
              ? const SizedBox.shrink()
              : FractionallySizedBox(
                  widthFactor: v,
                  child: Container(
                    height: height,
                    constraints: BoxConstraints(minWidth: height),
                    decoration: BoxDecoration(
                      gradient: gradient ?? z.candy,
                      borderRadius: BorderRadius.circular(height),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// 圆环进度，中间放字
class MzRing extends StatelessWidget {
  final double value;
  final double size, stroke;
  final List<Color>? colors;
  final Color? track;
  final Widget? child;
  const MzRing(
    this.value, {
    super.key,
    this.size = 64,
    this.stroke = 7,
    this.colors,
    this.track,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0.0, 1.0).toDouble()),
      duration: calm(context)
          ? Duration.zero
          : const Duration(milliseconds: 1000),
      curve: Mo.out,
      builder: (_, v, ch) => CustomPaint(
        size: Size.square(size),
        painter: _RingPainter(
          v,
          stroke,
          colors ?? z.candy.colors,
          track ??
              Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.09),
        ),
        child: ch,
      ),
      child: SizedBox.square(
        dimension: size,
        child: Center(child: child),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double v, stroke;
  final List<Color> colors;
  final Color track;
  _RingPainter(this.v, this.stroke, this.colors, this.track);

  @override
  void paint(Canvas canvas, Size size) {
    final r = (Offset.zero & size).deflate(stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke
      ..color = track;
    canvas.drawArc(r, 0, math.pi * 2, false, p);
    if (v <= 0) return;
    p.color = Colors.black; // 画笔的透明度会乘到渐变上，先还原成不透明
    p.shader = SweepGradient(
      colors: [...colors, colors.first],
      transform: const GradientRotation(-math.pi / 2 - 0.12),
    ).createShader(r);
    canvas.drawArc(r, -math.pi / 2, math.pi * 2 * v, false, p);
  }

  @override
  bool shouldRepaint(_RingPainter o) => o.v != v || o.track != track;
}

/// 「正在播放」的小柱子。不在屏幕上、[on] 是假、系统关了动画：都停住
class MzEq extends StatefulWidget {
  final bool on;
  final double size;
  final Color? color;
  const MzEq({super.key, this.on = true, this.size = 18, this.color});

  @override
  State<MzEq> createState() => _MzEqState();
}

class _MzEqState extends State<MzEq> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  void _sync() {
    final go = widget.on && !calm(context);
    if (go && !_c.isAnimating) _c.repeat();
    if (!go && _c.isAnimating) _c.stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(MzEq old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.square(widget.size),
      painter: _EqPainter(
        _c,
        widget.color ?? Theme.of(context).colorScheme.primary,
      ),
    ),
  );
}

class _EqPainter extends CustomPainter {
  final Animation<double> a;
  final Color color;
  _EqPainter(this.a, this.color) : super(repaint: a);

  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()..color = color;
    const n = 4;
    final w = s.width / (n * 2 - 1);
    for (var i = 0; i < n; i++) {
      final t = a.value * math.pi * 2;
      final h =
          s.height *
          (0.38 +
              0.32 * (0.5 + 0.5 * math.sin(t * (1 + i % 2) + i * 1.7)) +
              0.24 * (0.5 + 0.5 * math.sin(t * 3 + i * 2.3)));
      canvas.drawRRect(
        RRect.fromLTRBR(
          i * w * 2,
          s.height - h,
          i * w * 2 + w,
          s.height,
          Radius.circular(w / 2),
        ),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_EqPainter o) => o.color != color;
}

// ---------------- 加载 / 空 / 出错 ----------------

/// 小号加载动画：戴猫耳的爪子牌一呼一吸。列表末尾、弹窗里用；整页加载用骨架屏
class MzLoading extends StatelessWidget {
  final double size;
  const MzLoading({super.key, this.size = 44});

  @override
  Widget build(BuildContext context) => Semantics(
    label: '加载中',
    child: MzShimmer(
      child: Padding(
        padding: EdgeInsets.only(top: size * 0.2),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: EarsBorder(radius: size * 0.36, ear: size * 0.18),
            gradient: context.mz.candyDeep,
          ),
          child: SizedBox(
            width: size,
            height: size * 0.88,
            child: Icon(
              Icons.pets_rounded,
              size: size * 0.46,
              color: Colors.white,
            ),
          ),
        ),
      ),
    ),
  );
}

/// 骨架屏的一块。外面要套 [MzShimmer] 才会一起扫光（一个动画管整页）
class MzSkel extends StatelessWidget {
  final double? width, height;
  final double radius;
  const MzSkel({super.key, this.width, this.height, this.radius = 8});

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

/// 一呼一吸的加载动画：整片只改透明度，很便宜
class MzShimmer extends StatefulWidget {
  final Widget child;
  const MzShimmer({super.key, required this.child});

  @override
  State<MzShimmer> createState() => _MzShimmerState();
}

class _MzShimmerState extends State<MzShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (calm(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween(
      begin: 0.45,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
    child: widget.child,
  );
}

/// 视频网格的骨架屏
class MzGridSkel extends StatelessWidget {
  final SliverGridDelegate delegate;
  final EdgeInsetsGeometry padding;
  final int count;
  const MzGridSkel({
    super.key,
    required this.delegate,
    this.padding = const EdgeInsets.fromLTRB(12, 4, 12, 0),
    this.count = 8,
  });

  @override
  Widget build(BuildContext context) => MzShimmer(
    child: GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      gridDelegate: delegate,
      itemCount: count,
      itemBuilder: (_, _) => const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 10,
            child: MzSkel(radius: Rd.m),
          ),
          SizedBox(height: 10),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 6),
            child: MzSkel(height: 12),
          ),
          SizedBox(height: 7),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 6),
            child: FractionallySizedBox(
              widthFactor: 0.6,
              child: MzSkel(height: 12),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 列表的骨架屏（左边封面 + 两行字）
class MzListSkel extends StatelessWidget {
  final int count;
  final double thumb;
  const MzListSkel({super.key, this.count = 6, this.thumb = 56});

  @override
  Widget build(BuildContext context) => MzShimmer(
    child: Column(
      children: [
        for (var i = 0; i < count; i++)
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.page, 8, Sp.page, 8),
            child: Row(
              children: [
                MzSkel(width: thumb, height: thumb, radius: Rd.m),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const MzSkel(height: 13),
                      const SizedBox(height: 8),
                      FractionallySizedBox(
                        widthFactor: i.isEven ? 0.55 : 0.4,
                        child: const MzSkel(height: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

/// 空页面 / 出错页：猫耳框里一个图标（猫粮模式换成贴纸）+ 一句话 + 一颗按钮
class MzEmpty extends StatelessWidget {
  final String title;
  final String? sub;
  final IconData icon;
  final String sticker;
  final Hue? hue;
  final String? action;
  final IconData? actionIcon;
  final VoidCallback? onAction;
  const MzEmpty({
    super.key,
    required this.title,
    this.sub,
    this.icon = Icons.pets_rounded,
    this.sticker = 'box',
    this.hue,
    this.action,
    this.actionIcon,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final h = hue ?? context.mz.find;
    return ListenableBuilder(
      listenable: CatFood.any,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StaggerIn(
              child: CatFood.on
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(Rd.xl),
                      child: CatSticker(sticker, size: 148),
                    )
                  : Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          shape: const EarsBorder(radius: 34, ear: 17),
                          color: h.soft,
                        ),
                        child: SizedBox(
                          width: 104,
                          height: 92,
                          child: Icon(icon, size: 44, color: h.base),
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 18),
            StaggerIn(
              index: 1,
              child: Text(
                CatFood.say(title),
                textAlign: TextAlign.center,
                style: Ty.card(context),
              ),
            ),
            if (sub != null && sub!.isNotEmpty) ...[
              const SizedBox(height: 6),
              StaggerIn(
                index: 2,
                child: Text(
                  sub!,
                  textAlign: TextAlign.center,
                  style: Ty.sub(context).copyWith(fontSize: 13.5, height: 1.6),
                ),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 18),
              StaggerIn(
                index: 3,
                child: MzButton(action!, icon: actionIcon, onTap: onAction),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------- 列表行 ----------------

/// 设置、菜单、抽屉用的一行：图标块 + 标题 + 说明 + 右边任意东西
class MzRow extends StatelessWidget {
  final IconData? icon;
  final Hue? hue;
  final Widget? leading;
  final String title;
  final String? sub;
  final Widget? trailing;
  final VoidCallback? onTap, onLongPress;
  final bool selected;
  const MzRow({
    super.key,
    this.icon,
    this.hue,
    this.leading,
    required this.title,
    this.sub,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    return Material(
      color: selected ? (hue ?? z.find).soft : Colors.transparent,
      borderRadius: BorderRadius.circular(Rd.m),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onSecondaryTap: onLongPress,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: 12),
              ] else if (icon != null) ...[
                MzIcon(icon!, hue: hue ?? z.find, size: 36),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title, style: Ty.row(context)),
                    if (sub != null && sub!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(sub!, style: Ty.sub(context)),
                      ),
                  ],
                ),
              ),
              if (trailing != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: trailing,
                )
              else if (onTap != null)
                Icon(Icons.chevron_right_rounded, size: 20, color: cs.outline),
            ],
          ),
        ),
      ),
    );
  }
}

/// 把几行装进一张卡，行与行之间一条细线
class MzGroup extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry margin;
  const MzGroup({
    super.key,
    required this.children,
    this.margin = const EdgeInsets.only(bottom: Sp.m),
  });

  @override
  Widget build(BuildContext context) => MzCard(
    margin: margin,
    padding: const EdgeInsets.all(4),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            Divider(
              height: 1,
              thickness: 1,
              indent: 60,
              endIndent: 12,
              color: context.mz.edge,
            ),
          children[i],
        ],
      ],
    ),
  );
}

// ---------------- 悬浮底栏 ----------------

/// 主页外壳给子页面用的东西：打开侧栏、临时藏起底栏
class MzShell extends InheritedWidget {
  /// 打开侧栏；宽屏侧栏常驻时是「收起 / 展开」
  final VoidCallback openMenu;
  const MzShell({super.key, required this.openMenu, required super.child});

  static MzShell? of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<MzShell>();

  /// 多选操作栏出来时 +1，收起时 -1：底栏让位
  static final hideDock = ValueNotifier<int>(0);

  @override
  bool updateShouldNotify(MzShell o) => false;
}

/// 悬浮底栏：选中项底下是一块长耳朵的糖果色滑块；右边一颗圆钮（搜索 / 粘贴链接）
class MzDock extends StatelessWidget {
  final int index;
  final List<NavItem> items;
  final ValueChanged<int> onTap;
  final IconData actionIcon;
  final String actionTip;
  final VoidCallback onAction;
  const MzDock({
    super.key,
    required this.index,
    required this.items,
    required this.onTap,
    required this.actionIcon,
    required this.actionTip,
    required this.onAction,
  });

  static const height = 62.0;

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final n = items.length;
    // 手机横过来高度很紧：收掉文字，只留图标
    final low = MediaQuery.sizeOf(context).height < 440;
    final height = low ? 48.0 : MzDock.height;
    final box = BoxDecoration(
      color: z.card,
      borderRadius: BorderRadius.circular(Rd.pill),
      border: Border.all(color: z.edge),
      boxShadow: z.floating,
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.25,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, 6, 14, low ? 4 : 10),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      height: height,
                      decoration: box,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: LayoutBuilder(
                        builder: (context, c) {
                          final w = c.maxWidth / n;
                          return Stack(
                            children: [
                              if (index >= 0)
                                AnimatedPositioned(
                                  duration: calm(context)
                                      ? Duration.zero
                                      : Mo.slow,
                                  curve: Mo.spring,
                                  left: w * index + (w - 46) / 2,
                                  top: low ? 10 : 9,
                                  width: 46,
                                  height: 28,
                                  child: DecoratedBox(
                                    decoration: ShapeDecoration(
                                      shape: const EarsBorder(
                                        radius: 13,
                                        ear: 5.5,
                                      ),
                                      gradient: z.candyDeep,
                                    ),
                                  ),
                                ),
                              Row(
                                children: [
                                  for (var i = 0; i < n; i++)
                                    Expanded(child: _item(context, i, low)),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Tooltip(
                    message: actionTip,
                    child: MzPress(
                      scale: 0.9,
                      onTap: onAction,
                      child: Container(
                        width: height,
                        height: height,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: z.candyDeep,
                          boxShadow: z.floating,
                        ),
                        child: Icon(actionIcon, size: 26, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, int i, bool low) {
    final cs = Theme.of(context).colorScheme;
    final it = items[i];
    final on = i == index;
    final ic = AnimatedSwitcher(
      duration: Mo.fast,
      child: Icon(
        on ? it.activeIcon : it.icon,
        key: ValueKey(on),
        size: 21,
        color: on ? Colors.white : cs.onSurfaceVariant,
      ),
    );
    return Semantics(
      button: true,
      selected: on,
      label: low ? it.label : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap(i);
        },
        child: Column(
          children: [
            SizedBox(height: low ? 10 : 9),
            SizedBox(
              height: 28,
              child: Center(
                child: it.badge > 0
                    ? Badge(
                        label: Text('${it.badge}'),
                        offset: const Offset(9, -5),
                        backgroundColor: on ? cs.onSurface : null,
                        textColor: on ? cs.surface : null,
                        child: ic,
                      )
                    : ic,
              ),
            ),
            if (!low) const SizedBox(height: 2),
            if (!low)
              Text(
                it.label,
                maxLines: 1,
                overflow: TextOverflow.clip,
                softWrap: false,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.3,
                  color: on ? cs.onSurface : cs.onSurfaceVariant,
                  fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
