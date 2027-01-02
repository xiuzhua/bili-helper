// 视觉组件库：风格参考秀猪给的两张「订阅记账」海报
// —— 暖赭石 / 石墨灰渐变头部、扇形叠放的票根卡片、大号数字、刻度尺、磨砂胶囊底栏
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoRouteTransitionMixin;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'adapt.dart';
import 'app_font.dart';
import 'kit.dart';
import 'tabby.dart';
import 'theme.dart';
import 'sys_bars.dart';
import 'plat.dart';
import 'desk_keys.dart';

export 'kit.dart';
export 'tabby.dart';
export 'theme.dart';

/// Claude 风配色：羊皮纸底、暖中性灰、陶土橘是唯一的强调色。
/// 色值取自公开整理的 Claude 设计规范（羊皮纸 #F5F4ED、陶土 #C96442、珊瑚 #D97757 等）。
/// 字段名保留原来的，页面代码不用跟着改；彩色的几个全部收成暖色系。
/// 暖纸风格的原始色值（只作参考；页面里请用 context.tint / colorScheme，换风格才会跟着变）
class Pal {
  static const terracotta = Color(0xFFC96442); // 陶土橘：唯一强调色
  static const coral = Color(0xFFD97757); // 珊瑚橘：深色模式强调 / 次级强调
  static const clay = Color(0xFF9A4632);
  static const peach = Color(0xFFF2DED3);
  static const cream = Color(0xFFFAF9F5); // 象牙白：卡片
  static const indigo = Color(0xFFC96442); // 原深靛蓝卡 → 陶土
  static const indigoLight = Color(0xFFD97757);
  static const graphite = Color(0xFF3D3D3A);
  static const slate = Color(0xFF5E5D59); // 橄榄灰
  static const plum = Color(0xFF8A5A44); // 暖棕
  static const lavender = Color(0xFFE8E6DC); // 暖沙
  static const mint = Color(0xFFE4E4D3);
  static const lemon = Color(0xFFF0E8D2);
  static const sky = Color(0xFFE7E4DC);
  static const rose = Color(0xFFF1DDD3);
  static const needle = Color(0xFFC96442);
  static const bgLight = Color(0xFFF5F4ED); // 羊皮纸
  static const bgDark = Color(0xFF262624); // Claude 手机端深色底
  static const sideLight = Color(0xFFEFEDE4); // 侧栏比正文底色深一点
  static const sideDark = Color(0xFF1F1E1D);
  static const ink = Color(0xFF141413); // 正文近黑
  static const olive = Color(0xFF5E5D59);
  static const stone = Color(0xFF87867F);
  static const silver = Color(0xFFB0AEA5);
  static const borderLight = Color(0xFFE8E6DC);
  static const borderDark = Color(0xFF3D3D3A);
  static const surfDark = Color(0xFF30302E);
}

/// 标题 / 大数字 / 视频标题用的衬线体：西文 Noto Serif + 中文思源宋体常用字子集（都是 SIL OFL 开源字体）
const serif = 'BiliSerif';
const serifFallback = ['BiliSerifCJK'];

/// iPhone 上字体里没有的字用苹方简体补。不指名的话，可能拿日文字形来画「直、骨、门」，
/// 中等粗细的字也容易不匀
const iosFont = ['PingFang SC'];

/// v1.2.0：用户自选了字体就整个 App 都用它，缺的字再找默认字体
String get titleFont => AppFont.family.isEmpty ? serif : AppFont.family;
List<String> get titleFallback => [
  if (AppFont.family.isNotEmpty) serif,
  ...serifFallback,
  if (Plat.ios) ...iosFont,
];

/// 得意黑（Smiley Sans，atelierAnchor，SIL OFL 1.1）：斜 8 度的窄黑体，常用汉字都有
const smiley = 'SmileySans';

/// 标题字：[serif] 用衬线（暖纸、奶杏），不然用得意黑；用户自选了字体就都听他的
TextStyle titleStyle(
  double size, {
  required bool serif,
  Color? color,
  double height = 1.2,
}) => serif || AppFont.family.isNotEmpty
    ? serifStyle(size, color: color, height: height)
    : TextStyle(
        fontFamily: smiley,
        fontFamilyFallback: Plat.desktop
            ? const ['Microsoft YaHei UI', 'Microsoft YaHei']
            : Plat.ios
            ? iosFont
            : null,
        fontSize: size,
        fontWeight: FontWeight.w400, // 只有一个字重，要粗体会被硬加粗发糊
        letterSpacing: size >= 28 ? 0 : 0.2,
        height: height,
        color: color,
      );

TextStyle serifStyle(double size, {Color? color, double height = 1.25}) =>
    TextStyle(
      fontFamily: titleFont,
      fontFamilyFallback: titleFallback,
      fontSize: size,
      fontWeight: FontWeight.w400, // 字体只有 Regular，别要粗体，否则会被硬加粗发糊
      height: height,
      color: color,
    );

