// 喵载界面零件（v1.8 新前端）。ui.dart 已经 export 它，页面只要 import ui.dart。
//
// 一套东西只有一个来源：颜色从 context.mz 拿，间距 Sp，圆角 Rd，动画 Mo，字 Ty。
// 性能约定（小米 6 / 安卓 9 也要顺）：不用 BackdropFilter；圆角一律 RRect（老显卡裁得快）；
// 会一直动的只有「正在播放」的小柱子，离开屏幕（TickerMode）和系统关了动画时都会停。
//
// 橘猫的几条规矩（tabby.dart 里有画法）：
//   1. 斜 8 度：标题字（得意黑）、按钮、滑块、封面的切边、进度条的头，全是同一个角度。
//   2. 橘色只给「最重要的一下」，橘底上压夜墨色的字，不压白字。不用渐变。
//   3. 进度就是一只被拉长的猫；条纹只在真的有进展时往前走。
//
// 参考（只借思路，代码自己写）：
//   osu!（MIT）全局一个斜切角度；Breezy Weather（LGPL-3.0）超大数字；YTDLnis（GPL-3.0）封面当行、参数小标签；
//   PiliPlus（GPL-3.0）悬浮底栏；Namida（自有协议，没有抄代码）把封面预先糊成小图当光晕，不实时模糊；
//   Wonderous（MIT）衬线大标题 + 统一的动画时长表。
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'catfood.dart';
import 'plat.dart';
import 'sys_bars.dart';
import 'tabby.dart';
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
bool calm(BuildContext c) =>
    (MediaQuery.maybeDisableAnimationsOf(c) ?? false) ||
    // iPhone 的「减弱动态效果」走的是另一个开关
    (Plat.ios && (MediaQuery.maybeReduceMotionOf(c) ?? false));

/// 字：标题、数字、按钮用得意黑（暖纸 / 奶杏用衬线），其余用系统字体
abstract final class Ty {
  /// 标题字，任意字号。得意黑比衬线窄，同样的位置放大一号
  static TextStyle title(
    BuildContext c,
    double size, {
    Color? color,
    double? height,
  }) => titleStyle(
    c.tint.serifTitle ? size : size * 1.1,
    serif: c.tint.serifTitle,
    height: height ?? (c.tint.serifTitle ? 1.24 : 1.2),
    color: color ?? _on(c),
  );

  /// 主页问候、空页面这种一屏只有一句的大字
  static TextStyle hero(BuildContext c, {Color? color}) =>
      title(c, c.tint.serifTitle ? 34 : 38, height: 1.14, color: color);

  /// 页面标题
  static TextStyle page(BuildContext c, {Color? color}) =>
      title(c, c.tint.serifTitle ? 30 : 33, height: 1.16, color: color);

  /// 卡片里的大标题
  static TextStyle card(BuildContext c, {Color? color}) =>
      title(c, 21, color: color);

  /// 区块标题
  static TextStyle section(BuildContext c, {Color? color}) => c.tint.serifTitle
      ? TextStyle(
          fontSize: 17,
          height: 1.3,
          fontWeight: FontWeight.w700,
          color: color ?? _on(c),
        )
      : title(c, 18.5, height: 1.25, color: color);

  /// 按钮上的字
  static TextStyle button(BuildContext c, {Color? color, double size = 16}) =>
      c.tint.serifTitle
      ? TextStyle(
          fontSize: size - 1,
          fontWeight: FontWeight.w700,
          color: color ?? _on(c),
        )
      : title(c, size, height: 1.2, color: color);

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

  /// 数字（进度、统计、倒计时）。每秒都在跳的时间用 [clock]，不然会左右晃
  static TextStyle num(double size, {Color? color}) =>
      titleStyle(size * 1.12, serif: false, height: 1.05, color: color);

  /// 一直在跳的时间：等宽数字
  static TextStyle clock(double size, {Color? color}) => TextStyle(
    fontSize: size,
    height: 1.1,
    letterSpacing: -size * 0.02,
    fontWeight: FontWeight.w700,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  static Color _on(BuildContext c) => Theme.of(c).colorScheme.onSurface;
  static Color context0(BuildContext c) =>
      Theme.of(c).colorScheme.onSurfaceVariant;
}

/// 一种功能色：[base] 图标、进度；[soft] 浅底；[ink] 压在浅底上的字；
/// [vivid] 整块涂满的颜色，上面的字用 [on]
@immutable
class Hue {
  final Color base, soft, ink, vivid, on;
  const Hue(this.base, this.soft, this.ink, {Color? vivid, Color? on})
    : vivid = vivid ?? base,
      on = on ?? Colors.white;

