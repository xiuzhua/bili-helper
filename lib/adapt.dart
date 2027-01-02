// 适配各种安卓屏幕用的小工具：导航条、横屏刘海、小屏 / 横屏弹窗、平板上的大画面
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'plat.dart';

/// 列表的内边距，底部再加上系统导航条的高度。
/// ListView 自己写了 padding 就不会自动避让，三键导航的手机上最后一行会被挡住
EdgeInsets padSafe(BuildContext context, EdgeInsets p) =>
    p.copyWith(bottom: p.bottom + MediaQuery.paddingOf(context).bottom);

/// iPhone 底下那条横线占 34 高：原来没避让的地方，在 iPhone 上让一让。别的系统原样
EdgeInsets padHome(BuildContext context, EdgeInsets p) =>
    Plat.ios ? padSafe(context, p) : p;

/// 窗口比 [max] 宽时，左右各该留多少白
double wideSide(BuildContext context, double max) =>
    math.max(0.0, (MediaQuery.sizeOf(context).width - max) / 2);

/// 列表页用：窗口很宽时两边留白，内容最多 [max] 宽，不拉成一长条。
/// 只加内边距，鼠标放在两边空白处滚轮照样能滚。只给占满整页的列表用
EdgeInsets padWide(BuildContext context, EdgeInsets p, {double max = 920}) {
  final side = wideSide(context, max);
  final q = padSafe(context, p);
  return q.copyWith(left: q.left + side, right: q.right + side);
}

/// 里面有字的横条：系统字号调大就跟着长高，调小不缩
double tallFor(BuildContext context, double h) =>
    h * math.max(1.0, MediaQuery.textScalerOf(context).scale(11) / 11);

/// 左边常驻侧栏要不要出现。手机横过来宽度也够，但高度太矮，还是用抽屉
bool wideLayout(Size s, {required bool desktop}) =>
    desktop ? s.width >= 900 : s.width >= 840 && s.height >= 480;

/// iPhone 卡的时候，键盘动画有一瞬间会算错：高度是负的，或者大得离谱。
/// 拿它排版就会报错、整块画不出来，所以最少当 0，最多当整个屏幕那么高
MediaQueryData keyboardSane(MediaQueryData m) {
  final b = m.viewInsets.bottom;
  final ok = b.clamp(0.0, math.max(0.0, m.size.height)).toDouble();
  return b == ok
      ? m
      : m.copyWith(viewInsets: m.viewInsets.copyWith(bottom: ok));
}

/// 横屏时左右的刘海、挖孔、三键导航条：整个 App 往里让。
/// 看视频、看大图、玩小游戏要铺满，用 [hold] / [release] 临时关掉
class SideInset extends StatelessWidget {
  final Widget child;
  const SideInset({super.key, required this.child});

  static final _full = ValueNotifier<int>(0);
  static void hold() => _full.value++;
  static void release() {
    if (_full.value > 0) _full.value--;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: _full,
    child: child,
    builder: (context, full, child) {
      final m = keyboardSane(MediaQuery.of(context));
      final l = full > 0 ? 0.0 : m.padding.left;
      final r = full > 0 ? 0.0 : m.padding.right;
      return ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Padding(
          padding: EdgeInsets.only(left: l, right: r),
          child: MediaQuery(
            data: l == 0 && r == 0
                ? m
                : m.copyWith(
                    size: Size(
                      math.max(0, m.size.width - l - r),
                      m.size.height,
                    ),
                    padding: m.padding.copyWith(left: 0, right: 0),
                    viewPadding: m.viewPadding.copyWith(left: 0, right: 0),
                  ),
            child: child!,
          ),
        ),
      );
    },
  );
}

/// 底部弹窗的内容：最高占屏幕八成，放不下就能滚。
/// 弹窗要同时写 isScrollControlled: true，不然系统只给一半多一点的高度
class SheetScroll extends StatelessWidget {
  final Widget child;
  const SheetScroll({super.key, required this.child});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.8,
    ),
    child: SingleChildScrollView(child: child),
  );
}

/// iPhone 的滚动习惯：拖一下列表就收起键盘。
/// 数字键盘上没有回车，也没有收起键，不这样就一直挡着下半屏
class IosScroll extends MaterialScrollBehavior {
  const IosScroll();

  @override
  ScrollViewKeyboardDismissBehavior getKeyboardDismissBehavior(
    BuildContext context,
  ) => ScrollViewKeyboardDismissBehavior.onDrag;
}

/// 居中的提示、空状态：放得下就居中，横屏、分屏、大字号放不下就能滚
class CenterScroll extends StatelessWidget {
  final Widget child;
  const CenterScroll({super.key, required this.child});