/// 全局主题。默认是 Claude 手机端那套暖纸风格——平、暖、留白多、几乎没有阴影；
/// 其他风格（壁纸取色 / 自选色 / Catppuccin / 纯黑）只换颜色，形状、字体、转场都一样。
ThemeData appTheme(
  Brightness b, {
  ThemePrefs prefs = const ThemePrefs(),
  Color? wallpaper,
}) {
  final l = lookOf(prefs, b, wallpaper: wallpaper);
  final bg = l.bg;
  final card = l.card;
  final line = l.line;
  final text = l.text;
  final sub = l.sub;
  final accent = l.accent;
  final scheme = l.scheme;
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: bg,
    splashFactory: InkRipple.splashFactory,
    splashColor: text.withValues(alpha: 0.06),
    highlightColor: text.withValues(alpha: 0.04),
    dividerColor: line,
    extensions: [l.tints],
    fontFamily: AppFont.family.isEmpty ? null : AppFont.family,
    // 电脑上不指定中文字体，系统会一个字一个字地挑，粗细和字形混着来
    fontFamilyFallback: AppFont.family.isNotEmpty
        ? titleFallback
        : Plat.desktop
        ? const ['Microsoft YaHei UI', 'Microsoft YaHei']
        : Plat.ios
        ? iosFont
        : null,
  );
  final serifed = l.tints.serifTitle;
  final z = MzColors.make(base);
  TextStyle ts(double size, {Color? color}) => titleStyle(
    serifed ? size : size * 1.1,
    serif: serifed,
    color: color ?? text,
  );
  TextStyle? sf(TextStyle? s) => s?.merge(
    titleStyle(s.fontSize ?? 20, serif: serifed, height: s.height ?? 1.2),
  );
  final tt = base.textTheme;
  // 按钮、标签的字：带上字体名，换了自选字体才会一起变
  TextStyle lab(double size, FontWeight w) =>
      tt.labelLarge!.copyWith(fontSize: size, fontWeight: w, letterSpacing: 0);
  // 按钮上的字：和标题同一种字
  TextStyle btn(double size) => serifed
      ? lab(size, FontWeight.w700)
      : tt.labelLarge!.merge(titleStyle(size * 1.14, serif: false));
  const slant = SlantBorder(radius: 12);
  return base.copyWith(
    textTheme: tt.copyWith(
      displayLarge: sf(tt.displayLarge),
      displayMedium: sf(tt.displayMedium),
      displaySmall: sf(tt.displaySmall),
      headlineLarge: sf(tt.headlineLarge),
      headlineMedium: sf(tt.headlineMedium),
      headlineSmall: sf(tt.headlineSmall),
      titleLarge: sf(tt.titleLarge),
    ),
    cardTheme: base.cardTheme.copyWith(
      elevation: 0,
      color: card,
      surfaceTintColor: Colors.transparent,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Rd.l),
        side: BorderSide(color: line),
      ),
    ),
    appBarTheme: AppBarThemeData(
      centerTitle: false,
      titleSpacing: 20,
      elevation: 0,
      backgroundColor: bg,
      foregroundColor: text,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: ts(23),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: l.side,
      surfaceTintColor: Colors.transparent,
      width: 304,
      shape: const RoundedRectangleBorder(),
      endShape: const RoundedRectangleBorder(),
      scrimColor: Colors.black.withValues(alpha: 0.32),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: sub,
      subtitleTextStyle: tt.bodyMedium!.copyWith(
        fontSize: 12.5,
        height: 1.4,
        color: sub,
      ),
    ),
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
    popupMenuTheme: PopupMenuThemeData(
      color: card,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Rd.m),
        side: BorderSide(color: line),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: Colors.transparent,
      indicator: SlantUnderline(z.fur),
      indicatorColor: z.fur,
      indicatorSize: TabBarIndicatorSize.label,
      labelColor: text,
      unselectedLabelColor: sub,
      labelStyle: btn(15.5),
      unselectedLabelStyle: btn(15.5),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: z.fur,
      inactiveTrackColor: text.withValues(alpha: 0.12),
      secondaryActiveTrackColor: z.fur.withValues(alpha: 0.35),
      thumbColor: z.fur,
      overlayColor: z.fur.withValues(alpha: 0.16),
      thumbShape: CatThumb(stripe: z.stripe),
      valueIndicatorColor: text,
      valueIndicatorTextStyle: lab(13, FontWeight.w600).copyWith(color: bg),
    ),
    badgeTheme: BadgeThemeData(
      backgroundColor: l.tints.plum,
      textColor: Colors.white,
      textStyle: lab(11, FontWeight.w700),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: card,
      hintStyle: TextStyle(color: l.hint),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Rd.m),
        borderSide: BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Rd.m),
        borderSide: BorderSide(color: line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Rd.m),
        borderSide: BorderSide(color: l.focus, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: z.fur,
        foregroundColor: z.onFur,
        shape: slant,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
        textStyle: btn(15),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: text,
        backgroundColor: card,
        side: BorderSide(color: line, width: 1.5),
        shape: slant,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        textStyle: btn(15),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: accent,
        shape: slant,
        textStyle: btn(14.5),
      ),
    ),
    floatingActionButtonTheme: base.floatingActionButtonTheme.copyWith(
      backgroundColor: z.fur,
      foregroundColor: z.onFur,
      elevation: 3,
      focusElevation: 4,
      hoverElevation: 5,
      highlightElevation: 1,
      shape: const SlantBorder(radius: 16),
      extendedTextStyle: btn(16),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: const SlantBorder(radius: 10),
      side: WidgetStateBorderSide.resolveWith(
        (s) =>
            BorderSide(color: s.contains(WidgetState.selected) ? text : line),
      ),
      backgroundColor: card,
      selectedColor: text,
      secondarySelectedColor: text,
      showCheckmark: false,
      checkmarkColor: bg,
      labelStyle: lab(13, FontWeight.w500).copyWith(
        color: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.selected) ? bg : text,
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? z.fur : null,
      ),
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? z.onFur : null,
      ),
      // 打开的时候，滑块上是一只爪印
      thumbIcon: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? Icon(Icons.pets_rounded, size: 14, color: z.fur)
            : null,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? z.fur : null,
      ),
      checkColor: WidgetStatePropertyAll(z.onFur),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? z.fur : null,
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: l.snackBg,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: tt.bodySmall!.copyWith(color: l.snackFg),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: ts(22),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rd.xl)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Rd.xl)),
      ),
      dragHandleColor: l.focus,
      dragHandleSize: const Size(36, 4),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: l.snackBg,
      contentTextStyle: tt.bodyMedium!.copyWith(color: l.snackFg),
      actionTextColor: l.dark
          ? l.tints.indigo
          : (l.tints.candyA ?? l.tints.indigoLight),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rd.m)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: z.fur,
      linearTrackColor: text.withValues(alpha: 0.10),
    ),
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final p in TargetPlatform.values)
          // iPhone 没有返回键，要能从左边往右划回去
          p: Plat.ios
              ? const SmoothPageTransitionsBuilder(swipeBack: true)
              : const SmoothPageTransitionsBuilder(),
      },
    ),
  );
}

/// 状态栏图标跟着明暗走（底色是浅色的羊皮纸，不能再一律白字）
SystemUiOverlayStyle overlayOf(BuildContext c, {bool? darkTop}) =>
    SysBars.style(
      darkTop: darkTop ?? isDark(c),
      darkBottom: isDark(c),
      nav: Theme.of(c).scaffoldBackgroundColor,
    );

// ---------------- 动画 ----------------

double _easeOf(Animation<double> a) {
  final t = a.value;
  if (t <= 0) return 0;
  if (t >= 1) return 1;
  // 进场用 easeOutCubic；返回时反过来用 easeInCubic，手一松页面就「嗖」地收回去
  return a.status == AnimationStatus.reverse
      ? Curves.easeInCubic.transform(t)
      : Curves.easeOutCubic.transform(t);
}

/// 翻页转场：一道斜的毛色条纹从右往左扫过去，扫到哪新页面就露到哪；
/// 旧页面往左让一点、暗一点。返回时整个倒着放。
class SmoothPageTransitionsBuilder extends PageTransitionsBuilder {
  const SmoothPageTransitionsBuilder({this.swipeBack = false});

  /// iPhone：按住屏幕左边往右划，页面跟着手指走，松手就返回
  final bool swipeBack;