  /// 涂满一整块（票卡、色块）。上面压 [on]
  LinearGradient get fill => LinearGradient(colors: [vivid, vivid]);

  /// 票卡、大色块上的条纹
  Color get stripe => Color.lerp(vivid, on, on == Colors.white ? 0.13 : 0.12)!;
}

/// 新前端用到的颜色，全部从当前风格算出来（暖纸、壁纸取色、Catppuccin、纯黑都有对应的一套）
@immutable
class MzColors {
  final bool dark;

  /// 卡片 / 凹进去的底 / 描边
  final Color card, sunk, edge;

  /// 毛色（最重要的一下：主按钮、选中项、进度）、压在上面的字、条纹、肚皮
  final Color fur, onFur, stripe, belly;

  /// 听歌（肉垫粉）/ 学习（靛）/ 下载（猫眼绿）/ 发现（橘）/ AI（夜）/ 数据（奶油）
  final Hue music, study, down, find, ai, data;

  /// 首页、我的、UP 这些「家里」的页头：就是毛色，换了风格跟着变
  Hue get home => Hue(find.base, find.soft, find.ink, vivid: fur, on: onFur);

  /// 卡片阴影 / 悬浮条阴影（深色下没有阴影，靠描边和更亮的底分层）
  final List<BoxShadow> raised, floating;