  @override
  Widget build(BuildContext context) =>
      Center(child: SingleChildScrollView(primary: false, child: child));
}

/// 按比例显示画面，但不超过 [maxHeight]；横屏、平板上不会一张图占满整页
class LimitedAspect extends StatelessWidget {
  final double aspectRatio;
  final double maxHeight;
  final Color? color; // 两边空出来的底色
  final Widget child;
  const LimitedAspect({
    super.key,
    required this.aspectRatio,
    required this.maxHeight,
    this.color,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: color ?? Colors.transparent,
    child: Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: AspectRatio(aspectRatio: aspectRatio, child: child),
      ),
    ),
  );
}

/// 视频卡片网格：按网格真正能用的宽度排（有侧栏、分屏时比屏幕窄）。
/// 每格高度 = 封面 + 两行标题 + 一行信息
class CardGridDelegate extends SliverGridDelegate {
  final double textScale;
  const CardGridDelegate(this.textScale);

  static const gap = 10.0;

  static int colsFor(double w) => w >= 1560
      ? 6
      : w >= 1220
      ? 5
      : w >= 876
      ? 4
      : (w >= 576 ? 3 : (w >= 220 ? 2 : 1));

  /// 第 [i] 张卡第几个冒出来：从左上角斜着铺开，右边和下面的不会抢在前面。
  /// 往下翻才看到的那些行只按左右错开，不用等
  static int popOrder(int i, int cols) {
    final row = i ~/ cols;
    return i % cols + (row < 5 ? row : 0);
  }

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final w = constraints.crossAxisExtent;
    final cols = colsFor(w);
    final cell = math.max(0.0, (w - gap * (cols - 1)) / cols);
    final h = cell * 10 / 16 + math.max(72 * textScale, 15 + 57 * textScale);
    return SliverGridRegularTileLayout(
      crossAxisCount: cols,
      mainAxisStride: h + gap,
      crossAxisStride: cell + gap,
      childMainAxisExtent: h,
      childCrossAxisExtent: cell,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(CardGridDelegate old) => old.textScale != textScale;
}

/// 里头高度是定死的小块（底部操作条、卡片）：字最多放大到 [max] 倍，再大就被切掉了
Widget capText(Widget child, {double max = 1.3}) =>
    MediaQuery.withClampedTextScaling(maxScaleFactor: max, child: child);

/// 短标签（「我的主页」「把视频当歌听」）：一行放不下时整行缩小一点，不截成「…」。
/// 只给写死的短字用；视频标题这种长短没准的还是截断
Widget fitText(Widget text, {Alignment at = Alignment.centerLeft}) =>
    FittedBox(fit: BoxFit.scaleDown, alignment: at, child: text);

/// 屏幕窄、字又调得很大：一行里放不下几个字，该用短一点的说法
bool tightText(BuildContext context) =>
    MediaQuery.sizeOf(context).width <
    MediaQuery.textScalerOf(context).scale(14) / 14 * 260;

/// 列表页在大窗口里排几列：每列大约 [each] 宽，最多 3 列。字调大了列就少
int wideCols(BuildContext context, double each, {double max = 1720}) {
  final w = math.min(MediaQuery.sizeOf(context).width, max);
  return (w / tallFor(context, each)).floor().clamp(1, 3);
}

/// 一页里的一段：大窗口时放左边还是右边
class WidePart {
  final bool left;
  final List<Widget> children;
  const WidePart.left(this.children) : left = true;
  const WidePart.right(this.children) : left = false;
}

/// 大窗口（1080 以上）分左右两栏，把两边空地用起来；窄了就按写的顺序上下排
class WideSplit extends StatelessWidget {
  final EdgeInsets padding;
  final List<WidePart> parts;
  final int leftFlex, rightFlex;
  const WideSplit({
    super.key,
    required this.padding,
    required this.parts,
    this.leftFlex = 1,
    this.rightFlex = 1,
  });

  static bool on(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= tallFor(context, 1080);

  @override
  Widget build(BuildContext context) {
    if (!on(context)) {
      return ListView(
        padding: padWide(context, padding),
        children: [for (final p in parts) ...p.children],
      );
    }
    Widget col(bool left) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in parts)
          if (p.left == left) ...p.children,
      ],
    );
    return SingleChildScrollView(
      padding: padWide(context, padding, max: 1400),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: leftFlex, child: col(true)),
          const SizedBox(width: 24),
          Expanded(flex: rightFlex, child: col(false)),
        ],
      ),
    );
  }
}