  // 老机器（小米6）优化：整页不做透明度、不缩放；裁剪用不带抗锯齿的多边形（边被条纹盖着，
  // 看不出毛边），不开离屏层；页面内容包 RepaintBoundary，动画期间只挪位置不重绘内容
  @override
  Duration get transitionDuration => const Duration(milliseconds: 360);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 280);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (swipeBack) {
      // 只借系统那一套「左边缘往右划」的手势：能不能划、松手该回去还是该退出，都由它管。
      // 动画给的是定住的，页面怎么动还是下面自己画
      child = CupertinoRouteTransitionMixin.buildPageTransitions<T>(
        route,
        context,
        kAlwaysCompleteAnimation,
        kAlwaysDismissedAnimation,
        child,
      );
    }
    if (calm(context)) return FadeTransition(opacity: animation, child: child);
    final z = context.mz;
    return AnimatedBuilder(
      animation: Listenable.merge([animation, secondaryAnimation]),
      child: RepaintBoundary(child: child),
      // 注意：每一帧的组件结构必须一样，不然页面状态会被重建
      builder: (context, child) {
        // 手指划着返回：整页跟着手指平移，左边镶一条毛色的边，不放条纹
        final drag =
            swipeBack && (route.navigator?.userGestureInProgress ?? false);
        final e = drag ? 1.0 : _easeOf(animation);
        final s = drag
            ? secondaryAnimation.value
            : _easeOf(secondaryAnimation);
        final away = drag
            ? MediaQuery.sizeOf(context).width * (1 - animation.value)
            : 0.0;
        // 条纹扫到左边之前内容就得站稳，不然左边会露一条旧页面
        final k = (1 - e / 0.7).clamp(0.0, 1.0);
        return CustomPaint(
          foregroundPainter: e > 0 && e < 1
              ? SlashSweep(e, z.fur, z.stripe, z.ai.vivid)
              : null,
          child: ClipPath(
            clipper: SlashClip(e),
            clipBehavior: e < 1 ? Clip.hardEdge : Clip.none,
            child: Transform.translate(
              offset: Offset(away + 44 * k * k - 30 * s, 0),
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.22 * s),
                  border: away > 0
                      ? Border(left: BorderSide(color: z.fur, width: 4))
                      : null,
                ),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 等当前页面的进场动画播完再执行（转场期间不发请求、不塞列表，老机器不掉帧）
void afterRouteIn(BuildContext context, VoidCallback fn) {
  // initState 里不能查 ModalRoute，挪到第一帧之后
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    final a = ModalRoute.of(context)?.animation;
    if (a == null || a.isCompleted) {
      fn();
      return;
    }
    void l(AnimationStatus s) {
      if (s.isCompleted || s.isDismissed) {
        a.removeStatusListener(l);
        if (s.isCompleted && context.mounted) fn();
      }
    }

    a.addStatusListener(l);
  });
}

// ---------------- 水波纹（全局点击反馈） ----------------

/// 点击时像水面：先鼓起一团浅色水光，松手后荡开 3 圈带轻微抖动的波纹。
/// 只画几个圆，不开离屏层，老机器也不卡。
class WaterRipple extends InteractiveInkFeature {
  static const InteractiveInkFeatureFactory splashFactory =
      _WaterRippleFactory();

  WaterRipple({
    required MaterialInkController controller,
    required super.referenceBox,
    required Offset position,
    required Color color,
    required TextDirection textDirection,
    bool containedInkWell = false,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    super.customBorder,
    double? radius,
    super.onRemoved,
  }) : _pos = position,
       _br = borderRadius ?? BorderRadius.zero,
       _td = textDirection,
       _clip =
           rectCallback ??
           (containedInkWell ? (() => Offset.zero & referenceBox.size) : null),
       _target =
           radius ?? _maxR(rectCallback?.call().size ?? referenceBox.size),
       super(controller: controller, color: color) {
    _hold =
        AnimationController(
            duration: const Duration(milliseconds: 260),
            vsync: controller.vsync,
          )
          ..addListener(controller.markNeedsPaint)
          ..forward();
    _wave =
        AnimationController(
            duration: const Duration(milliseconds: 820),
            vsync: controller.vsync,
          )
          ..addListener(controller.markNeedsPaint)
          ..addStatusListener((s) {
            if (s.isCompleted) dispose();
          });
    controller.addInkFeature(this);
  }

  static double _maxR(Size s) => s.longestSide.clamp(24.0, 420.0) * 0.75;

  final Offset _pos;
  final BorderRadius _br;
  final TextDirection _td;
  final RectCallback? _clip;
  final double _target;
  late final AnimationController _hold;
  late final AnimationController _wave;
  bool _gone = false;

  @override
  void confirm() {
    _hold.forward();
    _wave.forward();
  }

  @override
  void cancel() {
    _wave.duration = const Duration(milliseconds: 380);
    _wave.forward();
  }

  @override
  void dispose() {
    if (_gone) return;
    _gone = true;
    _hold.dispose();
    _wave.dispose();
    super.dispose();
  }

  @override
  void paintFeature(Canvas canvas, Matrix4 transform) {
    final h = _hold.value, t = _wave.value;
    final a = color.a;
    final rect = _clip?.call();
    final center = Offset.lerp(
      _pos,
      rect?.center ?? referenceBox.size.center(Offset.zero),
      Curves.easeOut.transform(t) * 0.35,
    )!;
    void circle(double r, Paint p) => paintInkCircle(
      canvas: canvas,
      transform: transform,
      paint: p,
      center: center,
      radius: r,
      textDirection: _td,
      customBorder: customBorder,
      borderRadius: _br,
      clipCallback: _clip,
    );
    // 一团水光：按住时鼓起，松手后慢慢化开
    final fillA = a * 0.55 * h * (1 - t);
    if (fillA > 0.004) {
      final r = _target * (0.30 + 0.45 * Curves.easeOut.transform(h) + 0.4 * t);
      circle(r, Paint()..color = color.withValues(alpha: fillA));
    }
    // 三圈波纹，依次荡开，半径带一点正弦抖动
    for (var i = 0; i < 3; i++) {
      final ti = ((t - i * 0.16) / 0.68).clamp(0.0, 1.0);
      if (ti <= 0 || ti >= 1) continue;
      final r =
          _target * (0.18 + 1.0 * Curves.easeOutCubic.transform(ti)) +
          math.sin(ti * math.pi * 4 + i) * 1.6 * (1 - ti);
      circle(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4 * (1 - ti) + 0.6
          ..color = color.withValues(
            alpha: (a * 1.6 * (1 - ti)).clamp(0.0, 1.0),
          ),
      );
    }
  }
}

class _WaterRippleFactory extends InteractiveInkFeatureFactory {
  const _WaterRippleFactory();

  @override
  InteractiveInkFeature create({
    required MaterialInkController controller,
    required RenderBox referenceBox,
    required Offset position,
    required Color color,
    required TextDirection textDirection,
    bool containedInkWell = false,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    ShapeBorder? customBorder,
    double? radius,
    VoidCallback? onRemoved,
  }) => WaterRipple(
    controller: controller,
    referenceBox: referenceBox,
    position: position,
    color: color,
    textDirection: textDirection,
    containedInkWell: containedInkWell,
    rectCallback: rectCallback,
    borderRadius: borderRadius,
    customBorder: customBorder,
    radius: radius,
    onRemoved: onRemoved,
  );
}

/// 按下时像果冻一样压扁一点，松手弹回（只改变换矩阵，很便宜）
class Jelly extends StatefulWidget {
  final Widget child;
  final double depth;
  const Jelly({super.key, required this.child, this.depth = 0.08});

  @override
  State<Jelly> createState() => _JellyState();
}

class _JellyState extends State<Jelly> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
    reverseDuration: const Duration(milliseconds: 520),
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _c.forward(),
    onPointerUp: (_) => _c.reverse(),
    onPointerCancel: (_) => _c.reverse(),
    child: AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final v = _c.status == AnimationStatus.reverse
            ? Curves.elasticIn.transform(_c.value)
            : Curves.easeOut.transform(_c.value);
        final d = widget.depth * v;
        // 横向略宽、纵向略扁 = 水滴被按住的样子
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.diagonal3Values(1 - d * 0.6, 1 - d, 1),
          child: child,
        );
      },
    ),
  );
}