  const MzColors._({
    required this.dark,
    required this.card,
    required this.sunk,
    required this.edge,
    required this.fur,
    required this.onFur,
    required this.stripe,
    required this.belly,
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
    return _val = make(th);
  }

  static MzColors make(ThemeData th) {
    final cs = th.colorScheme;
    final dark = th.brightness == Brightness.dark;
    final t =
        th.extension<Tints>() ?? (dark ? Tints.warmDark : Tints.warmLight);
    final card = dark ? t.surfDark : t.cream;
    final fur = t.fur ?? t.deepA ?? t.indigo;
    final onFur = readable(fur);
    // 橘猫自己的六个颜色都有名有姓；换了别的风格时往那边的强调色靠一点，看着是一家的
    final own = t.fur != null;
    Hue hue(Color raw, Color vivid) {
      final k = t.deepB ?? t.indigo;
      final v = own ? vivid : Color.lerp(vivid, k, 0.16)!;
      final c = own ? raw : Color.lerp(raw, k, 0.14)!;
      return Hue(
        dark ? Color.lerp(c, Colors.white, 0.22)! : c,
        Color.lerp(card, c, dark ? 0.22 : 0.12)!,
        dark
            ? Color.lerp(c, Colors.white, 0.55)!
            : Color.lerp(c, Colors.black, 0.32)!,
        vivid: v,
        on: readable(v),
      );
    }

    final shade = Color.lerp(own ? kNight : t.indigo, Colors.black, 0.4)!;
    return MzColors._(
      dark: dark,
      card: card,
      sunk: dark
          ? Color.lerp(cs.surface, Colors.black, 0.22)!
          : Color.lerp(cs.surface, cs.onSurface, 0.045)!,
      edge: dark
          ? Color.lerp(card, Colors.white, 0.09)!
          : cs.outlineVariant.withValues(alpha: 0.75),
      fur: fur,
      onFur: onFur,
      stripe: t.stripe ?? Color.lerp(fur, Colors.black, 0.14)!,
      belly: t.belly ?? Color.lerp(fur, Colors.white, 0.78)!,
      music: hue(const Color(0xFFD93A6A), const Color(0xFFFF8FA8)),
      study: hue(const Color(0xFF4B57E0), const Color(0xFF4B57E0)),
      down: hue(const Color(0xFF3F8A0E), const Color(0xFF8BD450)),
      find: hue(const Color(0xFFD95F00), const Color(0xFFFF8A1F)),
      ai: hue(const Color(0xFF6A55C8), const Color(0xFF2B2D52)),
      data: hue(const Color(0xFF9A6A00), const Color(0xFFFFD98F)),
      raised: dark || own
          ? const []
          : [
              BoxShadow(
                color: shade.withValues(alpha: 0.06),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
      floating: [
        BoxShadow(
          color: dark ? const Color(0x80000000) : shade.withValues(alpha: 0.18),
          blurRadius: 22,
          offset: const Offset(0, 8),
        ),
      ],
    );
  }

  /// 压在 [c] 上看得清的字：夜墨或者白，挑对比大的
  static Color readable(Color c) {
    final l = c.computeLuminance();
    final w = 1.05 / (l + 0.05);
    final n = (l + 0.05) / (kNight.computeLuminance() + 0.05);
    return w >= n || w >= 4.5 ? Colors.white : kNight;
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

/// 整块涂满的大色块：右边伸进来几道虎斑。上面的字用 [Hue.on]
class MzBlock extends StatelessWidget {
  final Hue hue;
  final Widget child;
  final EdgeInsetsGeometry padding, margin;
  final double radius;
  final VoidCallback? onTap, onLongPress;

  /// 条纹伸进来多深（占宽度的比例）
  final double reach;
  final int count;
  const MzBlock({
    super.key,
    required this.hue,
    required this.child,
    this.padding = const EdgeInsets.all(Sp.l),
    this.margin = EdgeInsets.zero,
    this.radius = Rd.l,
    this.onTap,
    this.onLongPress,
    this.reach = 0.34,
    this.count = 4,
  });

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    final body = ClipRRect(
      borderRadius: r,
      child: ColoredBox(
        color: hue.vivid,
        child: CustomPaint(
          painter: TabbyPainter(
            hue.stripe,
            reach: reach,
            count: count,
            width: 17,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              onSecondaryTap: onLongPress,
              onLongPress: onLongPress,
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: margin,
      child: onTap == null ? body : MzPress(scale: 0.98, child: body),
    );
  }
}

/// 图标：一块斜的色块垫在右下，墨色图标压在上面，像套色印刷没对齐的那一下。
/// [solid] 是整块涂满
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
  Widget build(BuildContext context) {
    final dark = context.mz.dark;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _PatchPainter(
          solid ? hue.vivid : hue.vivid.withValues(alpha: dark ? 0.55 : 0.62),
          solid,
          size * 0.24,
        ),
        child: Icon(
          icon,
          size: size * (solid ? 0.54 : 0.6),
          color: solid ? hue.on : Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class _PatchPainter extends CustomPainter {
  final Color c;
  final bool full;
  final double radius;
  _PatchPainter(this.c, this.full, this.radius);
  @override
  void paint(Canvas canvas, Size s) {
    final r = full
        ? Offset.zero & s
        : Rect.fromLTRB(
            s.width * 0.26,
            s.height * 0.36,
            s.width * 0.98,
            s.height * 0.94,
          );
    canvas.drawPath(
      slantPath(r, full ? radius : radius * 0.7, k: full ? kSlant : 0.24),
      Paint()..color = c,
    );
  }

  @override
  bool shouldRepaint(_PatchPainter o) => o.c != c || o.full != full;
}

/// 暗色页头的条纹：白色的大数字会压在上面，所以把颜色压深，深到字看得清为止。
/// 只降亮度不掺灰，深了也还是橘、是绿
Color deepStripe(Color c, Color on) {
  final l = on.computeLuminance();
  var h = HSLColor.fromColor(c);
  // 粉和奶黄本来很浅，直接压深会变成大红和土黄，先收一点饱和度
  if (h.lightness > 0.7) h = h.withSaturation(h.saturation * 0.6);
  while (h.lightness > 0.1 &&
      (l + 0.05) / (h.toColor().computeLuminance() + 0.05) < 4.5) {
    h = h.withLightness((h.lightness - 0.02).clamp(0.0, 1.0));
  }
  return h.toColor();
}

/// 页头大色块的三个颜色。白天是整块毛色 + 夜墨字；晚上反过来，夜色的底上亮着橘色条纹
({Color bg, Color on, Color stripe}) headTone(BuildContext c, Hue h) =>
    c.mz.dark
    ? (
        bg: c.mz.card,
        on: Theme.of(c).colorScheme.onSurface,
        stripe: deepStripe(
          h.vivid == c.mz.ai.vivid ? h.base : h.vivid,
          Theme.of(c).colorScheme.onSurface,
        ),
      )
    : (bg: h.vivid, on: h.on, stripe: h.stripe);

/// 页头压着深色字还是浅色字，状态栏的图标就跟着用哪种
SystemUiOverlayStyle headBars(BuildContext context, Color on) => SysBars.style(
  darkTop: on.computeLuminance() > 0.5,
  darkBottom: context.mz.dark,
  nav: context.mz.card,
);

/// iPhone 的标签页往上滚时，状态栏那一条留一道页头的颜色，字不从时间和刘海底下穿过去。
/// 安卓、电脑上什么都不加
class TopStrip extends StatefulWidget {
  final Hue hue;
  final Widget child;
  const TopStrip({super.key, required this.hue, required this.child});

  @override
  State<TopStrip> createState() => _TopStripState();
}

class _TopStripState extends State<TopStrip> {
  bool _on = false;

  bool _scroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final v = n.metrics.pixels > 6;
    if (v == _on) return false;
    _on = v;
    // 有时是排版中途来的，等这一帧画完再改
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (!Plat.ios) return widget.child;
    final t = headTone(context, widget.hue);
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _scroll,
          child: widget.child,
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: MediaQuery.paddingOf(context).top,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: _on ? 1 : 0,
              duration: calm(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: headBars(context, t.on),
                child: ColoredBox(color: t.bg),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 页头：从屏幕顶上铺下来的一整块，右边伸进来几道虎斑，像猫的背。
/// 一页最多一个。[over] 是压在下沿上的东西（搜索条、第一张卡），一半在里一半在外
class MzHead extends StatelessWidget {
  final Hue hue;
  final Widget child;
  final Widget? over;

  /// 色块往下多铺多少，垫在 [over] 后面
  final double bite;
  final EdgeInsets padding;
  final double reach;
  const MzHead({
    super.key,
    required this.hue,
    required this.child,
    this.over,
    this.bite = 27,
    this.padding = EdgeInsets.zero,
    this.reach = 0.46,
  });

  @override
  Widget build(BuildContext context) {
    final t = headTone(context, hue);
    final top = MediaQuery.paddingOf(context).top;
    final still = calm(context);
    final back = RepaintBoundary(
      child: ColoredBox(
        color: t.bg,
        child: ClipRect(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: still ? 1 : 0, end: 1),
            duration: still ? Duration.zero : const Duration(milliseconds: 900),
            curve: Mo.out,
            builder: (_, v, _) => CustomPaint(
              painter: TabbyPainter(
                t.stripe,
                reach: reach,
                count: 5,
                width: 24,
                grow: v,
              ),
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          clipBehavior: Clip.none, // 色块要比字多铺一截，垫到 over 后面去
          children: [
            // iPhone 的列表能往下拽开一大截，上面多铺一块同样的颜色，不露缝
            if (Plat.ios)
              Positioned(
                left: 0,
                right: 0,
                top: -900,
                height: 901,
                child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: headBars(context, t.on),
                  child: ColoredBox(color: t.bg),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              bottom: over == null ? 0 : -bite,
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: headBars(context, t.on),
                child: back,
              ),
            ),
            Padding(
              padding: padding + EdgeInsets.only(top: top),
              child: IconTheme.merge(
                data: IconThemeData(color: t.on),
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: t.on),
                  child: child,
                ),
              ),
            ),
          ],
        ),
        ?over,
      ],
    );
  }
}

/// 页面右上角的淡虎斑：几道从右边伸进来的条纹，越来越细（一次画好，不模糊、不动）。
/// 放在 Stack 最底下。[a] 换颜色；[b] 是老参数，不用了
class MzAura extends StatelessWidget {
  final double height;
  final Color? a, b;
  const MzAura({super.key, this.height = 340, this.a, this.b});

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox(
          height: math.min(height, 170) + MediaQuery.paddingOf(context).top,
          width: double.infinity,
          child: LayoutBuilder(
            builder: (context, c) => Align(
              alignment: Alignment.topRight,
              child: CustomPaint(
                size: Size(math.min(c.maxWidth * 0.5, 300), c.maxHeight),
                painter: TabbyPainter(
                  (a ?? z.fur).withValues(alpha: z.dark ? 0.13 : 0.13),
                  width: 22,
                  reach: 0.92,
                  count: 5,
                ),
              ),
            ),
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
      decoration: BoxDecoration(color: context.mz.ai.vivid),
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

/// 主按钮：一整块毛色 + 夜墨字，斜 8 度。按下去条纹从左边扫过来。一屏最多一颗
class MzButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool wide;
  final double height;

  /// 换颜色（听歌、学习那几块地方用自己的颜色）
  final Hue? hue;
  const MzButton(
    this.label, {
    super.key,
    this.icon,
    this.onTap,
    this.wide = false,
    this.height = 50,
    this.hue,
  });

  @override
  State<MzButton> createState() => _MzButtonState();
}

class _MzButtonState extends State<MzButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 420),
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final on = widget.onTap != null;
    final bg = !on
        ? Theme.of(context).colorScheme.surfaceContainerHighest
        : widget.hue?.vivid ?? z.fur;
    final fg = !on
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : widget.hue?.on ?? z.onFur;
    final still = calm(context);
    return Listener(
      onPointerDown: on && !still ? (_) => _c.forward() : null,
      onPointerUp: on && !still ? (_) => _c.reverse() : null,
      onPointerCancel: on && !still ? (_) => _c.reverse() : null,
      child: MzPress(
        onTap: widget.onTap,
        child: CustomPaint(
          painter: _ButtonPainter(
            _c,
            bg,
            on ? widget.hue?.stripe ?? z.stripe : bg,
          ),
          child: Container(
            constraints: BoxConstraints(minHeight: widget.height),
            width: widget.wide ? double.infinity : null,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.icon != null) ...[
                  Icon(widget.icon, size: 21, color: fg),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: // 放不下就整体缩小，按钮上的字不能只剩半句
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      style: Ty.button(context, color: fg),
                    ),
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

class _ButtonPainter extends CustomPainter {
  final Animation<double> a;
  final Color bg, stripe;
  _ButtonPainter(this.a, this.bg, this.stripe) : super(repaint: a);
  @override
  void paint(Canvas canvas, Size s) {
    final r = Offset.zero & s;
    final path = slantPath(r, 13);
    canvas.drawPath(path, Paint()..color = bg);
    if (a.value <= 0 || stripe == bg) return;
    canvas.save();
    canvas.clipPath(path);
    // 扫到哪算哪，条纹自己不动
    canvas.clipRect(Rect.fromLTWH(0, 0, s.width * a.value, s.height));
    paintStripes(canvas, r, stripe, w: 9, gap: 15);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ButtonPainter o) => o.bg != bg || o.stripe != stripe;
}

/// 可点的小斜块（筛选、分类）。选中变实心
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
        shape: SlantBorder(
          radius: 10,
          side: BorderSide(color: on ? cs.onSurface : z.edge, width: 1.2),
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
                Text(label, style: Ty.button(context, color: fg, size: 14)),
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
        decoration: ShapeDecoration(
          color: z.sunk,
          shape: const SlantBorder(radius: 13),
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
                    decoration: ShapeDecoration(
                      color: z.dark ? cs.surfaceContainerHighest : z.card,
                      shape: const SlantBorder(radius: 10),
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
                                  style: Ty.button(
                                    context,
                                    size: 14.5,
                                    color: i == index
                                        ? cs.onSurface
                                        : cs.onSurfaceVariant,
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

/// 进度条：斜头、带条纹，条纹跟着进度往前走（进度不动它就不动）。
/// [value] 为 null = 不知道多久（来回扫，系统关动画时静止）。大块地方用 [LongCat]
class MzBar extends StatelessWidget {
  final double? value;
  final double height;

  /// 换颜色；老的渐变参数取最后一个颜色
  final Color? color;
  final Gradient? gradient;
  final Color? track;
  const MzBar(
    this.value, {
    super.key,
    this.height = 6,
    this.color,
    this.gradient,
    this.track,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final cs = Theme.of(context).colorScheme;
    final bg = track ?? cs.onSurface.withValues(alpha: 0.10);
    final fg = color ?? gradient?.colors.last ?? z.fur;
    if (value == null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: LinearProgressIndicator(
          minHeight: height,
          value: calm(context) ? 0.3 : null,
          color: fg,
          backgroundColor: bg,
        ),
      );
    }
    return Semantics(
      value: '${(value!.clamp(0, 1) * 100).round()}%',
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: value!.clamp(0.0, 1.0).toDouble()),
        duration: calm(context) ? Duration.zero : Mo.slow,
        curve: Mo.out,
        builder: (_, v, _) => CustomPaint(
          size: Size(double.infinity, height),
          painter: _BarPainter(
            v,
            fg,
            fg == z.fur ? z.stripe : Color.lerp(fg, Colors.black, 0.16)!,
            bg,
          ),
        ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  final double v;
  final Color fg, stripe, bg;
  _BarPainter(this.v, this.fg, this.stripe, this.bg);
  @override
  void paint(Canvas canvas, Size s) {
    final all = slantPath(Offset.zero & s, s.height * 0.4, k: 0.35);
    canvas.drawPath(all, Paint()..color = bg);
    if (v <= 0) return;
    final w = math.max(s.height * 1.4, s.width * v);
    final r = Rect.fromLTWH(0, 0, w, s.height);
    canvas.save();
    canvas.clipPath(slantPath(r, s.height * 0.4, k: 0.35));
    canvas.drawRect(r, Paint()..color = fg);
    paintStripes(
      canvas,
      r,
      stripe,
      w: s.height * 0.7,
      gap: s.height * 1.3,
      phase: w,
      k: 0.35,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BarPainter o) => o.v != v || o.fg != fg || o.bg != bg;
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
          colors ?? [z.fur, z.fur],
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

/// 小号加载动画：猫头上的三道杠，一道一道长出来。列表末尾、弹窗里用；整页加载用骨架屏
class MzLoading extends StatefulWidget {
  final double size;
  final Color? color;
  const MzLoading({super.key, this.size = 40, this.color});

  @override
  State<MzLoading> createState() => _MzLoadingState();
}

class _MzLoadingState extends State<MzLoading>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (calm(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? context.mz.fur;
    return Semantics(
      label: '加载中',
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, _) => CustomPaint(
            size: Size(widget.size, widget.size * 0.8),
            painter: MarkPainter(
              color,
              // 长出来 → 停一下 → 缩回去
              t: _c.value < 0.55
                  ? Mo.out.transform(_c.value / 0.55)
                  : _c.value < 0.75
                  ? 1
                  : 1 - (_c.value - 0.75) / 0.25,
            ),
          ),
        ),
      ),
    );
  }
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

/// 空页面 / 出错页：趴着睡觉的橘猫（猫粮模式换成贴纸）+ 一句话 + 一颗按钮。
/// [sad] 是出错了，猫眼睛变成叉
class MzEmpty extends StatelessWidget {
  final String title;
  final String? sub;
  final IconData icon;
  final String sticker;
  final Hue? hue;
  final String? action;
  final IconData? actionIcon;
  final VoidCallback? onAction;
  final bool sad;
  const MzEmpty({
    this.sad = false,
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
                  : SizedBox(
                      width: 190,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          LongCat(
                            0.62,
                            height: 104,
                            mood: sad ? CatMood.fail : CatMood.rest,
                            fish: false,
                          ),
                          // 它在惦记的东西
                          Positioned(
                            left: sad ? 44 : 14,
                            top: sad ? -14 : 0,
                            child: MzIcon(icon, hue: h, size: 34),
                          ),
                        ],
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
      shape: selected
          ? const SlantBorder(radius: Rd.m)
          : RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rd.m)),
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

/// 底栏：贴着底边的一整条，选中项底下是一块斜的毛色滑块；右边一颗夜色斜钮（搜索 / 粘贴链接）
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
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.25,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: z.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border(top: BorderSide(color: z.edge)),
          boxShadow: z.floating,
        ),
        child: SafeArea(
          top: false,
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 12, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: height,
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
                                    left: w * index + (w - 50) / 2,
                                    top: low ? 8 : 7,
                                    width: 50,
                                    height: 31,
                                    child: DecoratedBox(
                                      decoration: ShapeDecoration(
                                        shape: const SlantBorder(
                                          radius: 10,
                                          k: 0.24,
                                        ),
                                        color: z.fur,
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
                    const SizedBox(width: 8),
                    Tooltip(
                      message: actionTip,
                      child: MzPress(
                        scale: 0.9,
                        onTap: onAction,
                        child: Container(
                          width: 56,
                          height: low ? 36 : 44,
                          decoration: ShapeDecoration(
                            shape: const SlantBorder(radius: 13, k: 0.24),
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          child: Icon(
                            actionIcon,
                            size: 25,
                            color: Theme.of(context).colorScheme.surface,
                          ),
                        ),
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
        color: on ? context.mz.onFur : cs.onSurfaceVariant,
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
            SizedBox(height: low ? 8 : 7),
            SizedBox(
              height: 31,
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
                style: Ty.button(
                  context,
                  size: 12,
                  color: on ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
