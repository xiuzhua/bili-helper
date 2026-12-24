// 电脑版的鼠标和键盘：横排能用鼠标拖、Esc 返回、几个快捷键（右键 = 长按写在各个能长按的地方）
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'plat.dart';

class _MouseDrag extends MaterialScrollBehavior {
  const _MouseDrag();
  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}

/// 横着滚的标签、卡片套一层：电脑上鼠标也能按住左右拖。
/// Flutter 在电脑上默认不许鼠标拖，横排就只能看见前几个。竖着滚的不用套，有滚轮
class HDrag extends StatelessWidget {
  final Widget child;
  const HDrag({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Plat.desktop
      ? ScrollConfiguration(behavior: const _MouseDrag(), child: child)
      : child;
}

/// 全局快捷键。主页把自己能做的事登记进来，别的页面盖在上面时只认返回
class DeskKeys extends StatelessWidget {
  final GlobalKey<NavigatorState> nav;
  final Widget child;
  const DeskKeys({super.key, required this.nav, required this.child});

  /// 第几个标签（0 主页 1 发现 2 听歌 3 学习 4 任务）
  static void Function(int i)? onTab;
  static VoidCallback? onSearch, onSettings;

  /// 设置里「电脑快捷键」那几行就照这个写
  static const help = [
    ('Esc', '返回上一页；正在打字时先收起输入'),
    ('Alt + ←', '返回上一页，鼠标侧键也行'),
    ('Ctrl + 1 ～ 5', '主页、发现、听歌、学习、任务'),
    ('Ctrl + F', '搜视频 / 粘贴链接'),
    ('F5', '刷新这一页（等于手机上下拉）'),
    ('Ctrl + ，', '打开设置'),
    ('右键', '等于手机上的长按，打开更多操作'),
    ('键盘播放键', '暂停、继续、上一首、下一首，缩到托盘也管用'),
    ('拖进来', '视频、音乐、B站链接直接拖到窗口上'),
  ];

  void _back() {
    final f = FocusManager.instance.primaryFocus;
    final e = f?.context?.findAncestorWidgetOfExactType<EditableText>();
    // 打了一半的字：先离开输入框，免得误退
    if (e != null && e.controller.text.isNotEmpty) {
      f!.unfocus();
      return;
    }
    nav.currentState?.maybePop();
  }

  /// 电脑上没法下拉，F5 找到眼前这页的下拉刷新，替他拉一下
  void _refresh() {
    RefreshIndicatorState? hit;
    void walk(Element e) {
      if (e is StatefulElement && e.state is RefreshIndicatorState) {
        final seen =
            TickerMode.valuesOf(e).enabled &&
            (ModalRoute.of(e)?.isCurrent ?? true);
        if (seen) hit = e.state as RefreshIndicatorState;
      }
      e.visitChildren(walk);
    }

    nav.currentContext?.visitChildElements(walk);
    hit?.show();
  }

  void _home(VoidCallback? f) {
    final n = nav.currentState;
    // 上面还盖着别的页面 / 弹窗时不切
    if (f == null || n == null || n.canPop()) return;
    f();
  }

  @override
  Widget build(BuildContext context) {
    if (!Plat.desktop) return child;
    const digits = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
    ];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _back,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): _back,
        const SingleActivator(LogicalKeyboardKey.f5): _refresh,
        for (var i = 0; i < digits.length; i++)
          SingleActivator(digits[i], control: true): () =>
              _home(onTab == null ? null : () => onTab!(i)),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _home(onSearch),
        const SingleActivator(LogicalKeyboardKey.comma, control: true): () =>
            _home(onSettings),
      },
      child: child,
    );
  }
}