/// 水感玻璃底：斜向高光渐变 + 上亮下暗的描边 + 顶部一道弧形反光（不用 BackdropFilter）
BoxDecoration waterGlass({
  required bool onDark,
  required Color tint,
  BorderRadius? radius,
  BoxShape shape = BoxShape.rectangle,
}) {
  final base = onDark ? Colors.white : tint;
  return BoxDecoration(
    shape: shape,
    borderRadius: shape == BoxShape.circle ? null : radius,
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        base.withValues(alpha: onDark ? 0.34 : 0.20),
        base.withValues(alpha: onDark ? 0.10 : 0.06),
        base.withValues(alpha: onDark ? 0.20 : 0.12),
      ],
      stops: const [0, 0.55, 1],
    ),
    border: Border.all(
      color: (onDark ? Colors.white : tint).withValues(
        alpha: onDark ? 0.45 : 0.28,
      ),
    ),
  );
}

/// 顶部那道水面反光
class WaterSheen extends StatelessWidget {
  final double radius;
  const WaterSheen({super.key, this.radius = 999});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Align(
      alignment: Alignment.topCenter,
      child: FractionallySizedBox(
        widthFactor: 0.72,
        heightFactor: 0.42,
        child: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: 0.42),
                  Colors.white.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 列表 / 卡片错位入场：按 index 依次淡入 + 上浮
class StaggerIn extends StatefulWidget {
  final Widget child;
  final int index;
  final double dy;
  const StaggerIn({
    super.key,
    required this.child,
    this.index = 0,
    this.dy = 0.18,
  });

  @override
  State<StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends State<StaggerIn>
    with SingleTickerProviderStateMixin {
  static const _base = 420;
  static const _step = 70;
  late final int _i = widget.index.clamp(0, 10);
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _base + _step * _i),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isAnimating || _c.value > 0) return;
    calm(context) ? _c.value = 1 : _c.forward();
  }

  late final Animation<double> _a = _c.drive(
    CurveTween(
      curve: Interval(
        _step * _i / (_base + _step * _i),
        1,
        curve: Curves.easeOutCubic,
      ),
    ),
  );
  late final Animation<Offset> _slide = _a.drive(
    Tween(begin: Offset(0, widget.dy), end: Offset.zero),
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _a,
    child: SlideTransition(position: _slide, child: widget.child),
  );
}

/// 会滚动的大号数字：第一次从 0 数上来，之后变化时从旧值滚到新值
class RollingNum extends StatelessWidget {
  final num value;
  final int decimals;
  final String? prefix;
  final String? suffix;
  final double size;
  final Color? color;
  final Duration duration;
  const RollingNum(
    this.value, {
    super.key,
    this.decimals = 0,
    this.prefix,
    this.suffix,
    this.size = 34,
    this.color,
    this.duration = const Duration(milliseconds: 1100),
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: calm(context) ? Duration.zero : duration,
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => BigNum(
        v,
        decimals: decimals,
        prefix: prefix,
        suffix: suffix,
        size: size,
        color: color,
      ),
    );
  }
}

/// 底栏切页时，新页面轻轻放大淡入（IndexedStack 本身没有动画，页面状态照样保留）
class TabReveal extends StatefulWidget {
  final bool active;
  final Widget child;
  const TabReveal({super.key, required this.active, required this.child});

  @override
  State<TabReveal> createState() => _TabRevealState();
}

class _TabRevealState extends State<TabReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    value: 1,
  );

  @override
  void didUpdateWidget(TabReveal old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active && !calm(context)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    child: widget.child,
    builder: (context, child) {
      final t = Curves.easeOutCubic.transform(_c.value);
      return Opacity(
        opacity: (0.2 + 0.8 * t).clamp(0.0, 1.0),
        child: Transform.scale(scale: 0.965 + 0.035 * t, child: child),
      );
    },
  );
}

/// 一排小圆点：当前页拉长成胶囊
class PageDots extends StatelessWidget {
  final int count;
  final int index;
  final Color? color;
  const PageDots({
    super.key,
    required this.count,
    required this.index,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.onSurface;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutBack,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == index ? 20 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: c.withValues(alpha: i == index ? 0.9 : 0.28),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
      ],
    );
  }
}

/// 可左右拖动的扇形票卡：当前卡正中，两边的卡绕底部一个支点转开、缩小、变淡；
/// 背后还有一叠彩色卡，随手指轻轻摆动。首次出现时扇面「啪」地弹开。
class FanCarousel extends StatefulWidget {
  final List<Widget> cards;
  final double cardWidth;
  final double cardHeight;
  final ValueChanged<int>? onPage;

  /// 横票：一张快占满一行，两边露一条边，拖的时候绕着底下转一点点；背后不垫彩色卡
  final bool flat;
  const FanCarousel({
    super.key,
    this.flat = false,
    required this.cards,
    this.cardWidth = 220,
    this.cardHeight = 236,
    this.onPage,
  });

  @override
  State<FanCarousel> createState() => _FanCarouselState();
}

class _FanCarouselState extends State<FanCarousel>
    with SingleTickerProviderStateMixin {
  PageController? _pc;
  double _vf = 0;
  int _page = 0;
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..forward();

  @override
  void dispose() {
    _intro.dispose();
    _pc?.dispose();
    super.dispose();
  }

  PageController _ctl(double vf) {
    final old = _pc;
    if (old != null && (vf - _vf).abs() < 0.005) return old;
    _vf = vf;
    _pc = PageController(viewportFraction: vf, initialPage: _page);
    // 旧控制器这一帧还挂在 PageView 上，下一帧再释放
    if (old != null)
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    return _pc!;
  }

  double _pos(PageController pc) {
    if (pc.hasClients &&
        pc.positions.length == 1 &&
        pc.position.haveDimensions) {
      return pc.page ?? _page.toDouble();
    }
    return _page.toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final dark = isDark(context);
    final w = widget.cardWidth, h = widget.cardHeight;
    final t = context.tint;
    final z = context.mz;
    final back = dark
        ? [
            (-0.20, z.music.soft),
            (0.20, z.study.soft),
            (-0.10, z.down.soft),
            (0.10, z.ai.soft),
          ]
        : [(-0.20, t.rose), (0.20, t.sky), (-0.10, t.mint), (0.10, t.lavender)];
    return LayoutBuilder(
      builder: (context, c) {
        final flat = widget.flat;
        final gap = flat ? 12 : 22;
        final pc = _ctl((w + gap) / c.maxWidth.clamp(w + gap, 4000.0));
        return SizedBox(
          width: double.infinity, // 撑满整行，PageView 才能左右拖得开
          height: h + (flat ? 10 : 40),
          child: AnimatedBuilder(
            animation: Listenable.merge([pc, _intro]),
            builder: (context, _) {
              final p = _pos(pc);
              final sway = p - p.round(); // -0.5 ~ 0.5，拖到一半时摆得最开
              final pop = Curves.elasticOut.transform(_intro.value);
              final rise = Curves.easeOutCubic.transform(_intro.value);
              return Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.topCenter,
                children: [
                  if (!flat)
                    for (final (a, col) in back)
                      Transform.translate(
                        offset: Offset(0, 30 * (1 - rise)),
                        child: Transform.rotate(
                          angle: a * pop - sway * 0.35,
                          alignment: const Alignment(0, 1.8),
                          child: Container(
                            width: w * 0.94,
                            height: h * 0.96,
                            decoration: BoxDecoration(
                              color: col,
                              borderRadius: BorderRadius.circular(26),
                              border: Border.all(
                                color: Colors.white.withValues(
                                  alpha: dark ? 0.08 : 0.85,
                                ),
                                width: 1.5,
                              ),
                              boxShadow: dark
                                  ? null
                                  : const [
                                      BoxShadow(
                                        color: Color(0x1A000000),
                                        blurRadius: 10,
                                        offset: Offset(0, 4),
                                      ),
                                    ],
                            ),
                          ),
                        ),
                      ),
                  Positioned.fill(
                    child: HDrag(
                      child: PageView.builder(
                        // 横过来以后卡片占的宽度变了，要换控制器。整个换新的，
                        // 不然旧的在排版中途喊一声「位置变了」，会报错
                        key: ObjectKey(pc),
                        controller: pc,
                        clipBehavior: Clip.none,
                        physics: const BouncingScrollPhysics(),
                        itemCount: widget.cards.length,
                        onPageChanged: (i) {
                          setState(() => _page = i);
                          HapticFeedback.selectionClick();
                          widget.onPage?.call(i);
                        },
                        itemBuilder: (context, i) {
                          final d = p - i; // >0：这张在当前卡左边
                          final ad = d.abs().clamp(0.0, 1.6);
                          final cur = i == _page;
                          Widget card = SizedBox(
                            width: w,
                            height: h,
                            child: widget.cards[i],
                          );
                          if (!cur) {
                            card = GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => pc.animateToPage(
                                i,
                                duration: const Duration(milliseconds: 520),
                                curve: Curves.easeOutCubic,
                              ),
                              child: AbsorbPointer(child: card),
                            );
                          }
                          return Align(
                            alignment: Alignment.topCenter,
                            child: Transform.translate(
                              // 两边的票往中间收，露出一条彩色边，看得出还能左右翻
                              offset: Offset(
                                flat ? 0 : d.clamp(-1.6, 1.6) * 74,
                                ad * (flat ? 5 : 20) + 40 * (1 - rise),
                              ),
                              child: Transform.rotate(
                                angle: -d * (flat ? 0.035 : 0.16),
                                alignment: const Alignment(0, 2.4),
                                child: Transform.scale(
                                  scale:
                                      (1 - (flat ? 0.05 : 0.13) * ad) *
                                      (0.86 + 0.14 * rise),
                                  child: Opacity(
                                    opacity: rise.clamp(
                                      0.0,
                                      1.0,
                                    ), // 停下来就是 1，不多开离屏层
                                    child: card,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

bool isDark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

Color glassFill(BuildContext c, [double a = 0.78]) =>
    isDark(c) ? c.tint.surfDark : c.tint.cream;

Color glassEdge(BuildContext c) => c.mz.edge;

Color ticketFill(BuildContext c) => isDark(c) ? c.tint.surfDark : c.tint.cream;

List<BoxShadow> softShadow(BuildContext c) => c.mz.raised;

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

/// Claude 风：页面底色是平的羊皮纸，不再画彩色渐变头部（color 参数保留兼容）
class Backdrop extends StatelessWidget {
  final Color color;
  final Widget child;
  final double height;
  const Backdrop({
    super.key,
    required this.color,
    required this.child,
    this.height = 320,
  });

  @override
  Widget build(BuildContext context) => child;
}

/// 页面大标题。在主页外壳里（有 [MzShell]）自动多一排：左边菜单、右边按钮，标题独占一行，不会被按钮挤掉
class BigHeader extends StatelessWidget {
  final String title;
  final String? sub;
  final List<Widget> actions;

  /// 外面的列表已经有左右边距时给 true，标题才会和卡片左边对齐
  final bool flush;
  const BigHeader({
    super.key,
    required this.title,
    this.sub,
    this.actions = const [],
    this.flush = false,
  });

  @override
  Widget build(BuildContext context) {
    final shell = MzShell.of(context);
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Ty.page(context),
        ),
        if (sub != null && sub!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              sub!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Ty.sub(context).copyWith(fontSize: 13),
            ),
          ),
      ],
    );
    if (shell == null) {
      return Padding(
        padding: flush
            ? const EdgeInsets.fromLTRB(4, 10, 0, 10)
            : const EdgeInsets.fromLTRB(20, 10, 16, 10),
        child: Row(
          children: [
            Expanded(child: text),
            for (final a in actions)
              Padding(padding: const EdgeInsets.only(left: 10), child: a),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MzTopBar(actions: actions, flush: flush),
        Padding(
          padding: EdgeInsets.fromLTRB(flush ? 4 : 20, 6, flush ? 4 : 20, 10),
          child: text,
        ),
      ],
    );
  }
}

/// 里页的标题栏：一整条颜色，右边伸进来几道虎斑。看颜色就知道在哪一片：
/// 学习是蓝的，下载是绿的，听歌是粉的，AI 是夜色，设置是肚皮的奶油色
class HueBar extends StatelessWidget implements PreferredSizeWidget {
  final Hue Function(MzColors z) kin;
  final Widget? title, leading;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final bool automaticallyImplyLeading;
  const HueBar(
    this.kin, {
    super.key,
    this.title,
    this.leading,
    this.actions,
    this.bottom,
    this.automaticallyImplyLeading = true,
  });

  @override
  Size get preferredSize =>
      Size.fromHeight(kToolbarHeight + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final z = context.mz;
    final t = headTone(context, kin(z));
    final dim = t.on.withValues(alpha: 0.72);
    return Theme(
      // 只换按钮和标签的颜色。colorScheme 不能动：从这里弹出的菜单会跟着变，字就看不见了
      data: base.copyWith(
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
            foregroundColor: t.on,
            disabledForegroundColor: t.on.withValues(alpha: 0.38),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: t.on,
            disabledForegroundColor: t.on.withValues(alpha: 0.38),
            textStyle: Ty.title(context, 16.5),
          ),
        ),
        tabBarTheme: base.tabBarTheme.copyWith(
          labelColor: t.on,
          unselectedLabelColor: dim,
          indicatorColor: t.on,
          indicator: SlantUnderline(t.on),
          dividerColor: Colors.transparent,
        ),
      ),
      child: AppBar(
        automaticallyImplyLeading: automaticallyImplyLeading,
        leading: leading,
        title: title,
        actions: actions,
        bottom: bottom,
        backgroundColor: t.bg,
        foregroundColor: t.on,
        titleTextStyle: Ty.title(context, 23, color: t.on),
        systemOverlayStyle: headBars(context, t.on),
        flexibleSpace: RepaintBoundary(
          child: ClipRect(
            child: CustomPaint(
              painter: TabbyPainter(
                t.stripe,
                reach: 0.4,
                most: 230,
                count: 4,
                width: 17,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
  }
}

/// 接在 [HueBar] 下面：颜色往下再铺一截。[top] 直接写在颜色上，[child] 压着下沿，
/// 往上滚时整块收进标题栏里。大窗口分两栏时改成一张圆角色块
class HeadLap extends StatelessWidget {
  final Hue Function(MzColors z) kin;
  final Widget Function(Color on)? top;
  final Widget? child;

  /// 垫到 [child] 后面多深
  final double bite;
  const HeadLap(this.kin, {super.key, this.top, this.child, this.bite = 56});

  @override
  Widget build(BuildContext context) {
    final hue = kin(context.mz);
    final t = headTone(context, hue);
    if (MediaQuery.sizeOf(context).width >= 840) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (top != null)
              MzBlock(
                hue: hue,
                radius: Rd.xl,
                padding: const EdgeInsets.fromLTRB(20, 16, 18, 16),
                child: top!(hue.on),
              ),
            if (top != null && child != null) const SizedBox(height: 12),
            ?child,
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            // 左右多铺一些盖过列表的边距，反正列表自己会裁掉
            Positioned(
              left: -400,
              right: -400,
              // iPhone 的列表能往下拽开一大截，多铺一些才不会露出缝
              top: Plat.ios ? -900 : -60,
              bottom: child == null ? -10 : -bite,
              child: ColoredBox(color: t.bg),
            ),
            if (top == null)
              const SizedBox(height: 6, width: double.infinity)
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 14),
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: t.on),
                  child: top!(t.on),
                ),
              ),
          ],
        ),
        ?child,
        if (child == null) const SizedBox(height: 10),
      ],
    );
  }
}

/// [HeadLap] 里最常见的一种：左边两行字，右边一个大数字，下面可以趴一只猫
class HeadStat extends StatelessWidget {
  final Color on;
  final String label, sub;
  final String num;
  final String unit;

  /// 给了就画拉长的猫
  final double? cat;
  final CatMood mood;
  final Widget? tail;
  const HeadStat({
    super.key,
    required this.on,
    required this.label,
    required this.sub,
    this.num = '',
    this.unit = '',
    this.cat,
    this.mood = CatMood.run,
    this.tail,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Ty.title(context, 19, color: on)),
                  if (sub.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      sub,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: on.withValues(alpha: 0.84),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                ],
              ),
            ),
            if (num.isNotEmpty) ...[
              const SizedBox(width: 12),
              // 数字再大也只占一半多一点，放不下就缩
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * 0.56),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.bottomRight,
                  child: capText(
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(num, style: Ty.num(64, color: on)),
                        if (unit.isNotEmpty)
                          Text(
                            ' $unit',
                            style: Ty.title(context, 19, color: on),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            ?tail,
          ],
        ),
        if (cat != null)
          LongCat(
            cat!,
            mood: mood,
            height: 44,
            track: on.withValues(alpha: 0.2),
            fishColor: on,
          ),
      ],
    ),
  );
}

/// 主页几个标签页最上面那一排：左边菜单，右边按钮（多了可以横着滑）
class MzTopBar extends StatelessWidget {
  final Widget? middle;
  final List<Widget> actions;
  final bool flush;

  /// 菜单图标的颜色（压在页头色块上时给）
  final Color? fg;
  const MzTopBar({
    super.key,
    this.fg,
    this.middle,
    this.actions = const [],
    this.flush = false,
  });

  @override
  Widget build(BuildContext context) {
    final shell = MzShell.of(context);
    return Padding(
      // 菜单图标自己有 11 的留白，往左收一点才和标题对齐
      padding: EdgeInsets.fromLTRB(flush ? 0 : 8, 2, flush ? 0 : 12, 0),
      child: Row(
        children: [
          if (shell != null)
            GlassButton(
              icon: Icons.menu_rounded,
              tooltip: '菜单',
              fg: fg,
              onTap: shell.openMenu,
            ),
          if (middle != null)
            Expanded(
              child: Align(alignment: Alignment.centerLeft, child: middle!),
            ),
          if (middle != null)
            for (final a in actions)
              Padding(padding: const EdgeInsets.only(left: 6), child: a)
          else
            Expanded(
              child: HDrag(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(
                    children: [
                      for (final a in actions)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: a,
                        ),
                    ],
                  ),
                ),
              ),
            ),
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

  /// 图标的颜色（压在页头色块上时给）；空 = 正文色
  final Color? fg;
  const GlassButton({
    this.fg,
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
    final cs = Theme.of(context).colorScheme;
    final fg = label == null ? this.fg ?? cs.onSurface : cs.onSurface;
    final ic = leading ?? Icon(icon, size: label == null ? 23 : 18, color: fg);
    // 无标签 = 透明圆钮；有标签 = 卡片色胶囊 + 细描边
    final ShapeBorder shape = label == null
        ? const CircleBorder()
        : SlantBorder(
            radius: 11,
            side: BorderSide(color: glassEdge(context), width: 1.2),
          );
    Widget w = Material(
      color: label == null ? Colors.transparent : glassFill(context),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: _body(ic, fg)),
    );
    if (onTap != null) w = MzPress(scale: 0.92, child: w);
    if (onTap == null) w = Opacity(opacity: 0.5, child: w);
    if (tooltip != null) w = Tooltip(message: tooltip!, child: w);
    return w;
  }

  Widget _body(Widget ic, Color fg) => SizedBox(
    height: label == null ? 44 : 40,
    child: label == null
        ? SizedBox(width: 44, child: Center(child: ic))
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ic,
                const SizedBox(width: 6),
                Builder(
                  builder: (context) => Text(
                    label!,
                    style: Ty.button(context, color: fg, size: 14.5),
                  ),
                ),
              ],
            ),
          ),
  );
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
    final body = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: softShadow(context),
      ),
      child: Material(
        color: gradient == null
            ? (color ?? glassFill(context, 0.92))
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: r,
          side: side ?? BorderSide(color: glassEdge(context)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: gradient == null
              ? null
              : BoxDecoration(gradient: gradient),
          child: InkWell(
            onTap: onTap,
            onSecondaryTap: onLongPress,
            onLongPress: onLongPress,
            child: Padding(padding: padding, child: child),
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
    TextStyle st(double k) => TextStyle(fontSize: size * 1.12 * k);
    return Text.rich(
      TextSpan(
        style: Ty.num(
          size,
          color: color ?? Theme.of(context).colorScheme.onSurface,
        ),
        children: [
          if (prefix != null) TextSpan(text: prefix, style: st(0.5)),
          TextSpan(text: groupDigits(parts[0])),
          if (frac.isNotEmpty) TextSpan(text: frac, style: st(0.6)),
          if (suffix != null) TextSpan(text: suffix, style: st(0.45)),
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
  final base = Path()
    ..addRRect(
      RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(radius)),
    );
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
  Path getClip(Size size) =>
      ticketPath(size, cut: cut, axis: axis, radius: radius, notch: notch);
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
  final Color? stripe;
  _TicketPainter({
    this.stripe,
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
    final path = ticketPath(
      size,
      cut: cut,
      axis: axis,
      radius: radius,
      notch: notch,
    );
    final rect = Offset.zero & size;
    if (shadow) canvas.drawShadow(path, const Color(0x40000000), 5, false);
    final p = Paint()..color = fill;
    if (gradient != null) p.shader = gradient!.createShader(rect);
    canvas.drawPath(path, p);
    if (stripe != null) {
      canvas.save();
      canvas.clipPath(path);
      TabbyPainter(
        stripe!,
        reach: axis == Axis.vertical ? 0.3 : 0.46,
        count: axis == Axis.vertical ? 3 : 6,
        width: 17,
      ).paint(canvas, size);
      canvas.restore();
    }
    final pos = cut >= 0
        ? cut
        : (axis == Axis.vertical ? size.width : size.height) + cut;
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
        canvas.drawLine(
          Offset(x, pos),
          Offset((x + on).clamp(0, size.width - notch - 6), pos),
          dp,
        );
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
      o.stripe != stripe ||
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

  /// 给了颜色就在票面右边画几道虎斑
  final Color? stripe;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const Ticket({
    super.key,
    this.stripe,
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
        stripe: stripe,
        dash: Theme.of(context).colorScheme.outline.withValues(alpha: 0.45),
        shadow: shadow && !isDark(context) && context.tint.fur == null,
      ),
      child: ClipPath(
        clipper: _TicketClipper(cut, axis, radius, notch),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onSecondaryTap: onLongPress,
            onLongPress: onLongPress,
            child: child,
          ),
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
  const FanStack({
    super.key,
    required this.front,
    this.width = 220,
    this.height = 236,
  });

  @override
  Widget build(BuildContext context) {
    final dark = isDark(context);
    final t = context.tint;
    final fan = [
      (-0.27, t.rose),
      (0.27, t.sky),
      (-0.18, t.mint),
      (0.18, t.lavender),
      (-0.09, t.lemon),
      (0.09, t.peach),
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
                          BoxShadow(
                            color: Color(0x1F000000),
                            blurRadius: 10,
                            offset: Offset(0, 4),
                          ),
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
    final needle = context.tint.needle;
    // 指针从 LV0 一路扫到当前进度，带一点过冲
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0, max.toDouble()).toDouble()),
      duration: const Duration(milliseconds: 1400),
      curve: Curves.easeOutBack,
      builder: (context, v, _) => SizedBox(
        height: 40,
        width: double.infinity,
        child: CustomPaint(
          painter: _RulerPainter(
            v.clamp(0, max.toDouble()).toDouble(),
            max,
            on.withValues(alpha: 0.30),
            DefaultTextStyle.of(
              context,
            ).style.copyWith(color: on.withValues(alpha: 0.6), fontSize: 11),
            needle,
          ),
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  final double value;
  final int max;
  final Color tick, needle;
  final TextStyle label;
  _RulerPainter(this.value, this.max, this.tick, this.label, this.needle);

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
          text: TextSpan(text: 'LV${i ~/ 5}', style: label),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 17));
      }
    }
    final nx = pad + span * value / max;
    final np = Paint()
      ..color = needle
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(nx, -16), Offset(nx, 14), np);
    canvas.drawCircle(Offset(nx, -18), 4.5, np);
  }

  @override
  bool shouldRepaint(_RulerPainter o) =>
      o.value != value || o.tick != tick || o.needle != needle;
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

/// 小入口：套色图标 + 一行字，没有底板
class IconTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final Hue? hue;
  const IconTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.hue,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Jelly(
              depth: 0.12,
              child: MzIcon(icon, hue: hue ?? Hue(c, c, c), size: 46),
            ),
            const SizedBox(height: 5),
            fitText(
              Text(label, style: const TextStyle(fontSize: 12.5)),
              at: Alignment.center,
            ),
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
  const Pill(
    this.text, {
    super.key,
    required this.color,
    this.icon,
    this.filled = false,
  });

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
          if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              color: fg,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- 磨砂胶囊底栏 ----------------

Widget glassPanel(BuildContext c, {required Widget child, double radius = 32}) {
  // 悬浮条：卡片色 + 细描边 + 悬浮阴影
  final r = BorderRadius.circular(radius);
  return DecoratedBox(
    decoration: BoxDecoration(borderRadius: r, boxShadow: c.mz.floating),
    child: Material(
      color: ticketFill(c),
      shape: RoundedRectangleBorder(
        borderRadius: r,
        side: BorderSide(color: glassEdge(c)),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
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

/// 老名字，样子就是 [MzDock]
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
  Widget build(BuildContext context) => MzDock(
    index: index,
    items: items,
    onTap: onTap,
    actionIcon: actionIcon,
    actionTip: actionTip,
    onAction: onAction,
  );
}

/// 以前压在深色渐变上要变白字；Claude 风底色是浅的，直接原样返回
Widget onDark(BuildContext context, Widget child) => child;

/// Claude 首页底部那种圆角输入框。
/// 左边「+」，中间可选一个模式标签（如模型名），右边一颗按钮：空着时是「粘贴」，有字时变「发送」，忙时变「停止」
class Composer extends StatefulWidget {
  final ValueChanged<String> onSubmit;
  final String hint;
  final VoidCallback? onPlus;
  final String tag;
  final VoidCallback? onTag;
  final bool busy;
  final VoidCallback? onStop;
  final bool lift; // 自己顶起键盘高度（放在 bottomNavigationBar 时要）；放在 body 里就不用
  final TextInputAction sendAction;
  final bool autofocus;

  /// 放在发送键左边的小东西（AI 对话的「自动念」）
  final Widget? extra;
  const Composer({
    super.key,
    required this.onSubmit,
    this.hint = '搜视频，或粘贴 B站 链接 / BV 号',
    this.onPlus,
    this.tag = '',
    this.onTag,
    this.busy = false,
    this.onStop,
    this.lift = true,
    this.sendAction = TextInputAction.search,
    this.autofocus = false,
    this.extra,
  });

  /// 外面往输入框里塞字（比如点了示例问题）
  static final fill = ValueNotifier<String>('');

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final _c = TextEditingController();

  @override
  void initState() {
    super.initState();
    _c.addListener(() => setState(() {}));
    Composer.fill.addListener(_onFill);
  }

  void _onFill() {
    final v = Composer.fill.value;
    if (v.isEmpty) return;
    _c.text = v;
    _c.selection = TextSelection.collapsed(offset: v.length);
    Composer.fill.value = '';
  }

  @override
  void dispose() {
    Composer.fill.removeListener(_onFill);
    _c.dispose();
    super.dispose();
  }

  void _send() {
    final t = _c.text.trim();
    if (t.isEmpty || widget.busy) return;
    // 手机上收起键盘；电脑上留在输入框里接着打
    if (!Plat.desktop) FocusScope.of(context).unfocus();
    _c.clear();
    widget.onSubmit(t);
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text?.trim() ?? '';
    if (t.isNotEmpty) _c.text = t;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final enter =
        e.logicalKey == LogicalKeyboardKey.enter ||
        e.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!Plat.desktop ||
        widget.sendAction != TextInputAction.newline ||
        !enter ||
        HardwareKeyboard.instance.isShiftPressed ||
        _c.value.composing.isValid) {
      return KeyEventResult.ignored; // 拼音还没上屏时，回车是选字
    }
    if (e is KeyDownEvent && !widget.busy) _send();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final has = _c.text.trim().isNotEmpty;
    final (IconData icon, String tip, VoidCallback? tap, bool hot) = widget.busy
        ? (Icons.stop_rounded, '停止', widget.onStop, true)
        : has
        ? (Icons.arrow_upward_rounded, '发送', _send, true)
        : (Icons.content_paste_rounded, '粘贴', _paste, false);
    return Padding(
      padding: EdgeInsets.only(
        bottom: widget.lift ? MediaQuery.viewInsetsOf(context).bottom : 0,
      ),
      child: ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: ticketFill(context),
                borderRadius: BorderRadius.circular(Rd.xl - 2),
                border: Border.all(color: glassEdge(context)),
                boxShadow: context.mz.raised,
              ),
              child: Material(
                type: MaterialType.transparency,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 6, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 电脑上回车发送、Shift+回车换行，和常见聊天软件一样
                      Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: _onKey,
                        child: TextField(
                          controller: _c,
                          autofocus: widget.autofocus,
                          minLines: 1,
                          maxLines: 5,
                          textInputAction: widget.sendAction,
                          onSubmitted:
                              widget.sendAction == TextInputAction.newline
                              ? null
                              : (_) => _send(),
                          style: const TextStyle(fontSize: 16),
                          decoration: InputDecoration(
                            hintText: widget.hint,
                            filled: false,
                            isDense: true,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 12,
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          if (widget.onPlus != null)
                            _round(
                              context,
                              icon: Icons.add_rounded,
                              tip: '更多',
                              onTap: widget.onPlus,
                              fill: Colors.transparent,
                              fg: cs.onSurfaceVariant,
                              border: true,
                            ),
                          if (widget.tag.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: widget.onTag,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          widget.tag,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                      Icon(
                                        Icons.expand_more,
                                        size: 16,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const Spacer(),
                          ?widget.extra,
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 160),
                            child: _round(
                              context,
                              key: ValueKey(tip),
                              icon: icon,
                              tip: tip,
                              onTap: tap,
                              fill: hot ? cs.primary : Colors.transparent,
                              fg: hot ? context.mz.onFur : cs.onSurfaceVariant,
                              border: !hot,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _round(
    BuildContext context, {
    Key? key,
    required IconData icon,
    required String tip,
    required VoidCallback? onTap,
    required Color fill,
    required Color fg,
    bool border = false,
  }) => Tooltip(
    key: key,
    message: tip,
    child: MzPress(
      scale: 0.9,
      child: Container(
        width: 38,
        height: 38,
        decoration: ShapeDecoration(
          color: border ? context.mz.sunk : context.mz.fur,
          shape: const SlantBorder(radius: 12),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const SlantBorder(radius: 12),
            onTap: onTap,
            child: Icon(icon, size: 20, color: fg),
          ),
        ),
      ),
    ),
  );
}

/// 按时间打招呼（Claude 首页那句大号衬线问候）
String greeting([DateTime? now]) {
  final h = (now ?? DateTime.now()).hour;
  if (h < 5) return '夜深了';
  if (h < 11) return '早上好';
  if (h < 13) return '中午好';
  if (h < 18) return '下午好';
  return '晚上好';
}
